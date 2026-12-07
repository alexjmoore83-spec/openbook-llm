import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: OpenBook workspace

struct OpenBookView: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var tab = 0
    @State var customizing = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if !store.activeGems.isEmpty { activeGemsRow }
            Divider()
            HSplitView {
                if store.showSources {
                    SourcesPanel(notebook: notebook)
                        .frame(minWidth: 250, idealWidth: 290, maxWidth: 420)
                }
                VStack(spacing: 0) {
                    HStack {
                        TabBar(tab: $tab)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    switch tab {
                    case 0: ChatPane(notebook: notebook)
                    case 1: WriteView(notebook: notebook)
                    default: NotesView(notebook: notebook)
                    }
                }
                .frame(minWidth: 560)
            }
        }
        .navigationTitle(notebook.name)
        .sheet(isPresented: $customizing) {
            OpenBookEditor(existing: notebook) { n, a, c, s in store.updateNotebook(notebook.id, name: n, about: a, color: c, symbol: s) }
        }
    }

    var header: some View {
        HStack(spacing: 14) {
            CoverTile(color: notebook.color, symbol: notebook.symbol, size: 46)
                .shadow(color: Theme.colors(notebook.color)[0].opacity(0.35), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(notebook.name).font(Theme.serif(22, weight: .bold)).lineLimit(1)
                Text(notebook.about.isEmpty
                     ? "\(store.sources.count) source\(store.sources.count == 1 ? "" : "s") · \(store.chats.count) chat\(store.chats.count == 1 ? "" : "s") · \(store.notes.count) note\(store.notes.count == 1 ? "" : "s")"
                     : notebook.about)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            GemsMenu()
            ModelMenu(notebook: notebook)
            Button { withAnimation { store.showSources.toggle() } } label: { Image(systemName: "sidebar.left") }
                .help(store.showSources ? "Hide sources" : "Show sources")
            Button { customizing = true } label: { Image(systemName: "slider.horizontal.3") }
                .help("Customize this OpenBook")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(
            LinearGradient(colors: [Theme.colors(notebook.color)[0].opacity(0.16), Theme.colors(notebook.color)[1].opacity(0.05)],
                           startPoint: .leading, endPoint: .trailing)
        )
    }

    var activeGemsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Active gems").font(.caption).foregroundStyle(.secondary)
                ForEach(store.activeGems) { g in
                    Button { store.toggleGem(g.id) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: g.icon)
                            Text(g.name)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(Theme.gold.opacity(0.95))
                        .background(Capsule().fill(Theme.gold.opacity(0.16)))
                    }
                    .buttonStyle(.plain)
                    .help("Turn off \(g.name) for this OpenBook")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
    }
}

struct TabBar: View {
    @Binding var tab: Int
    @Namespace var ns
    private let items: [(String, String)] = [("Chat", "bubble.left.and.bubble.right"), ("Write", "pencil.and.outline"), ("Notes", "note.text")]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<items.count, id: \.self) { i in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { tab = i }
                } label: {
                    Label(items[i].0, systemImage: items[i].1)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .foregroundStyle(tab == i ? Theme.accent : Color.secondary)
                        .background {
                            if tab == i {
                                Capsule().fill(Theme.accent.opacity(0.15)).matchedGeometryEffect(id: "tab", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }
}

struct GemsMenu: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        Menu {
            Section("Gems in this OpenBook") {
                ForEach(store.gems) { g in
                    Toggle(isOn: Binding(get: { store.activeGemIds.contains(g.id) }, set: { _ in store.toggleGem(g.id) })) {
                        Label(g.name, systemImage: g.icon)
                    }
                }
            }
            Divider()
            Button("Manage gems...") { store.selection = .gems }
        } label: {
            Label(store.activeGemIds.isEmpty ? "Gems" : "Gems (\(store.activeGemIds.count))", systemImage: "sparkles")
        }
        .fixedSize()
        .help("Switch gems on or off for this OpenBook")
    }
}

struct ModelMenu: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var open = false

    var provider: Provider? { store.providers.first { $0.id == (notebook.providerId ?? store.defaultProviderId) } }

    var modelName: String {
        guard let p = provider else { return "Choose a model" }
        if notebook.providerId == p.id, !notebook.model.isEmpty { return notebook.model }
        return p.model.isEmpty ? p.name : p.model
    }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                Text(modelName).lineLimit(1).frame(maxWidth: 220)
                if notebook.thinking != "off" {
                    Chip(text: "Thinking: " + notebook.thinking.capitalized, icon: "brain", color: .purple)
                }
                Image(systemName: "chevron.down").font(.caption2)
            }
        }
        .help("Model and thinking level for this OpenBook")
        .popover(isPresented: $open, arrowEdge: .bottom) { ModelPickerPanel(notebook: notebook) }
    }
}

struct ModelPickerPanel: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var providerId = ""
    @State var filter = ""
    @State var busy = false
    @State var note: String?

    var provider: Provider? { store.providers.first { $0.id == providerId } }

    var current: String {
        if notebook.providerId == providerId && !notebook.model.isEmpty { return notebook.model }
        return provider?.model ?? ""
    }

    var filtered: [String] {
        let f = filter.trimmed.lowercased()
        let all = provider?.models ?? []
        return f.isEmpty ? all : all.filter { $0.lowercased().contains(f) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Model for this OpenBook").font(.headline)
            Picker("Provider", selection: $providerId) {
                ForEach(store.providers) { p in
                    Text(p.name + (((store.keyStatus[p.id] ?? false) || p.isLocal) ? "" : " (no key yet)")).tag(p.id)
                }
            }
            HStack {
                TextField("Search \(provider?.models.count ?? 0) models", text: $filter).textFieldStyle(.roundedBorder)
                Button { fetch() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Fetch every model this key can use")
                    .disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
            if filtered.isEmpty {
                Text((provider?.models.isEmpty ?? true) ? "No model list yet. Press the refresh button to load every model your key can use." : "No models match.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                List(Array(filtered.prefix(600)), id: \.self) { m in
                    HStack {
                        Text(m).font(.callout)
                        Spacer()
                        if m == current { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { store.setNotebookModel(notebook.id, providerId: providerId, model: m) }
                }
                .frame(height: 230)
            }
            Divider()
            Text("Thinking level").font(.subheadline.weight(.semibold))
            Picker("Thinking", selection: Binding(get: { notebook.thinking }, set: { store.setThinking(notebook.id, $0) })) {
                Text("Off").tag("off")
                Text("Low").tag("low")
                Text("Medium").tag("medium")
                Text("High").tag("high")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("Higher levels let reasoning models think longer before answering: slower, often more careful. Claude uses extended thinking; other providers receive a reasoning-effort setting. Models without reasoning ignore it or report an error.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let note { Text(note).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Use app default") { store.setNotebookProvider(notebook.id, nil) }
                Spacer()
                Button("API keys and settings...") { store.selection = .settings }
            }
            .font(.caption)
        }
        .padding(16)
        .frame(width: 400)
        .onAppear { providerId = notebook.providerId ?? store.defaultProviderId }
    }

    func fetch() {
        busy = true
        note = nil
        Task {
            do { _ = try await store.fetchModels(providerId) } catch { note = error.localizedDescription }
            busy = false
        }
    }
}
