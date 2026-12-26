import SwiftUI

/// Forme de la languette repliée.
enum BarShape: String, CaseIterable, Sendable { case wave, tab, line }

enum BarSize: String, CaseIterable, Sendable {
    case small, medium, large

    /// Longueur du trait lumineux, hors alerte.
    var length: CGFloat { switch self { case .small: 52; case .medium: 72; case .large: 100 } }
    /// Hauteur de la bande de survol, bien plus haute que le trait.
    var hoverHeight: CGFloat { switch self { case .small: 180; case .medium: 260; case .large: 360 } }
}

/// Éclat de la lumière au repos. Les alertes gardent le leur.
enum BarGlow: String, CaseIterable, Sendable {
    case discreet, normal, vivid

    var lightWidth: CGFloat { switch self { case .discreet: 3; case .normal: 4; case .vivid: 4.5 } }
    var opacity: Double { self == .discreet ? 0.7 : 1 }
    /// Débord du filet sombre : le blanc plein en demande un peu plus sur un fond blanc.
    var rim: CGFloat { self == .discreet ? 0.6 : 1 }
    /// Force du halo, 1 pour celui des alertes.
    var halo: Double { switch self { case .discreet: 0; case .normal: 0.45; case .vivid: 0.8 } }
    /// Verre au repos : largeur, et hauteur ajoutée à la longueur du trait.
    var wave: CGSize { switch self { case .discreet: CGSize(width: 7, height: 36); case .normal: CGSize(width: 12, height: 44); case .vivid: CGSize(width: 15, height: 52) } }
    var tab: CGSize { switch self { case .discreet: CGSize(width: 10, height: 14); case .normal: CGSize(width: 12, height: 16); case .vivid: CGSize(width: 14, height: 18) } }
}

/// Réglages de la barre. Une valeur absente ou inconnue donne le choix par défaut.
struct BarSettings: Equatable, Sendable {
    static let shapeKey = "bar.shape"
    static let sizeKey = "bar.size"
    static let glowKey = "bar.glow"
    static let discKey = "bar.disc"
    static let limitKey = "bar.limit"
    static let meetingKey = "bar.meeting"
    static let leadKey = "bar.meetingLead"
    static let keys = [shapeKey, sizeKey, glowKey, discKey, limitKey, meetingKey, leadKey]
    static let leads = [5, 10, 15, 20, 30]
    static let defaultLead = 15

    var shape = BarShape.wave
    var size = BarSize.medium
    var glow = BarGlow.normal
    var showsDisc = true
    var showsLimit = true
    var showsMeeting = true
    /// Minutes avant la réunion.
    var lead = defaultLead

    init() {}

    init(defaults: UserDefaults) {
        shape = defaults.string(forKey: Self.shapeKey).flatMap(BarShape.init) ?? shape
        size = defaults.string(forKey: Self.sizeKey).flatMap(BarSize.init) ?? size
        glow = defaults.string(forKey: Self.glowKey).flatMap(BarGlow.init) ?? glow
        showsDisc = defaults.object(forKey: Self.discKey) as? Bool ?? showsDisc
        showsLimit = defaults.object(forKey: Self.limitKey) as? Bool ?? showsLimit
        showsMeeting = defaults.object(forKey: Self.meetingKey) as? Bool ?? showsMeeting
        if let value = defaults.object(forKey: Self.leadKey) as? Int, Self.leads.contains(value) { lead = value }
    }
}

enum BarAlert: Equatable, Sendable {
    /// Pourcentage utilisé de la limite Claude.
    case limit(Int)
    /// Minutes avant la réunion, 0 une fois commencée.
    case meeting(Int)

    /// Volet qui explique l'alerte.
    var item: TabItem { switch self { case .limit: .claude; case .meeting: .agenda } }
}

struct BarState: Equatable, Sendable {
    var alert: BarAlert?
    var hasDisc = false

    /// La réunion passe avant la limite.
    init(limit: Int? = nil, minutes: Int? = nil, hasDisc: Bool = false) {
        alert = minutes.map(BarAlert.meeting) ?? limit.map(BarAlert.limit)
        self.hasDisc = hasDisc
    }

    /// Pourcentage à montrer : la plus haute des limites encore valables, si elle atteint le seuil des alertes.
    static func limit(_ limits: SubscriptionLimits?, threshold: Int, now: Date) -> Int? {
        let current = limits?.current(at: now)
        guard let used = [current?.session?.used, current?.week?.used].compactMap(\.self).max(), used >= Double(threshold) else { return nil }
        return Int(used)
    }
}

/// Géométrie de la barre dans un repère dont l'origine est en haut à gauche, collée au bord droit et centrée en hauteur.
struct BarLayout: Equatable, Sendable {
    static let discDiameter: CGFloat = 23
    static let bandWidth: CGFloat = 6

    var shape = BarShape.wave
    var size = BarSize.medium
    var glow = BarGlow.normal
    /// Volet de l'alerte en cours, nil sans alerte.
    var alertItem: TabItem?
    var hasDisc = false

    private var hasAlert: Bool { alertItem != nil }
    var lightLength: CGFloat { size.length * (hasAlert ? 1.5 : 1) }
    var lightWidth: CGFloat { hasAlert ? 3 : glow.lightWidth }
    /// Icône et nombre : le trait seul n'en a pas.
    var showsText: Bool { hasAlert && shape != .line }

    var bodySize: CGSize {
        let length = lightLength
        switch (shape, hasDisc, hasAlert) {
        case (.wave, false, false): return CGSize(width: glow.wave.width, height: length + glow.wave.height)
        case (.wave, true, false): return CGSize(width: 36, height: max(length + 50, 112))
        case (.wave, false, true): return CGSize(width: 36, height: max(length + 50, 124))
        case (.wave, true, true): return CGSize(width: 38, height: max(length + 50, 160))
        case (.tab, false, false): return CGSize(width: glow.tab.width, height: length + glow.tab.height)
        case (.tab, true, _): return CGSize(width: 36, height: max(length + 14, hasAlert ? 100 : 44))
        case (.tab, false, true): return CGSize(width: 31, height: max(length + 14, 66))
        case (.line, _, _): return CGSize(width: lightWidth + (hasDisc ? 4 + Self.discDiameter : 2), height: length)
        }
    }

    var outline: EdgeOutline {
        let body = bodySize
        let wave = WaveOutline(width: shape == .wave ? body.width : 0, height: body.height, swell: hasDisc || hasAlert ? 1 : 0)
        return EdgeOutline(tab: TabOutline(width: shape == .tab ? body.width : 0, height: body.height), wave: wave)
    }

    var light: BarLight {
        let inset: CGFloat = switch shape {
        case .line: 2 + lightWidth / 2
        // Au milieu du verre, tant qu'il est vide.
        case .tab where !hasDisc && !hasAlert: bodySize.width / 2
        case .tab, .wave: 5
        }
        return BarLight(wave: outline.wave, length: lightLength, inset: inset, width: lightWidth)
    }

    /// Distance du bord droit au centre du disque et des textes, à droite de la lumière (vague) ou à sa gauche.
    private var contentInset: CGFloat {
        switch shape {
        case .wave: (bodySize.width - 1 - lightWidth) / 2
        case .tab: (bodySize.width + 5 + lightWidth / 2) / 2
        case .line: 4 + lightWidth + Self.discDiameter / 2
        }
    }

    /// Largeur des textes, sans toucher la lumière.
    var textWidth: CGFloat { shape == .wave ? 26 : 21 }

    func discCenter(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width - contentInset, y: size.height / 2 - (hasDisc && showsText ? 27 : 0))
    }

    func textCenter(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width - contentInset, y: size.height / 2 + (hasDisc ? 15 : 0))
    }

    private func disc(in size: CGSize) -> CGRect {
        let center = discCenter(in: size), radius = Self.discDiameter / 2
        return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    /// Forme visible, celle qui reçoit le pointeur.
    func visiblePath(in size: CGSize) -> Path {
        let rect = CGRect(origin: .zero, size: size)
        guard shape == .line else { return outline.path(in: rect) }
        let line = light.path(in: rect).strokedPath(StrokeStyle(lineWidth: lightWidth, lineCap: .round))
        return hasDisc ? line.union(Path(ellipseIn: disc(in: size))) : line
    }

    /// Bande de survol au bord de l'écran : jamais plus courte que la forme, jamais plus haute que l'écran.
    func band(in size: CGSize) -> CGRect {
        let height = min(max(self.size.hoverHeight, visiblePath(in: size).boundingRect.height), size.height)
        return CGRect(x: size.width - Self.bandWidth, y: (size.height - height) / 2, width: Self.bandWidth, height: height)
    }

    func isHovered(at point: CGPoint, in size: CGSize) -> Bool {
        band(in: size).contains(point) || visiblePath(in: size).contains(point)
    }

    /// Volet à ouvrir : Musique sur le disque, sinon celui de l'alerte. `point` nil : ouverture sans pointeur.
    func target(at point: CGPoint?, in size: CGSize) -> TabItem? {
        if hasDisc, let point, Path(ellipseIn: disc(in: size)).contains(point) { return .music }
        return alertItem
    }
}

/// Bosse de verre au bord de l'écran. `swell` : 0 au repos, 1 gonflée autour de son contenu.
struct WaveOutline: Equatable, Sendable {
    var width: CGFloat = 0
    var height: CGFloat = 0
    var swell: CGFloat = 0

    /// Moitié haute du contour, du bord de l'écran au milieu : fin de la courbe et points de contrôle.
    private func upperCurve(in rect: CGRect) -> (start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
        let top = rect.midY - height / 2, left = rect.maxX - width
        func y(_ rest: CGFloat, _ swollen: CGFloat) -> CGFloat { top + (rest + (swollen - rest) * swell) * height }
        return (CGPoint(x: rect.maxX, y: top), CGPoint(x: rect.maxX, y: y(0.24, 0.2)), CGPoint(x: left, y: y(0.2, 0.17)), CGPoint(x: left, y: y(0.5, 0.4)))
    }

    func path(in rect: CGRect) -> Path {
        guard width > 0.5, height > 0.5 else { return Path() }
        let (start, control1, control2, end) = upperCurve(in: rect)
        func mirrored(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: 2 * rect.midY - point.y) }
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX + Theme.edgeBleed, y: start.y))
        path.addLine(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        path.addLine(to: mirrored(end))
        path.addCurve(to: mirrored(start), control1: mirrored(control2), control2: mirrored(control1))
        path.addLine(to: CGPoint(x: rect.maxX + Theme.edgeBleed, y: mirrored(start).y))
        path.closeSubpath()
        return path
    }

    /// Ligne de largeur `width` qui suit le contour, à 1 point à l'intérieur, sur `length` centrée au milieu, sans sortir de l'écran.
    func line(length: CGFloat, width lineWidth: CGFloat, in rect: CGRect) -> Path {
        let inset = lineWidth / 2 + 1
        let (start, control1, control2, end) = upperCurve(in: rect)
        let middle = CGPoint(x: end.x, y: rect.midY)
        // Du milieu vers le haut : partie droite, puis courbe à rebours.
        let steps = 40
        let curve = (0...steps).map { step -> CGPoint in
            let t = 1 - CGFloat(step) / CGFloat(steps), u = 1 - t
            let (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
            return CGPoint(x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                           y: a * start.y + b * control1.y + c * control2.y + d * end.y)
        }
        var points = [CGPoint(x: middle.x + inset, y: middle.y)]
        var (previous, remaining) = (middle, length / 2)
        for point in curve where remaining > 0 {
            let (dx, dy) = (point.x - previous.x, point.y - previous.y)
            let distance = hypot(dx, dy)
            guard distance > 0.001 else { continue }
            let part = min(remaining / distance, 1)
            points.append(CGPoint(x: previous.x + dx * part - dy / distance * inset, y: previous.y + dy * part + dx / distance * inset))
            (previous, remaining) = (point, remaining - distance)
        }
        // Vague au repos, plus fine que la ligne vers ses pointes : la courbure est réduite pour rester à l'écran, sans angle.
        let (base, limit, reach) = (points[0].x, rect.maxX - lineWidth / 2 - 0.5, points.map(\.x).max() ?? 0)
        if reach > limit { points = points.map { CGPoint(x: base + ($0.x - base) * max(limit - base, 0) / (reach - base), y: $0.y) } }
        let lower = points.dropFirst().map { CGPoint(x: $0.x, y: 2 * rect.midY - $0.y) }
        var path = Path()
        path.addLines(points.reversed() + lower)
        return path
    }
}

/// Contour de la languette, repliée ou déployée : la vague s'aplatit pendant que la languette s'élargit.
struct EdgeOutline: Shape, Equatable {
    var tab: TabOutline
    var wave = WaveOutline()

    var animatableData: AnimatablePair<TabOutline.AnimatableData, AnimatablePair<TabOutline.Pair, CGFloat>> {
        get { .init(tab.animatableData, .init(.init(wave.width, wave.height), wave.swell)) }
        set {
            tab.animatableData = newValue.first
            wave = WaveOutline(width: newValue.second.first.first, height: newValue.second.first.second, swell: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        let (tab, wave) = (tab.path(in: rect), wave.path(in: rect))
        if wave.isEmpty { return tab }
        return tab.isEmpty ? wave : tab.union(wave)
    }
}

/// Ligne lumineuse : le long de la vague, sinon verticale à `inset` du bord de l'écran.
struct BarLight: Shape, Equatable {
    var wave: WaveOutline
    var length: CGFloat
    var inset: CGFloat
    var width: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<TabOutline.Pair, CGFloat>, AnimatablePair<TabOutline.Pair, CGFloat>> {
        get { .init(.init(.init(wave.width, wave.height), wave.swell), .init(.init(length, inset), width)) }
        set {
            wave = WaveOutline(width: newValue.first.first.first, height: newValue.first.first.second, swell: newValue.first.second)
            (length, inset, width) = (newValue.second.first.first, newValue.second.first.second, newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        // Les bouts arrondis comptent dans la longueur.
        let length = max(length - width, 0)
        if wave.width > 0.5 { return wave.line(length: length, width: width, in: rect) }
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX - inset, y: rect.midY - length / 2))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.midY + length / 2))
        return path
    }
}
