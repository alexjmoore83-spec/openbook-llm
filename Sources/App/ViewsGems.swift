import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: Gems library

struct GemsView: View {
    @EnvironmentObject var store: AppStore
    @State var selected: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Gems").font(Theme.serif(32, weight: .bold))
                    Text("Reusable working instructions, like an APA editor or a critical reviewer. Switch gems on for each OpenBook from its Gems menu.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { store.importGems() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Button {
                    selected = store.createGem(name: "New gem", icon: "sparkles", instructions: "Describe how the model should work or write when this gem is on.")
                } label: { Label("New Gem", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
            }
            .padding(28)
            Divider()
            HStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.gems) { g in
                        HStack(spacing: 10) {
                            Image(systemName: g.icon)
                                .frame(width: 28, height: 28)
                                .foregroundStyle(Theme.gold)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.gold.opacity(0.14)))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(g.name)
                                Text("In \(store.gemUsage(g.id)) OpenBook\(store.gemUsage(g.id) == 1 ? "" : "s")").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .tag(g.id)
                    }
                }
                .frame(width: 260)
                Divider()
                if let id = selected, let g = store.gems.first(where: { $0.id == id }) {
                    GemEditor(gem: g, onDelete: { selected = nil }).id(g.id)
                } else {
                    Text("Select a gem to edit it.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear { if selected == nil { selected = store.gems.first?.id } }
    }
}

struct GemEditor: View {
    @EnvironmentObject var store: AppStore
    @State var gem: Gem
    var onDelete: () -> Void
    @State var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(Theme.gemIcons, id: \.self) { i in
                        Button { gem.icon = i } label: { Label(i, systemImage: i) }
                    }
                } label: {
                    Image(systemName: gem.icon).font(.title2).foregroundStyle(Theme.gold)
                }
                .fixedSize()
                .help("Choose an icon")
                TextField("Gem name", text: $gem.name).textFieldStyle(.plain).font(Theme.serif(22, weight: .semibold))
            }
            Text("Instructions").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextEditor(text: $gem.instructions)
                .font(.body)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.paper))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.1)))
            Text("Gems shape how the model thinks, writes, and formats. They never override the source-only and citation-check rules.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Delete", role: .destructive) { confirmDelete = true }
                Button("Export .md") { store.exportGem(gem) }
                Spacer()
                Button("Save") { store.updateGem(gem) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s")
                    .disabled(store.gems.first(where: { $0.id == gem.id }) == gem)
            }
        }
        .padding(22)
        .confirmationDialog("Delete the gem \"\(gem.name)\"?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { store.deleteGem(gem.id); onDelete() }
        } message: {
            Text("It is switched off in every OpenBook that uses it.")
        }
    }
}
