import SwiftUI

/// Contour unique de la languette et du volet, collé au bord droit du rectangle.
/// Sert au dessin et au hit-test, pour que les clics hors de la forme visible passent toujours.
struct TabOutline: Shape, Equatable {
    var width: CGFloat
    var height: CGFloat
    var drawerWidth: CGFloat = 0
    var drawerHeight: CGFloat = 0
    /// Décalage vertical du centre du volet par rapport au centre de la languette.
    var drawerOffset: CGFloat = 0

    typealias Pair = AnimatablePair<CGFloat, CGFloat>
    var animatableData: AnimatablePair<Pair, AnimatablePair<Pair, CGFloat>> {
        get { .init(.init(width, height), .init(.init(drawerWidth, drawerHeight), drawerOffset)) }
        set {
            (width, height) = (newValue.first.first, newValue.first.second)
            (drawerWidth, drawerHeight) = (newValue.second.first.first, newValue.second.first.second)
            drawerOffset = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        // Sans largeur, le liseré tracerait une ligne au bord de l'écran.
        guard width > 0.5 else { return Path() }
        // L'animation élastique peut dépasser légèrement ses bornes.
        let width = max(width, 0), height = max(height, 0)
        let right = rect.maxX, left = right - width
        let top = rect.midY - height / 2, bottom = rect.midY + height / 2
        let corner = min(Theme.cornerRadius, width * 0.55)
        let flare = min(Theme.edgeFlare, width * 0.45)

        var corners = [Corner(right + Theme.edgeBleed, top - flare, 0), Corner(right, top - flare, 0), Corner(right, top, flare)]
        if drawerWidth > 0.5, drawerHeight > 0.5 {
            let drawerLeft = left - drawerWidth
            // Un volet plus haut que la languette ne la dépasse que progressivement pendant sa sortie.
            let progress = min(drawerWidth / Theme.drawerWidth, 1)
            let center = rect.midY + drawerOffset
            var drawerTop = center - drawerHeight / 2, drawerBottom = center + drawerHeight / 2
            if drawerTop < top { drawerTop = top - (top - drawerTop) * progress }
            if drawerBottom > bottom { drawerBottom = bottom + (drawerBottom - bottom) * progress }
            // De la languette vers le volet : raccord rentrant s'il commence plus bas, saillant s'il la dépasse,
            // aucun s'il est aligné.
            func junction(_ edge: CGFloat, _ drawerEdge: CGFloat, inside: Bool) -> [Corner] {
                guard abs(edge - drawerEdge) >= 0.5 else { return [] }
                return [Corner(left, edge, inside ? corner : Theme.drawerFillet),
                        Corner(left, drawerEdge, inside ? Theme.drawerFillet : Theme.drawerCorner)]
            }
            corners += junction(top, drawerTop, inside: drawerTop > top)
            corners += [Corner(drawerLeft, drawerTop, Theme.drawerCorner), Corner(drawerLeft, drawerBottom, Theme.drawerCorner)]
            corners += junction(bottom, drawerBottom, inside: drawerBottom < bottom).reversed()
        } else {
            corners += [Corner(left, top, corner), Corner(left, bottom, corner)]
        }
        corners += [Corner(right, bottom, flare), Corner(right, bottom + flare, 0),
                    Corner(right + Theme.edgeBleed, bottom + flare, 0)]
        return Self.rounded(corners)
    }

    private struct Corner {
        var point: CGPoint
        var radius: CGFloat
        init(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            point = CGPoint(x: x, y: y)
            self.radius = radius
        }
    }

    /// Arrondit chaque sommet, saillant ou rentrant, en réduisant les rayons qui ne tiennent pas sur une arête.
    private static func rounded(_ corners: [Corner]) -> Path {
        var radii = corners.map(\.radius)
        for index in corners.indices.dropLast() {
            let a = corners[index], b = corners[index + 1]
            let length = abs(a.point.x - b.point.x) + abs(a.point.y - b.point.y)
            let wanted = a.radius + b.radius
            guard wanted > length else { continue }
            radii[index] = min(radii[index], a.radius * length / wanted)
            radii[index + 1] = min(radii[index + 1], b.radius * length / wanted)
        }
        var path = Path()
        path.move(to: corners[0].point)
        for index in corners.indices.dropFirst() {
            if index < corners.count - 1, radii[index] > 0.01 {
                path.addArc(tangent1End: corners[index].point, tangent2End: corners[index + 1].point,
                            radius: radii[index])
            } else {
                path.addLine(to: corners[index].point)
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Position des éléments de la pile, dans un repère dont l'origine est en haut à gauche.
struct TabLayout: Equatable {
    var itemCount: Int
    /// Indices des éléments suivis d'un séparateur.
    var separators: [Int] = []

    var height: CGFloat {
        Theme.tabPadding * 2 + CGFloat(itemCount) * Theme.cellHeight
            + CGFloat(separators.count) * Theme.separatorHeight + Theme.gearHeight
    }

    private func cellTop(_ index: Int) -> CGFloat {
        Theme.tabPadding + CGFloat(index) * Theme.cellHeight
            + CGFloat(separators.count { $0 < index }) * Theme.separatorHeight
    }

    func cellFrame(_ index: Int, in size: CGSize) -> CGRect {
        CGRect(x: size.width - Theme.tabWidth,
               y: (size.height - height) / 2 + cellTop(index),
               width: Theme.tabWidth, height: Theme.cellHeight)
    }

    func index(at point: CGPoint, in size: CGSize) -> Int? {
        (0..<itemCount).first { cellFrame($0, in: size).contains(point) }
    }

    /// Le volet est centré sur son élément. Plus court que la languette, il reste dedans ; plus haut, il la couvre
    /// entièrement. Fermé, il garde une largeur nulle en face de `anchorIndex`, d'où il sortira.
    func outline(openIndex: Int?, anchorIndex: Int? = nil, drawerHeight: CGFloat,
                 availableHeight: CGFloat = .infinity) -> TabOutline {
        var outline = TabOutline(width: Theme.tabWidth, height: height)
        guard let index = openIndex ?? anchorIndex else { return outline }
        outline.drawerWidth = openIndex == nil ? 0 : Theme.drawerWidth
        outline.drawerHeight = drawerHeight
        let center = cellTop(index) + Theme.cellHeight / 2 - height / 2
        let limit = abs(height - drawerHeight) / 2
        // Trop près d'une extrémité pour deux arrondis : on s'aligne dessus.
        let snap = limit - Theme.cornerRadius - Theme.drawerFillet
        let offset = abs(center) > snap ? (center < 0 ? -limit : limit) : center
        let room = max((availableHeight - drawerHeight) / 2 - Theme.screenMargin, 0)
        // Un volet plus haut s'aligne du côté de son élément : son excédent part vers l'autre extrémité.
        outline.drawerOffset = min(max(drawerHeight > height ? -offset : offset, -room), room)
        return outline
    }
}
