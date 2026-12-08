import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct OpenBookLLMApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("OpenBook LLM", id: "main") {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 1100, minHeight: 680)
                .tint(Theme.accent)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New OpenBook") { store.showNewOpenBook = true }
                    .keyboardShortcut("n", modifiers: .command)
                Button("New Chat") { store.newChat() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.currentNotebook == nil)
            }
        }
        Settings {
            SettingsView()
                .environmentObject(store)
                .frame(width: 800, height: 600)
                .tint(Theme.accent)
        }
    }
}

// MARK: Theme

enum Theme {
    static let accent = Color(red: 0.14, green: 0.47, blue: 0.62)
    static let gold = Color(red: 0.96, green: 0.74, blue: 0.30)
    static let paper = Color(nsColor: .textBackgroundColor)

    static let covers: [[Color]] = [
        [Color(red: 0.25, green: 0.24, blue: 0.70), Color(red: 0.38, green: 0.56, blue: 0.96)],
        [Color(red: 0.04, green: 0.47, blue: 0.52), Color(red: 0.28, green: 0.76, blue: 0.62)],
        [Color(red: 0.76, green: 0.20, blue: 0.32), Color(red: 0.97, green: 0.53, blue: 0.38)],
        [Color(red: 0.84, green: 0.50, blue: 0.08), Color(red: 0.98, green: 0.79, blue: 0.32)],
        [Color(red: 0.15, green: 0.40, blue: 0.24), Color(red: 0.46, green: 0.71, blue: 0.37)],
        [Color(red: 0.52, green: 0.20, blue: 0.60), Color(red: 0.89, green: 0.46, blue: 0.73)],
        [Color(red: 0.22, green: 0.27, blue: 0.37), Color(red: 0.50, green: 0.58, blue: 0.69)],
        [Color(red: 0.04, green: 0.31, blue: 0.60), Color(red: 0.20, green: 0.68, blue: 0.87)],
    ]

    static let symbols = [
        "book.closed.fill", "graduationcap.fill", "brain.head.profile", "flask.fill", "building.columns.fill",
        "chart.bar.xaxis", "globe.americas.fill", "heart.text.square.fill", "person.3.fill", "leaf.fill",
        "scalemass.fill", "lightbulb.fill", "doc.text.magnifyingglass", "stethoscope", "briefcase.fill",
        "shield.lefthalf.filled", "newspaper.fill", "atom", "cpu.fill", "paintpalette.fill",
    ]

    static let gemIcons = [
        "sparkles", "wand.and.stars", "text.badge.checkmark", "square.stack.3d.up", "magnifyingglass",
        "bubble.left.and.text.bubble.right", "graduationcap", "pencil.and.outline", "list.bullet.rectangle", "checklist",
        "quote.bubble", "lightbulb", "scope", "chart.line.uptrend.xyaxis", "person.fill.questionmark",
    ]

    static func colors(_ i: Int) -> [Color] { covers[((i % covers.count) + covers.count) % covers.count] }

    static func cover(_ i: Int) -> LinearGradient {
        LinearGradient(colors: colors(i), startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }
}

struct CoverTile: View {
    let color: Int
    let symbol: String
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Theme.cover(color))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            )
    }
}

struct Chip: View {
    let text: String
    var icon: String? = nil
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.13)))
    }
}

// MARK: Helpers

func copyToPasteboard(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}

extension CitationStatus {
    var color: Color {
        switch self {
        case .verified: return .green
        case .close: return .orange
        default: return .red
        }
    }
    var symbol: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .close: return "exclamationmark.triangle.fill"
        default: return "xmark.octagon.fill"
        }
    }
    var explanation: String {
        switch self {
        case .verified: return "Quote found word for word in the source."
        case .close: return "Quote is close to the source but not exact."
        case .notFound: return "Quote NOT found in the source."
        case .noQuote: return "No supporting quote was given."
        case .unknownPassage: return "Cites a passage the model was not given."
        }
    }
}

func renderAnswer(_ text: String, report: VerificationReport?) -> AttributedString {
    var attr = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    let plain = String(attr.characters)
    guard let re = try? NSRegularExpression(pattern: Verifier.markerPattern) else { return attr }
    let matches = re.matches(in: plain, range: NSRange(plain.startIndex..., in: plain))
    for m in matches.reversed() {
        guard let r = Range(m.range, in: plain), let inner = Range(m.range(at: 1), in: plain) else { continue }
        let label = String(plain[inner])
        let color: Color
        if label == "OUTSIDE" {
            color = .purple
        } else if label.hasPrefix("GAP") {
            color = .orange
        } else if let report {
            let labels = label.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces) }
            let worst = labels.map { report.labelStatus[$0] ?? .noQuote }.min(by: { $0.rank < $1.rank }) ?? .noQuote
            color = worst.color
        } else {
            color = .secondary
        }
        let lo = plain.distance(from: plain.startIndex, to: r.lowerBound)
        let len = plain.distance(from: r.lowerBound, to: r.upperBound)
        let a = attr.characters.index(attr.startIndex, offsetBy: lo)
        let b = attr.characters.index(a, offsetBy: len)
        if label.hasPrefix("GAP") || label == "OUTSIDE" {
            attr[a..<b].foregroundColor = color
            attr[a..<b].backgroundColor = color.opacity(0.14)
            attr[a..<b].font = .system(size: 10.5, weight: .bold, design: .rounded)
        } else {
            // Passage markers become small superscript numbers next to the APA citation; the color shows whether the quote checked out.
            let nums = label.split(whereSeparator: { $0 == "," || $0 == ";" }).map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "S", with: "") }
            var rep = AttributedString("\u{2009}" + nums.joined(separator: ","))
            rep.foregroundColor = color
            rep.font = .system(size: 8.5, weight: .semibold, design: .rounded)
            rep.baselineOffset = 5
            attr.replaceSubrange(a..<b, with: rep)
        }
    }
    return attr
}

struct QuickAction: Identifiable {
    var id: String { title }
    let title: String
    let icon: String
    let prompt: String
}

// MARK: Root

struct RootView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
        }
        .sheet(isPresented: $store.showNewOpenBook) {
            OpenBookEditor(existing: nil) { name, about, color, symbol in
                store.createNotebook(name: name, about: about, color: color, symbol: symbol)
            }
        }
        .overlay(alignment: .bottom) {
            if let s = store.statusMessage {
                Label(s, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(.regularMaterial))
                    .overlay(Capsule().stroke(Color.primary.opacity(0.08)))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, 22)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: s) {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        if store.statusMessage == s { withAnimation { store.statusMessage = nil } }
                    }
            }
        }
        .task { await DevSnapshot.runIfRequested(store) }
        .alert("Something needs attention", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    @ViewBuilder
    var detail: some View {
        switch store.selection {
        case .notebook(let id):
            if let nb = store.notebooks.first(where: { $0.id == id }) {
                OpenBookView(notebook: nb).id(id)
            } else {
                LibraryHome()
            }
        case .gems:
            GemsView()
        case .style:
            StyleView()
        case .settings:
            InAppSettingsView()
        case .home, nil:
            LibraryHome()
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var store: AppStore
    @State var editing: Notebook?
    @State var deleting: Notebook?

    var body: some View {
        List(selection: $store.selection) {
            Label("All OpenBooks", systemImage: "books.vertical.fill").tag(SidebarItem.home)
            Section("OpenBooks") {
                ForEach(store.notebooks) { nb in
                    HStack(spacing: 9) {
                        CoverTile(color: nb.color, symbol: nb.symbol, size: 22)
                        Text(nb.name).lineLimit(1)
                        Spacer()
                        if let n = store.sourceCounts[nb.id], n > 0 {
                            Text("\(n)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .tag(SidebarItem.notebook(nb.id))
                    .contextMenu {
                        Button("Customize...") { editing = nb }
                        Button("Delete...", role: .destructive) { deleting = nb }
                    }
                }
            }
            Section("Workshop") {
                Label("Gems", systemImage: "sparkles").tag(SidebarItem.gems)
                Label("My Writing Style", systemImage: "signature").tag(SidebarItem.style)
                Label("Settings", systemImage: "gearshape").tag(SidebarItem.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button { store.showNewOpenBook = true } label: {
                Label("New OpenBook", systemImage: "plus")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .padding(12)
        }
        .sheet(item: $editing) { nb in
            OpenBookEditor(existing: nb) { name, about, color, symbol in
                store.updateNotebook(nb.id, name: name, about: about, color: color, symbol: symbol)
            }
        }
        .confirmationDialog("Delete this OpenBook?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { nb in
            Button("Delete \"\(nb.name)\"", role: .destructive) { store.deleteNotebook(nb.id) }
        } message: { _ in
            Text("Its sources, chats, and notes are deleted. This can't be undone.")
        }
    }
}

// MARK: Library home

struct LibraryHome: View {
    @EnvironmentObject var store: AppStore

    var needsSetup: Bool {
        guard let p = store.providers.first(where: { $0.id == store.defaultProviderId }) else { return true }
        return (!(store.keyStatus[p.id] ?? false) && !p.isLocal) || p.model.isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your OpenBooks").font(Theme.serif(34, weight: .bold))
                        Text("One OpenBook per course or research topic. Each keeps its own sources, chats, notes, and gems.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { store.showNewOpenBook = true } label: { Label("New OpenBook", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
                if needsSetup { SetupBanner() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 300), spacing: 20)], spacing: 20) {
                    NewOpenBookCard()
                    ForEach(store.notebooks) { nb in OpenBookCard(notebook: nb) }
                }
            }
            .padding(32)
        }
        .background(
            LinearGradient(colors: [Theme.accent.opacity(0.06), Color.clear], startPoint: .top, endPoint: .center)
        )
    }
}

struct SetupBanner: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "key.horizontal.fill").font(.title2).foregroundStyle(Theme.gold)
            VStack(alignment: .leading, spacing: 2) {
                Text("Connect a model to start").font(.headline)
                Text("Add a Claude API key, use another provider, or run a local model with Ollama or LM Studio on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings") { store.selection = .settings }.buttonStyle(.borderedProminent)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.gold.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.gold.opacity(0.35)))
    }
}

struct NewOpenBookCard: View {
    @EnvironmentObject var store: AppStore
    @State var hover = false

    var body: some View {
        Button { store.showNewOpenBook = true } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 34)).foregroundStyle(Theme.accent)
                Text("New OpenBook").font(Theme.serif(17, weight: .semibold))
                Text("For a course or a research topic").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 196)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent.opacity(hover ? 0.10 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct OpenBookCard: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var hover = false

    var body: some View {
        Button { store.selection = .notebook(notebook.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    Theme.cover(notebook.color)
                    Image(systemName: notebook.symbol)
                        .font(.system(size: 74, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.18))
                        .offset(x: 140, y: 18)
                    Image(systemName: notebook.symbol)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(14)
                }
                .frame(height: 104)
                .clipped()
                VStack(alignment: .leading, spacing: 5) {
                    Text(notebook.name).font(Theme.serif(17, weight: .semibold)).lineLimit(1)
                    Text(notebook.about.isEmpty ? " " : notebook.about)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    HStack(spacing: 10) {
                        Label("\(store.sourceCounts[notebook.id] ?? 0)", systemImage: "doc.on.doc")
                        Spacer()
                        Text((notebook.updated.timeIntervalSince1970 > 0 ? notebook.updated : notebook.created).formatted(.relative(presentation: .named)))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                }
                .padding(14)
            }
            .background(Theme.paper)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.08)))
            .shadow(color: .black.opacity(hover ? 0.16 : 0.07), radius: hover ? 14 : 6, y: hover ? 6 : 2)
            .scaleEffect(hover ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hover)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct OpenBookEditor: View {
    var existing: Notebook?
    var onSave: (String, String, Int, String) -> Void
    @Environment(\.dismiss) var dismiss
    @State var name: String
    @State var about: String
    @State var color: Int
    @State var symbol: String

    init(existing: Notebook?, onSave: @escaping (String, String, Int, String) -> Void) {
        self.existing = existing
        self.onSave = onSave
        _name = State(initialValue: existing?.name ?? "")
        _about = State(initialValue: existing?.about ?? "")
        _color = State(initialValue: existing?.color ?? Int.random(in: 0..<Theme.covers.count))
        _symbol = State(initialValue: existing?.symbol ?? "book.closed.fill")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Theme.cover(color)
                HStack(spacing: 14) {
                    CoverTile(color: color, symbol: symbol, size: 54)
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(.white.opacity(0.6), lineWidth: 2))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.trimmed.isEmpty ? "New OpenBook" : name).font(Theme.serif(24, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                        Text(existing == nil ? "A home for one course or research topic" : "Customize this OpenBook")
                            .font(.callout).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(20)
            }
            .frame(height: 118)
            VStack(alignment: .leading, spacing: 14) {
                TextField("Name, for example Research Methods Seminar", text: $name)
                    .textFieldStyle(.roundedBorder).font(.title3)
                TextField("Short description (optional)", text: $about, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...3)
                Text("Cover").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(0..<Theme.covers.count, id: \.self) { i in
                        Circle()
                            .fill(Theme.cover(i))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.primary, lineWidth: color == i ? 2.5 : 0).padding(-3))
                            .onTapGesture { color = i }
                    }
                }
                Text("Symbol").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 6), count: 10), spacing: 6) {
                    ForEach(Theme.symbols, id: \.self) { s in
                        Image(systemName: s)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 34, height: 34)
                            .foregroundStyle(symbol == s ? Color.white : Color.primary)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(symbol == s ? AnyShapeStyle(Theme.cover(color)) : AnyShapeStyle(Color.secondary.opacity(0.1))))
                            .onTapGesture { symbol = s }
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                    Button(existing == nil ? "Create OpenBook" : "Save") {
                        onSave(name, about, color, symbol)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
            .padding(20)
        }
        .frame(width: 520)
    }
}

struct RenameSheet: View {
    var heading: String
    @State var name: String
    var onSave: (String) -> Void
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading).font(.title3.bold())
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit { onSave(name); dismiss() }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") { onSave(name); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 400)
    }
}
