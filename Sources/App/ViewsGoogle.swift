import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Google

struct GoogleDocsSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State var search = ""
    @State var docs: [GoogleDocFile] = []
    @State var picked: Set<String> = []
    @State var loading = false
    @State var errText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "doc.text.fill").foregroundStyle(.blue)
                Text("Add Google Docs").font(.title3.bold())
                Spacer()
                if let e = store.googleEmail { Text(e).font(.caption).foregroundStyle(.secondary) }
            }
            if store.googleEmail == nil {
                Text("Connect your Google account first in Settings > Google.").foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button("Open Settings") { store.selection = .settings; dismiss() }
                }
            } else {
                HStack {
                    TextField("Search your Google Docs", text: $search).textFieldStyle(.roundedBorder).onSubmit(load)
                    Button("Search", action: load)
                }
                List(docs, selection: $picked) { d in
                    HStack {
                        Image(systemName: "doc.text").foregroundStyle(.blue)
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text("Modified " + d.modified).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .tag(d.id)
                }
                .frame(height: 290)
                .overlay {
                    if loading { ProgressView() } else if docs.isEmpty { Text("No documents found.").foregroundStyle(.secondary) }
                }
                if let errText { Text(errText).font(.caption).foregroundStyle(.red) }
                HStack {
                    Text("Select one or more (Command-click). Each is copied into this OpenBook as a source.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button("Add \(picked.count)") {
                        for d in docs where picked.contains(d.id) { store.addGoogleDoc(d) }
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(picked.isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 580)
        .onAppear(perform: load)
    }

    func load() {
        guard store.googleEmail != nil else { return }
        loading = true
        errText = nil
        Task {
            do { docs = try await store.googleListDocs(search) } catch { errText = error.localizedDescription }
            loading = false
        }
    }
}

struct GoogleSettings: View {
    @EnvironmentObject var store: AppStore
    @State var clientId = ""
    @State var secret = ""
    @State var busy = false
    @State var note: String?
    @State var showAdvanced = false

    var body: some View {
        Form {
            Section {
                if let e = store.googleEmail {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        Text("Signed in as \(e)")
                        Spacer()
                        Button("Sign out") { store.disconnectGoogle() }
                    }
                } else if store.googleSignInAvailable {
                    VStack(alignment: .leading, spacing: 8) {
                        Button { signIn(custom: false) } label: {
                            Label(busy ? "Waiting for Google..." : "Sign in with Google", systemImage: "person.crop.circle.badge.checkmark")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(busy)
                        Text("Opens Google's own sign-in page in your browser. Approve access, then come back. Free.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("This copy of OpenBook LLM doesn't include Google sign-in yet. You can still use Google Docs for free with the options below, or set up sign-in once under Advanced.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text("Google account")
            } footer: {
                Text("Signed in, you can pick any of your Google Docs as a source and turn answers and drafts into new Google Docs. Google doesn't charge for this. Your sign-in stays in the macOS Keychain.")
                    .font(.caption)
            }
            Section("Free, without signing in") {
                Label("Add a Google Doc by link: in Google Docs choose Share > General access > Anyone with the link, copy the link, then in an OpenBook choose Sources > Add > Google Doc link.", systemImage: "link")
                    .font(.callout)
                Label("Send a draft to Google Docs: the Google Doc button saves a Word file to Downloads and opens Google Drive. Drag the file in and open it with Google Docs.", systemImage: "arrow.up.doc")
                    .font(.callout)
            }
            Section {
                DisclosureGroup("Advanced: use your own Google sign-in ID", isExpanded: $showAdvanced) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Free, one time, about 5 minutes:\n1. In the Google Cloud Console, create a project.\n2. APIs & Services > Library: enable the Google Drive API (free).\n3. OAuth consent screen: External; add your Google address under Test users.\n4. Credentials > Create credentials > OAuth client ID > Desktop app.\n5. Paste the client ID and secret here, then Save and sign in.")
                            .font(.caption)
                            .textSelection(.enabled)
                        TextField("OAuth client ID", text: $clientId)
                        SecureField("OAuth client secret", text: $secret)
                        HStack {
                            Button("Save and sign in") { signIn(custom: true) }
                                .disabled(busy || clientId.trimmed.isEmpty || secret.trimmed.isEmpty)
                            Link("Open Google Cloud Console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { clientId = store.googleClientId }
    }

    func signIn(custom: Bool) {
        busy = true
        note = "Your browser opened Google's sign-in page. Approve access, then come back here."
        Task {
            do {
                try await store.connectGoogle(clientId: custom ? clientId : "", secret: custom ? secret : "")
                note = nil
                secret = ""
            } catch {
                note = error.localizedDescription
            }
            busy = false
        }
    }
}
