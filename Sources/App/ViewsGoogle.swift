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
                    SettingsLink { Text("Open Settings") }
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

    var body: some View {
        Form {
            Section {
                if let e = store.googleEmail {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        Text("Connected as \(e)")
                        Spacer()
                        Button("Disconnect") { store.disconnectGoogle() }
                    }
                } else {
                    TextField("OAuth client ID", text: $clientId)
                    SecureField("OAuth client secret", text: $secret)
                    HStack {
                        Button(busy ? "Waiting for Google..." : "Connect Google Account") { connect() }
                            .disabled(busy || clientId.trimmed.isEmpty || secret.trimmed.isEmpty)
                        if busy { ProgressView().controlSize(.small) }
                    }
                }
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            } header: {
                Text("Google account")
            } footer: {
                Text("Lets OpenBook LLM read your Google Docs as sources and create new, editable Google Docs from answers, drafts, and notes. The sign-in token stays in your macOS Keychain.")
                    .font(.caption)
            }
            Section("One-time setup (about 5 minutes)") {
                Text("1. Open the Google Cloud Console and create a project (any name).\n2. APIs & Services > Library: enable the Google Drive API.\n3. OAuth consent screen: choose External, enter an app name and your email, and add your own Google address under Test users.\n4. Credentials > Create credentials > OAuth client ID > Application type: Desktop app.\n5. Paste the client ID and client secret above and press Connect.\nGoogle warns that the app is unverified because it is your own private project. Choose Continue.")
                    .font(.callout)
                    .textSelection(.enabled)
                Link("Open Google Cloud Console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
            }
        }
        .formStyle(.grouped)
        .onAppear { clientId = store.googleClientId }
    }

    func connect() {
        busy = true
        note = "A browser window opened. Sign in, allow access, then come back here."
        Task {
            do {
                try await store.connectGoogle(clientId: clientId, secret: secret)
                note = nil
                secret = ""
            } catch {
                note = error.localizedDescription
            }
            busy = false
        }
    }
}
