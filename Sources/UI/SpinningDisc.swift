import AppKit
import SwiftUI

/// Petit disque de la barre. L'image est dessinée une fois ; Core Animation la fait tourner, sans travail de l'app.
struct SpinningDisc: NSViewRepresentable {
    let cover: NSImage?
    let isSpinning: Bool

    func makeNSView(context: Context) -> DiscView { DiscView() }

    func updateNSView(_ view: DiscView, context: Context) {
        view.cover = cover
        view.isSpinning = isSpinning
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: DiscView, context: Context) -> CGSize? {
        CGSize(width: BarLayout.discDiameter, height: BarLayout.discDiameter)
    }
}

final class DiscView: NSView {
    static let animationKey = "rotation"

    var cover: NSImage? {
        didSet { if cover !== oldValue { showImage() } }
    }
    var isSpinning = false { didSet { if isSpinning != oldValue { updateAnimation() } } }
    let disc = CALayer()
    private var image: CGImage?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: BarLayout.discDiameter, height: BarLayout.discDiameter))
        wantsLayer = true
        layer?.addSublayer(disc)
        showImage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = bounds
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    /// Core Animation oublie l'animation d'un calque sorti de sa fenêtre.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAnimation()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// À l'écran, seul le calque est visible. Une capture (`cacheDisplay`) ne le voit pas : elle reçoit ce dessin fixe.
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current, !context.isDrawingToScreen, let image else { return }
        context.imageInterpolation = .high
        context.cgContext.draw(image, in: bounds)
    }

    private func showImage() {
        image = Self.render(cover)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.contents = image
        CATransaction.commit()
        needsDisplay = true
    }

    private func updateAnimation() {
        disc.removeAnimation(forKey: Self.animationKey)
        guard isSpinning, window != nil else { return }
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = -2 * Double.pi
        rotation.duration = 6
        rotation.repeatCount = .infinity
        rotation.isRemovedOnCompletion = false
        disc.add(rotation, forKey: Self.animationKey)
    }

    /// Pochette ronde percée au centre ; sans pochette, un disque sombre et une note.
    static func render(_ cover: NSImage?) -> CGImage? {
        let scale: CGFloat = 4, side = BarLayout.discDiameter
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side * scale), pixelsHigh: Int(side * scale), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        if let cover {
            MenuBarLabel.roundImage(cover, diameter: side).draw(in: rect)
        } else {
            NSColor(white: 0.13, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect).fill()
            for inset in [3.2, 5] {
                let groove = NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
                NSColor.white.withAlphaComponent(0.16).setStroke()
                groove.lineWidth = 0.5
                groove.stroke()
            }
            let symbol = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold).applying(.init(paletteColors: [.white])))
            if let symbol {
                symbol.draw(in: CGRect(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2, width: symbol.size.width, height: symbol.size.height))
            }
        }
        // Filet sombre sous le liseré blanc : le disque se détache aussi sur un fond clair.
        for (inset, width, color) in [(0.25, 0.5, NSColor.black.withAlphaComponent(0.4)), (1, 1, .white)] as [(CGFloat, CGFloat, NSColor)] {
            let rim = NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
            rim.lineWidth = width
            color.setStroke()
            rim.stroke()
        }
        if cover != nil {
            let hole = CGRect(x: rect.midX - 2, y: rect.midY - 2, width: 4, height: 4)
            context.cgContext.setBlendMode(.clear)
            context.cgContext.fillEllipse(in: hole)
            context.cgContext.setBlendMode(.normal)
            NSColor.white.setStroke()
            let ring = NSBezierPath(ovalIn: hole.insetBy(dx: -0.4, dy: -0.4))
            ring.lineWidth = 0.8
            ring.stroke()
        }
        return bitmap.cgImage
    }
}
