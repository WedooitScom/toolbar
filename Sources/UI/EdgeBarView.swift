import SwiftUI

/// Contenu de la languette repliée : ligne lumineuse, disque de la musique, alerte en cours.
/// VoiceOver lit l'état sur la fenêtre de survol, qui reçoit le pointeur.
struct EdgeBarView: View {
    let bar: EdgeBarModel
    let music: MusicModel
    let isExpanded: Bool
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color? {
        switch bar.state.alert {
        case .meeting: Theme.barMeeting
        case .limit: Theme.barLimit
        case nil: nil
        }
    }

    var body: some View {
        let layout = bar.layout
        ZStack {
            light(layout.light)
            if layout.hasDisc {
                SpinningDisc(cover: music.active?.cover, isSpinning: bar.isOnScreen && !isExpanded && !reduceMotion)
                    .frame(width: BarLayout.discDiameter, height: BarLayout.discDiameter)
                    .position(layout.discCenter(in: size))
                    .transition(.opacity)
            }
            if layout.showsText, let alert = bar.state.alert {
                text(alert)
                    .frame(width: layout.textWidth)
                    .legibleOnGlass()
                    .position(layout.textCenter(in: size))
                    .transition(.opacity)
            }
        }
        .opacity(isExpanded ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func light(_ line: BarLight) -> some View {
        func stroke(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        return ZStack {
            // Halo de la couleur de l'alerte, puis filet sombre : la ligne reste visible sur un fond blanc.
            if let tint {
                line.stroke(tint, style: stroke(BarLayout.lightWidth))
                    .shadow(color: tint.opacity(0.9), radius: 3)
                    .shadow(color: tint.opacity(0.6), radius: 7)
                    .transition(.opacity)
            }
            line.stroke(.black.opacity(0.38), style: stroke(BarLayout.lightWidth + 1.2))
            line.stroke(tint ?? Theme.barLight, style: stroke(BarLayout.lightWidth))
        }
    }

    private func text(_ alert: BarAlert) -> some View {
        let (symbol, value, unit): (String, Int, String) = switch alert {
        case .limit(let used): ("asterisk", used, "%")
        case .meeting(let minutes): ("calendar", minutes, "min")
        }
        return VStack(spacing: 0) {
            Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(tint ?? .white).frame(height: 15)
            Text(verbatim: "\(value)").font(.system(size: 12, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(verbatim: unit).font(.system(size: 9, weight: .bold)).lineLimit(1)
        }
    }
}
