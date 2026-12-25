import AppKit
import SwiftUI

/// Éditeur de texte brut d'une note. Un clic demande le clavier ; Échap le rend.
struct NoteEditor: NSViewRepresentable {
    let model: NotesModel
    let tab: TabModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NoteTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let text = scroll.documentView as! NoteTextView
        text.delegate = context.coordinator
        text.string = model.active.text
        context.coordinator.noteID = model.active.id
        text.setAccessibilityLabel(String(localized: "Note \(model.activeIndex + 1)"))
        configure(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NoteTextView else { return }
        configure(text)
        text.isEditable = model.isEditable
        if context.coordinator.noteID != model.active.id {
            // Autre note : l'historique d'annulation de la précédente ne s'applique plus.
            context.coordinator.noteID = model.active.id
            text.string = model.active.text
            text.undoManager?.removeAllActions(withTarget: text.textStorage as Any)
            text.setAccessibilityLabel(String(localized: "Note \(model.activeIndex + 1)"))
        } else if text.string != model.active.text {
            text.string = model.active.text
        }
    }

    private func configure(_ text: NoteTextView) {
        text.onFocusRequest = { [weak tab] in tab?.beginEditing() }
        text.onEscape = { [weak tab] in tab?.endEditing() }
        text.onNew = { [weak model] in model?.create() }
        text.onSelect = { [weak model] in model?.select(index: $0) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let model: NotesModel
        var noteID: UUID?

        init(model: NotesModel) { self.model = model }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NSTextView else { return }
            model.setText(text.string)
        }
    }
}

/// Texte brut, sans correction ni substitution : ce qui est collé reste intact.
final class NoteTextView: NSTextView {
    var onFocusRequest: () -> Void = {}
    var onEscape: () -> Void = {}
    var onNew: () -> Void = {}
    var onSelect: (Int) -> Void = { _ in }

    override class func scrollableTextView() -> NSScrollView {
        let scroll = NSScrollView()
        let text = NoteTextView(frame: .zero)
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        return scroll
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setUp()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) n'est pas utilisé") }

    private func setUp() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = false
        drawsBackground = false
        font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textColor = .labelColor
        insertionPointColor = .labelColor
        textContainerInset = NSSize(width: 0, height: 4)
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        if #available(macOS 15.1, *) { writingToolsBehavior = .none }
    }

    /// La languette est en arrière-plan : le premier clic place déjà le curseur.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if window?.isKeyWindow != true { onFocusRequest() }
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    /// Sans menu Édition, les raccourcis sont traités ici.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.shift, .capsLock]) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        switch key {
        case "v": pasteAsPlainText(nil)
        case "c": copy(nil)
        case "x": cut(nil)
        case "a": selectAll(nil)
        case "z": if shift { undoManager?.redo() } else { undoManager?.undo() }
        case "n": onNew()
        case "1", "2", "3", "4", "5", "6", "7", "8", "9": onSelect(Int(key)! - 1)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    /// Copie et coupe marquées : l'historique du presse-papiers ne garde pas le contenu des notes.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        // Texte brut seulement, sélections multiples mises bout à bout.
        let text = string as NSString
        let selected = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.map(text.substring(with:)).joined(separator: "\n")
        guard !selected.isEmpty else { return false }
        NotesModel.write(selected, to: pboard)
        return true
    }

    /// ⌘C et ⌘X passent toujours par la copie marquée ci-dessus.
    override func copy(_ sender: Any?) {
        _ = writeSelection(to: .general, types: writablePasteboardTypes)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, writeSelection(to: .general, types: writablePasteboardTypes) else { return }
        delete(sender)
    }
}
