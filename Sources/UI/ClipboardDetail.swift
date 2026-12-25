import SwiftUI

/// Volet Presse-papiers : les dernières copies, de la plus récente à la plus ancienne.
struct ClipboardDetail: View {
    static let maximumListHeight: CGFloat = 380

    let store: ClipboardStore
    let copy: (UUID) -> Void

    var body: some View {
        HStack(spacing: 6) {
            DrawerButton(title: store.isPaused ? "Reprendre" : "Pause") { store.isPaused.toggle() }
                .accessibilityLabel(store.isPaused ? "Reprendre l’enregistrement des copies" : "Mettre en pause l’enregistrement des copies")
            DrawerButton(title: "Tout effacer") { store.clear() }
                .disabled(store.items.isEmpty)
                .opacity(store.items.isEmpty ? 0.5 : 1)
        }
        .font(Theme.drawerDetail)
        if store.items.isEmpty {
            DrawerNote(store.isPaused ? "En pause : aucune copie n’est enregistrée." : "Aucune copie récente.")
        } else {
            Text(store.isPaused ? "En pause. Cliquez pour recopier, puis ⌘V." : "Cliquez pour recopier, puis ⌘V.")
                .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.items) { item in
                        ClipRow(item: item, isCopied: store.copiedID == item.id, copy: { copy(item.id) },
                                pin: { store.togglePin(item.id) }, remove: { store.remove(item.id) })
                    }
                }
                .padding(.horizontal, 6)
            }
            // À la hauteur de la liste, sans dépasser le maximum : au-delà, elle défile.
            .frame(maxHeight: Self.maximumListHeight)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, -6)
        }
    }
}

private struct ClipRow: View {
    let item: ClipboardItem
    let isCopied: Bool
    let copy: () -> Void
    let pin: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Button(action: copy) {
                HStack(spacing: 8) {
                    preview
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(HoverRowStyle())
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("Recopie dans le presse-papiers, puis collez avec Commande V")
            VStack(spacing: 2) {
                icon(item.isPinned ? "pin.fill" : "pin", label: item.isPinned ? "Détacher" : "Épingler", action: pin)
                icon("xmark", label: "Supprimer", action: remove)
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        switch item.content {
        case .text(let text):
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.excerpt(text)).lineLimit(2)
                meta
            }
        case .image(_, _, let thumbnail):
            HStack(spacing: 8) {
                if let thumbnail, let image = NSImage(data: thumbnail) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 64, maxHeight: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: "photo").font(Theme.symbol)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Image")
                    meta
                }
            }
        case .files(let urls):
            HStack(spacing: 6) {
                Image(systemName: urls.count > 1 ? "doc.on.doc" : "doc")
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.names(urls)).lineLimit(2).truncationMode(.middle)
                    meta
                }
            }
        }
    }

    private var meta: some View {
        HStack(spacing: 4) {
            if isCopied {
                Label("Copié — puis ⌘V", systemImage: "checkmark").foregroundStyle(Theme.limit(0))
            } else {
                Text([item.source, Format.received(item.date)].compactMap(\.self).joined(separator: " · ")).lineLimit(1)
            }
        }
        .font(Theme.drawerDetail)
        .foregroundStyle(Theme.secondary)
    }

    private func icon(_ name: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 10, weight: .medium))
                .foregroundStyle(name == "pin.fill" ? Theme.primary : Theme.secondary)
                .frame(width: 20, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Seul le début est mis en page : un texte de 100 Ko ralentirait chaque rendu.
    static func excerpt(_ text: String) -> String {
        String(text.prefix(400)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func names(_ urls: [URL]) -> String {
        let names = urls.map(\.lastPathComponent)
        return names.count > 3 ? String(localized: "\(names.prefix(2).joined(separator: ", ")) et \(names.count - 2) autres") : names.joined(separator: ", ")
    }

    private var accessibilityLabel: String {
        let kind = switch item.content {
        case .text(let text): Self.excerpt(text)
        case .image: String(localized: "Image")
        case .files(let urls): Self.names(urls)
        }
        return [kind, item.isPinned ? String(localized: "épinglé") : nil, item.source, isCopied ? String(localized: "copié") : nil].compactMap(\.self).joined(separator: ", ")
    }
}
