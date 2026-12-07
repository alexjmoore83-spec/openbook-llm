import Foundation
import Network
import CryptoKit
import AppKit

struct GoogleDocFile: Identifiable, Hashable {
    let id: String
    let name: String
    let modified: String
}

/// Minimal loopback HTTP listener for the OAuth 2.0 installed-app flow (RFC 8252).
final class OAuthLoopback {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "openbook.oauth")
    private var codeCont: CheckedContinuation<String, Error>?
    private var pending: Result<String, Error>?
    private var finished = false
    private let expectedState: String

    init(state: String) throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: params)
        expectedState = state
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] st in
                guard !resumed else { return }
                switch st {
                case .ready:
                    resumed = true
                    cont.resume(returning: self?.listener.port?.rawValue ?? 0)
                case .failed(let e):
                    resumed = true
                    cont.resume(throwing: e)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            listener.start(queue: queue)
        }
    }

    func waitForCode(timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            queue.async {
                if let p = self.pending {
                    self.finished = true
                    self.listener.cancel()
                    cont.resume(with: p)
                    return
                }
                self.codeCont = cont
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    self.finish(.failure(AppError("Google sign-in timed out. Try Connect again.")))
                }
            }
        }
    }

    private func finish(_ r: Result<String, Error>) {
        guard !finished else { return }
        if let c = codeCont {
            finished = true
            codeCont = nil
            listener.cancel()
            c.resume(with: r)
        } else {
            pending = r
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let self else { return }
            let req = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let line = req.components(separatedBy: "\r\n").first ?? ""
            let parts = line.split(separator: " ")
            if parts.count >= 2 && parts[1].hasPrefix("/favicon") { conn.cancel(); return }
            var code: String?
            var state: String?
            var err: String?
            if parts.count >= 2, let comps = URLComponents(string: "http://127.0.0.1" + parts[1]) {
                for q in comps.queryItems ?? [] {
                    switch q.name {
                    case "code": code = q.value
                    case "state": state = q.value
                    case "error": err = q.value
                    default: break
                    }
                }
            }
            let ok = code != nil && state == self.expectedState
            let msg = ok ? "<h2>Connected.</h2><p>You can close this tab and return to OpenBook LLM.</p>"
                         : "<h2>Sign-in did not finish.</h2><p>Return to OpenBook LLM and try again.</p>"
            let html = "<!doctype html><html><body style=\"font-family:-apple-system,sans-serif;padding:48px;color:#222\">\(msg)</body></html>"
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
            conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
            if ok, let code {
                self.finish(.success(code))
            } else if err != nil || code != nil {
                self.finish(.failure(AppError("Google sign-in was cancelled or failed (\(err ?? "state mismatch")).")))
            }
        }
    }
}

enum GoogleAPI {
    static let scopes = "https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/drive.file"

    struct Tokens {
        var access: String
        var refresh: String?
        var expires: Date
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func form(_ dict: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let s = dict.map { k, v in "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)" }.joined(separator: "&")
        return Data(s.utf8)
    }

    static func signIn(clientId: String, clientSecret: String) async throws -> Tokens {
        let verifier = randomString(64)
        let challenge = base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
        let state = randomString(24)
        let server = try OAuthLoopback(state: state)
        let port = try await server.start()
        let redirect = "http://127.0.0.1:\(port)"
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state),
        ]
        guard let url = c.url else { throw AppError("Couldn't build the Google sign-in address.") }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
        let code = try await server.waitForCode(timeout: 300)
        return try await token(["code": code, "client_id": clientId, "client_secret": clientSecret, "redirect_uri": redirect,
                                "grant_type": "authorization_code", "code_verifier": verifier])
    }

    static func refresh(clientId: String, clientSecret: String, refreshToken: String) async throws -> Tokens {
        var t = try await token(["client_id": clientId, "client_secret": clientSecret, "refresh_token": refreshToken, "grant_type": "refresh_token"])
        if t.refresh == nil { t.refresh = refreshToken }
        return t
    }

    static func token(_ params: [String: String]) async throws -> Tokens {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form(params)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AppError("Unexpected reply from Google.") }
        guard let access = obj["access_token"] as? String else {
            let d = (obj["error_description"] as? String) ?? (obj["error"] as? String) ?? "unknown error"
            throw AppError("Google sign-in failed: \(d). If this keeps happening, disconnect and connect again in Settings > Google.")
        }
        let expiresIn = (obj["expires_in"] as? Double) ?? (obj["expires_in"] as? NSNumber)?.doubleValue ?? 3500
        return Tokens(access: access, refresh: obj["refresh_token"] as? String, expires: Date().addingTimeInterval(expiresIn))
    }

    static func revoke(_ token: String) async {
        var c = URLComponents(string: "https://oauth2.googleapis.com/revoke")!
        c.queryItems = [URLQueryItem(name: "token", value: token)]
        var req = URLRequest(url: c.url!)
        req.httpMethod = "POST"
        _ = try? await URLSession.shared.data(for: req)
    }

    static func get(_ url: URL, token: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 60
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError("Google returned error \(code): \(String(decoding: data.prefix(300), as: UTF8.self))") }
        return data
    }

    static func email(token: String) async throws -> String {
        let data = try await get(URL(string: "https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)")!, token: token)
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((obj?["user"] as? [String: Any])?["emailAddress"] as? String) ?? "your Google account"
    }

    static func listDocs(token: String, search: String) async throws -> [GoogleDocFile] {
        var q = "mimeType='application/vnd.google-apps.document' and trashed=false"
        let s = search.trimmed.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "\\'")
        if !s.isEmpty { q += " and name contains '\(s)'" }
        var c = URLComponents(string: "https://www.googleapis.com/drive/v3/files")!
        c.queryItems = [
            URLQueryItem(name: "q", value: q),
            URLQueryItem(name: "orderBy", value: "modifiedTime desc"),
            URLQueryItem(name: "pageSize", value: "100"),
            URLQueryItem(name: "fields", value: "files(id,name,modifiedTime)"),
        ]
        let data = try await get(c.url!, token: token)
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return ((obj?["files"] as? [[String: Any]]) ?? []).compactMap { f in
            guard let id = f["id"] as? String, let name = f["name"] as? String else { return nil }
            return GoogleDocFile(id: id, name: name, modified: String(((f["modifiedTime"] as? String) ?? "").prefix(10)))
        }
    }

    static func exportText(token: String, id: String) async throws -> String {
        var c = URLComponents(string: "https://www.googleapis.com/drive/v3/files/\(id)/export")!
        c.queryItems = [URLQueryItem(name: "mimeType", value: "text/plain")]
        let data = try await get(c.url!, token: token)
        return String(decoding: data, as: UTF8.self)
    }

    /// Reads a Google Doc that is shared as "Anyone with the link". Needs no sign-in and no API.
    static func publicDoc(id: String) async throws -> ExtractedDoc {
        let (data, resp) = try await URLSession.shared.data(from: URL(string: "https://docs.google.com/document/d/\(id)/export?format=txt")!)
        let http = resp as? HTTPURLResponse
        let ctype = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard http?.statusCode == 200, ctype.contains("text/plain") else {
            throw AppError("Google didn't share that document. In Google Docs choose Share > General access > Anyone with the link, or sign in with Google in Settings.")
        }
        var title = "Google Doc"
        if let r = try? await URLSession.shared.data(from: URL(string: "https://docs.google.com/document/d/\(id)/edit")!) {
            let html = String(decoding: r.0, as: UTF8.self)
            if let t = html.regexGroups("<title>(.*?)</title>", options: [.dotMatchesLineSeparators]).first?[1] {
                let clean = Extractor.decodeEntities(t).replacingOccurrences(of: " - Google Docs", with: "").trimmed
                if !clean.isEmpty { title = clean }
            }
        }
        return ExtractedDoc(title: title, kind: "gdoc", units: [ExtractedUnit(page: 0, text: String(decoding: data, as: UTF8.self))])
    }

    /// Uploads a .docx and asks Drive to convert it into a native Google Doc. Returns the document's edit link.
    static func createDoc(token: String, name: String, docx: Data) async throws -> URL {
        let boundary = "openbook-" + randomString(16)
        var body = Data()
        let meta = try JSONSerialization.data(withJSONObject: ["name": name, "mimeType": "application/vnd.google-apps.document"])
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(meta)
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: application/vnd.openxmlformats-officedocument.wordprocessingml.document\r\n\r\n".utf8))
        body.append(docx)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var req = URLRequest(url: URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,webViewLink")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        req.timeoutInterval = 120
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AppError("Google couldn't create the document (\(code)): \(String(decoding: data.prefix(300), as: UTF8.self))")
        }
        if let link = obj["webViewLink"] as? String, let u = URL(string: link) { return u }
        if let id = obj["id"] as? String, let u = URL(string: "https://docs.google.com/document/d/\(id)/edit") { return u }
        throw AppError("Google created the document but didn't return its address.")
    }
}
