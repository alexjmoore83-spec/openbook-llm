import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Chat

struct ChatPane: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore

    var body: some View {
        HSplitView {
            ChatListColumn()
                .frame(minWidth: 170, idealWidth: 200, maxWidth: 280)
            ConversationView(notebook: notebook)
                .frame(minWidth: 380)
        }
    }
}

struct ChatListColumn: View {
    @EnvironmentObject var store: AppStore
    @State var renaming: Chat?

    var body: some View {
        VStack(spacing: 0) {
            Button { store.newChat() } label: {
                Label("New chat", systemImage: "square.and.pencil").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .padding(10)
            .disabled(store.isBusy)
            List(selection: $store.currentChatId) {
                ForEach(store.chats) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).lineLimit(1)
                        Text(c.updated.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.secondary)
                    }
                    .tag(c.id)
                    .contextMenu {
                        Button("Rename...") { renaming = c }
                        Button("Delete chat", role: .destructive) { store.deleteChat(c.id) }
                    }
                }
            }
            .listStyle(.sidebar)
            .overlay {
                if store.chats.isEmpty {
                    Text("Chats in this OpenBook all share its sources.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
        .sheet(item: $renaming) { c in
            RenameSheet(heading: "Rename chat", name: c.title) { store.renameChat(c.id, title: $0) }
        }
    }
}

struct ConversationView: View {
    let notebook: Notebook
    @EnvironmentObject var store: AppStore
    @State var input = ""

    let quick = [
        QuickAction(title: "Summarize sources", icon: "text.alignleft", prompt: "Summarize each source in this OpenBook in one short paragraph, naming the source each time."),
        QuickAction(title: "Briefing doc", icon: "doc.richtext", prompt: "Write a briefing document from these sources: the main themes, key findings with their numbers, and where the sources agree or disagree."),
        QuickAction(title: "Key terms", icon: "character.book.closed", prompt: "List the key concepts and terms the sources define, giving each definition as the source states it."),
        QuickAction(title: "Limitations and gaps", icon: "exclamationmark.magnifyingglass", prompt: "What limitations, open questions, or gaps do the sources themselves state?"),
    ]

    var streamingHere: StreamState? {
        if let s = store.streaming, s.notebookId == notebook.id, s.mode == "chat" { return s }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if store.messages.isEmpty && streamingHere == nil { emptyState }
                        ForEach(store.messages) { m in MessageView(message: m).id(m.id) }
                        if let s = streamingHere { StreamingView(text: s.text, thinking: s.thinking) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: store.messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
                .onChange(of: store.streaming?.text.count ?? 0) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: store.currentChatId) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            composer
        }
    }

    var emptyState: some View {
        VStack(spacing: 14) {
            CoverTile(color: notebook.color, symbol: notebook.symbol, size: 64)
                .padding(.top, 40)
            Text("Ask your sources").font(Theme.serif(26, weight: .bold))
            Text("Answers come only from this OpenBook's sources. Every claim carries a marker like [S2], and the app checks that its quote really appears in that source: green found, orange close, red not found.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 480)
            if store.sources.isEmpty {
                Chip(text: "Add a source on the left to begin", icon: "arrow.left")
            }
        }
        .frame(maxWidth: .infinity)
    }

    var composer: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quick) { q in
                        Button { store.ask(q.prompt, coverage: true) } label: { Label(q.title, systemImage: q.icon) }
                            .disabled(store.isBusy || store.sources.isEmpty)
                    }
                    if !store.messages.isEmpty {
                        Button { store.clearChat() } label: { Label("Clear", systemImage: "eraser") }.disabled(store.isBusy)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Ask about your sources...", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(1...7)
                    .onSubmit(send)
                    .padding(.vertical, 4)
                Button {
                    store.setOutside(notebook.id, !notebook.outside)
                } label: {
                    Label(notebook.outside ? "Sources + general" : "Sources only", systemImage: notebook.outside ? "globe" : "lock.doc")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .foregroundStyle(notebook.outside ? Color.purple : Theme.accent)
                        .background(Capsule().fill((notebook.outside ? Color.purple : Theme.accent).opacity(0.12)))
                }
                .buttonStyle(.plain)
                .help("Sources only: answers use only this OpenBook's sources. Sources + general: the model may add general knowledge, marked [OUTSIDE].")
                if streamingHere != nil {
                    Button { store.cancelStreaming() } label: { Image(systemName: "stop.circle.fill").font(.system(size: 26)) }
                        .buttonStyle(.plain).foregroundStyle(.red)
                } else {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 26)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(input.trimmed.isEmpty ? Color.secondary : Theme.accent)
                        .disabled(input.trimmed.isEmpty || store.isBusy)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.paper))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.07), radius: 8, y: 2)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .padding(.top, 6)
        .frame(maxWidth: 900)
        .frame(maxWidth: .infinity)
    }

    func send() {
        let q = input.trimmed
        guard !q.isEmpty, !store.isBusy else { return }
        input = ""
        store.ask(q)
    }
}
