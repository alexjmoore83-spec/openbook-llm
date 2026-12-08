import Foundation
import Security

enum ProviderKind: String, CaseIterable, Identifiable, Codable {
    case anthropic, openai
    var id: String { rawValue }
    var label: String { self == .anthropic ? "Anthropic Messages API (Claude)" : "OpenAI-compatible API" }
}

struct Provider: Identifiable, Hashable {
    var id: String
    var name: String
    var kind: ProviderKind
    var baseURL: String
    var model: String
    var models: [String]
    var sort: Int
    var builtIn: Bool

    var isLocal: Bool {
        let h = URL(string: baseURL.trimmed)?.host ?? ""
        return h == "localhost" || h == "127.0.0.1" || h == "::1"
    }
}

enum Keychain {
    static let service = "OpenBook LLM API keys"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func exists(_ account: String) -> Bool {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    @discardableResult
    static func set(_ value: String, for account: String) -> Bool {
        delete(account)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrLabel as String: "OpenBook LLM: \(account)",
            kSecValueData as String: Data(value.utf8),
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

struct LLMMessage {
    var role: String
    var content: String
}

enum LLMClient {
    static let thinkingSignal = "\u{1}OPENBOOK_THINKING"
    static let truncatedSignal = "\u{0}OPENBOOK_TRUNCATED\u{0}"

    static func url(_ p: Provider, _ path: String) throws -> URL {
        var base = p.baseURL.trimmed
        while base.hasSuffix("/") { base.removeLast() }
        if p.kind == .anthropic && !base.hasSuffix("/v1") { base += "/v1" }
        guard let u = URL(string: base + "/" + path), let scheme = u.scheme, scheme.hasPrefix("http") else {
            throw AppError("The base URL for \(p.name) isn't valid: \(p.baseURL)")
        }
        return u
    }

    static func request(_ p: Provider, key: String?, path: String, body: [String: Any]?) throws -> URLRequest {
        var r = URLRequest(url: try url(p, path))
        r.timeoutInterval = 600
        r.httpMethod = body == nil ? "GET" : "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if p.kind == .anthropic {
            if let key, !key.isEmpty { r.setValue(key, forHTTPHeaderField: "x-api-key") }
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else {
            if let key, !key.isEmpty { r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
            r.setValue("OpenBook LLM", forHTTPHeaderField: "X-Title")
        }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return r
    }

    static func friendlyError(code: Int, body: String, provider: Provider) -> String {
        var detail = body.trimmed
        if let d = body.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            if let e = obj["error"] as? [String: Any], let m = e["message"] as? String { detail = m }
            else if let m = obj["error"] as? String { detail = m }
            else if let m = obj["message"] as? String { detail = m }
        }
        detail = String(detail.prefix(300))
        switch code {
        case 401, 403: return "\(provider.name) rejected the API key (\(code)). Check it in Settings > Models. \(detail)"
        case 404: return "\(provider.name) couldn't find that model or address (404). Check the model ID and base URL. \(detail)"
        case 429: return "\(provider.name) reports a rate or credit limit (429). \(detail)"
        case 400: return "\(provider.name) refused the request (400): \(detail)"
        default: return "\(provider.name) returned error \(code). \(detail)"
        }
    }

    static func stream(provider: Provider, model: String, key: String?, system: String, messages: [LLMMessage], maxTokens: Int, thinking: String = "off") -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let msgs = messages.map { ["role": $0.role, "content": $0.content] }
                    var body: [String: Any]
                    let path: String
                    if provider.kind == .anthropic {
                        body = ["model": model, "max_tokens": maxTokens, "system": system, "stream": true, "messages": msgs]
                        path = "messages"
                    } else {
                        body = ["model": model, "max_tokens": maxTokens, "stream": true, "messages": [["role": "system", "content": system]] + msgs]
                        path = "chat/completions"
                    }
                    if thinking != "off" {
                        if provider.kind == .anthropic {
                            let budget = thinking == "high" ? 24000 : (thinking == "medium" ? 8000 : 2048)
                            body["thinking"] = ["type": "enabled", "budget_tokens": budget]
                            body["max_tokens"] = maxTokens + budget
                        } else {
                            body["reasoning_effort"] = thinking
                        }
                    }
                    let req = try request(provider, key: key, path: path, body: body)
                    let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse else { throw AppError("No response from \(provider.name).") }
                    if !(200..<300).contains(http.statusCode) {
                        var text = ""
                        for try await line in bytes.lines {
                            text += line
                            if text.count > 4000 { break }
                        }
                        throw AppError(friendlyError(code: http.statusCode, body: text, provider: provider))
                    }
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        guard line.hasPrefix("data:") else { continue }
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let d = payload.data(using: .utf8),
                              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
                        if let e = obj["error"] as? [String: Any] {
                            throw AppError("\(provider.name): \(e["message"] as? String ?? "error")")
                        }
                        if provider.kind == .anthropic {
                            let type = obj["type"] as? String
                            if type == "content_block_delta", let delta = obj["delta"] as? [String: Any], let t = delta["text"] as? String {
                                continuation.yield(t)
                            } else if type == "content_block_delta", let delta = obj["delta"] as? [String: Any], delta["thinking"] != nil {
                                continuation.yield(thinkingSignal)
                            } else if type == "message_delta", let delta = obj["delta"] as? [String: Any], (delta["stop_reason"] as? String) == "max_tokens" {
                                continuation.yield(truncatedSignal)
                            } else if type == "message_stop" {
                                break
                            }
                        } else if let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
                                  let delta = first["delta"] as? [String: Any] {
                            if (first["finish_reason"] as? String) == "length" { continuation.yield(truncatedSignal) }
                            if let t = delta["content"] as? String, !t.isEmpty {
                                continuation.yield(t)
                            } else if delta["reasoning_content"] is String || delta["reasoning"] is String {
                                continuation.yield(thinkingSignal)
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func complete(provider: Provider, model: String, key: String?, system: String, messages: [LLMMessage], maxTokens: Int) async throws -> String {
        var out = ""
        for try await piece in stream(provider: provider, model: model, key: key, system: system, messages: messages, maxTokens: maxTokens) {
            if piece == thinkingSignal { continue }
            out += piece
        }
        return out
    }

    static func listModels(provider: Provider, key: String?) async throws -> [String] {
        let req = try request(provider, key: key, path: provider.kind == .anthropic ? "models?limit=100" : "models", body: nil)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AppError(friendlyError(code: code, body: String(decoding: data, as: UTF8.self), provider: provider))
        }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AppError("Unexpected reply from \(provider.name) when listing models.")
        }
        let arr = (obj["data"] as? [[String: Any]]) ?? (obj["models"] as? [[String: Any]]) ?? []
        let ids = arr.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
            .map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 }
        return Array(Set(ids)).sorted()
    }
}
