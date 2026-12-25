import SwiftUI

extension View {
    /// Survol et curseur main, même si une autre app est active : `onHover` et `pointerStyle` ne le garantissent pas.
    func linkHover(_ onChange: @escaping (Bool) -> Void = { _ in }) -> some View {
        overlay { LinkHover(onChange: onChange).accessibilityHidden(true) }
    }
}

private struct LinkHover: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> LinkHoverView { LinkHoverView() }
    func updateNSView(_ view: LinkHoverView, context: Context) { view.onChange = onChange }
}

final class LinkHoverView: NSView {
    var onChange: (Bool) -> Void = { _ in }
    private var isHovered = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        // `inVisibleRect` suit seul la taille et la position de la vue.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Les clics vont au bouton placé dessous.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) { set(true) }
    override func mouseExited(with event: NSEvent) { set(false) }

    /// Le volet peut se fermer sous le pointeur.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isHovered {
            isHovered = false
            NSCursor.arrow.set()
        }
    }

    private func set(_ hovered: Bool) {
        guard hovered != isHovered else { return }
        isHovered = hovered
        (hovered ? NSCursor.pointingHand : .arrow).set()
        onChange(hovered)
    }
}
