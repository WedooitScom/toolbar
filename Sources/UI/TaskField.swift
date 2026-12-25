import AppKit
import SwiftUI

/// Champ d'une ligne pour ajouter ou renommer une tâche. Un clic demande le clavier ; Entrée valide, Échap le rend.
struct TaskField: NSViewRepresentable {
    var placeholder: String
    @Binding var text: String
    var focusOnAppear = false
    let onFocusRequest: () -> Void
    let onSubmit: () -> Void
    let onEscape: () -> Void

    func makeNSView(context: Context) -> TaskTextField {
        let field = TaskTextField()
        field.placeholderString = placeholder
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 12.5)
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(placeholder)
        if focusOnAppear {
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
        return field
    }

    func updateNSView(_ field: TaskTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        field.onFocusRequest = onFocusRequest
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TaskField
        init(parent: TaskField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onEscape(); return true
            default: return false
            }
        }
    }
}

/// Sans correction automatique : un titre collé reste tel quel.
final class TaskTextField: NSTextField {
    var onFocusRequest: () -> Void = {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if window?.isKeyWindow != true { onFocusRequest() }
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if let editor = currentEditor() as? NSTextView {
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
        }
        return accepted
    }

    /// Sans menu Édition, les raccourcis de texte sont traités ici.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = currentEditor() as? NSTextView,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.shift, .capsLock]) == .command,
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        switch key {
        case "v": editor.pasteAsPlainText(nil)
        case "c": copySelection(editor)
        case "x": copySelection(editor); editor.delete(nil)
        case "a": editor.selectAll(nil)
        case "z": if event.modifierFlags.contains(.shift) { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Copie marquée comme venant de Toolbar : exclue de l'historique du presse-papiers.
    private func copySelection(_ editor: NSTextView) {
        let range = editor.selectedRange()
        guard range.length > 0 else { return }
        NotesModel.write((editor.string as NSString).substring(with: range), to: .general)
    }
}
