import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Settings

struct SettingsView: View {
    var body: some View {
        TabView {
            ModelsSettings().tabItem { Label("Models & API Keys", systemImage: "key.horizontal") }
            WritingSettings().tabItem { Label("Writing & Citations", systemImage: "text.quote") }
            GoogleSettings().tabItem { Label("Google", systemImage: "g.circle") }
            LibrarySettings().tabItem { Label("Data", systemImage: "externaldrive") }
        }
    }
}

struct ModelsSettings: View {
    @EnvironmentObject var store: AppStore
    @State var selected: String? = "claude"

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.providers) { p in
                        HStack {
                            Circle()
                                .fill((store.keyStatus[p.id] ?? false) || p.isLocal ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                            Text(p.name)
                            Spacer()
                            if p.id == store.defaultProviderId {
                                Text("Default").font(.caption2)
                                    .padding(.horizontal, 5)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                            }
                        }
                        .tag(p.id)
                    }
                }
                HStack {
                    Button { selected = store.addCustomProvider() } label: { Image(systemName: "plus") }
                        .help("Add a custom API (any OpenAI-compatible or Anthropic-compatible endpoint)")
                    Button {
                        if let s = selected {
                            store.deleteProvider(s)
                            selected = store.providers.first?.id
                        }
                    } label: { Image(systemName: "minus") }
                    .disabled(store.providers.first(where: { $0.id == selected })?.builtIn ?? true)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 220)
            Divider()
            if let id = selected, let p = store.providers.first(where: { $0.id == id }) {
                ProviderEditor(provider: p).id(p.id)
            } else {
                Text("Select a provider").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

struct ProviderEditor: View {
    @EnvironmentObject var store: AppStore
    @State var provider: Provider
    @State var key = ""
    @State var busy = false
    @State var result: String?
    @State var resultOK = false
    @State var filter = ""

    var filtered: [String] {
        let f = filter.trimmed.lowercased()
        return f.isEmpty ? provider.models : provider.models.filter { $0.lowercased().contains(f) }
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $provider.name)
                Picker("API type", selection: $provider.kind) {
                    ForEach(ProviderKind.allCases) { k in Text(k.label).tag(k) }
                }
                TextField("Base URL", text: $provider.baseURL)
                SecureField((store.keyStatus[provider.id] ?? false) ? "Key saved in Keychain (type to replace)" : "API key", text: $key)
            } footer: {
                Text(provider.isLocal
                     ? "Runs on this Mac. No API key needed. Start Ollama, or LM Studio's local server, then press Fetch models."
                     : (provider.kind == .anthropic
                        ? "Anthropic-style APIs use https://api.anthropic.com. The app adds /v1/messages."
                        : "OpenAI-compatible APIs: enter the base URL that ends before /chat/completions, for example https://openrouter.ai/api/v1."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Model") {
                TextField("Model ID", text: $provider.model)
                if !provider.models.isEmpty {
                    TextField("Filter \(provider.models.count) models", text: $filter)
                    Menu("Choose from \(filtered.count) models") {
                        ForEach(Array(filtered.prefix(400)), id: \.self) { m in
                            Button(m) { provider.model = m }
                        }
                    }
                }
                Button("Fetch models") { fetch() }.disabled(busy)
            }
            Section {
                HStack {
                    Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    Button("Test connection") { test() }.disabled(busy)
                    Button("Make default") { store.setDefaultProvider(provider.id) }
                        .disabled(store.defaultProviderId == provider.id)
                    if busy { ProgressView().controlSize(.small) }
                }
                if let result {
                    Text(result).font(.caption).foregroundStyle(resultOK ? Color.green : Color.red).textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
    }

    func save() {
        store.saveProvider(provider, key: key.trimmed.isEmpty ? nil : key)
        key = ""
        result = "Saved."
        resultOK = true
    }

    func fetch() {
        save()
        busy = true
        Task {
            do {
                let ms = try await store.fetchModels(provider.id)
                if let p = store.providers.first(where: { $0.id == provider.id }) { provider = p }
                result = "Found \(ms.count) models."
                resultOK = true
            } catch {
                result = error.localizedDescription
                resultOK = false
            }
            busy = false
        }
    }

    func test() {
        save()
        busy = true
        Task {
            do {
                let reply = try await store.testProvider(provider.id)
                result = "Connected. \(provider.model) replied: \(reply.trimmed.prefix(80))"
                resultOK = true
            } catch {
                result = error.localizedDescription
                resultOK = false
            }
            busy = false
        }
    }
}

struct WritingSettings: View {
    @EnvironmentObject var store: AppStore
    @State var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Default citation style").font(.headline)
                Spacer()
                Picker("", selection: Binding(get: { store.defaultCiteStyle }, set: { store.setDefaultCiteStyle($0) })) {
                    ForEach(CitationStyle.allCases) { st in Text(st.label).tag(st) }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text("Used for in-text citations and the reference list. Each OpenBook can choose its own style in Write mode. References come from the publication data OpenBook finds for each source (DOI, ISBN, or title); edit any source's reference from its info button.")
                .font(.caption).foregroundStyle(.secondary)
            Divider().padding(.vertical, 4)
            Text("Master prompt").font(.headline)
            Text("Sent as instructions in Write mode, followed by any active gems. The app's source-only and citation-check rules always win if they conflict. Put personal or program-specific guidance here or in a gem.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Button("Save") { store.saveMasterPrompt(text) }.disabled(text == store.masterPrompt)
                Button("Reset to default") { text = DefaultPrompts.master }
                Spacer()
                Text("\(text.wordCount.formatted()) words").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .onAppear { text = store.masterPrompt }
    }
}

struct LibrarySettings: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        Form {
            Section("Location") {
                Text(LibraryPaths.root.path).font(.caption).textSelection(.enabled)
                Button("Show in Finder") { store.revealLibrary() }
            }
            Section("Move to another Mac") {
                Text("1. Copy OpenBook LLM.app into the other Mac's Applications folder.\n2. Click Export Data here, copy the .zip file over, and choose Import Data on the other Mac.\n3. Re-enter your API keys in Settings > Models. Keys stay in this Mac's Keychain and are never exported.")
                    .font(.callout)
                HStack {
                    Button("Export Data...") { store.exportLibrary() }
                    Button("Import Data...") { store.importLibrary() }
                }
            }
            if let s = store.statusMessage {
                Text(s).font(.caption).foregroundStyle(.green)
            }
        }
        .formStyle(.grouped)
    }
}

struct InAppSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings").font(Theme.serif(32, weight: .bold))
                Text("API keys and models, Google account, citation style, and your data. Also available from the menu bar with Command-comma.")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)
            .padding(.bottom, 14)
            SettingsView()
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
        }
    }
}
