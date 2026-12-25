import SwiftUI

/// Commandes propres à l'enceinte.
struct SpeakerControls: View {
    let music: MusicModel
    private var speaker: SpeakerModel { music.speaker }

    var body: some View {
        if let status = speaker.status {
            if status.isStandby {
                HStack {
                    Text("En veille")
                    Spacer()
                    DrawerButton(title: "Allumer") { speaker.setPower(true) }
                }
            } else {
                transport(status)
                VolumeBar(volume: speaker.volume ?? status.volume, limit: KefClient.maximumVolume) { speaker.setVolume($0) }
                sources(status)
            }
            if let notice = speaker.notice { DrawerNote(notice).font(Theme.drawerDetail) }
        } else if let problem = speaker.problem {
            DrawerNote(problem.message)
            DrawerButton(title: "Réessayer") { Task { await speaker.refresh() } }
        } else {
            DrawerNote("Connexion à l’enceinte…")
        }
    }

    private func transport(_ status: KefStatus) -> some View {
        let isPlaying = status.nowPlaying.playback == .playing
        let isLive = status.nowPlaying.isLive
        return HStack(spacing: 8) {
            IconButton(symbol: "backward.fill", label: "Précédent") { speaker.previous() }.disabled(isLive)
            IconButton(symbol: !isPlaying ? "play.fill" : status.canPause ? "pause.fill" : "stop.fill",
                       label: !isPlaying ? "Lecture" : status.canPause ? "Pause" : "Arrêter",
                       isSelected: isPlaying) { music.toggleSpeaker() }
            IconButton(symbol: "forward.fill", label: "Suivant") { speaker.next() }.disabled(isLive)
            Spacer()
            IconButton(symbol: status.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       label: status.isMuted ? "Rétablir le son" : "Couper le son",
                       isSelected: status.isMuted) { speaker.toggleMute() }
            IconButton(symbol: "power", label: "Mettre en veille") { speaker.setPower(false) }
        }
    }

    private func sources(_ status: KefStatus) -> some View {
        SegmentedChips(items: KefSource.allCases, selection: KefSource(rawValue: status.source), title: \.title) { speaker.select($0) }
    }
}

struct SegmentedChips<Item: Hashable>: View {
    let items: [Item]
    let selection: Item?
    let title: (Item) -> String
    let select: (Item) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                let isSelected = item == selection
                Button { select(item) } label: {
                    Text(title(item))
                        .font(Theme.drawerDetail)
                        .foregroundStyle(isSelected ? Theme.onSelection : Theme.primary)
                        .padding(.vertical, 3)
                        .frame(maxWidth: .infinity)
                        .background { if isSelected { GlassChip(shape: .capsule, isSelected: true) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background { GlassChip(shape: .capsule) }
    }
}

struct IconButton: View {
    let symbol: String
    let label: LocalizedStringKey
    var isSelected = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.drawerBody)
                .foregroundStyle(isSelected ? Theme.onSelection : Theme.primary)
                .frame(width: 28, height: 28)
                .background { GlassChip(shape: .circle, isSelected: isSelected) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

/// Curseur propre à la languette : celui du système paraît inactif dans un panneau qui n'a jamais le focus.
struct VolumeBar: View {
    let volume: Int
    let limit: Int
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track).frame(height: 5)
                    Capsule().fill(Theme.primary)
                        .frame(width: width * CGFloat(min(volume, limit)) / CGFloat(limit), height: 5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let position = min(max(value.location.x / width, 0), 1)
                    onChange(Int((position * CGFloat(limit)).rounded()))
                })
            }
            .frame(height: 20)
            Text(String(volume)).font(Theme.drawerDetail).frame(width: 24, alignment: .trailing)
        }
        .accessibilityElement()
        .accessibilityLabel("Volume")
        .accessibilityValue("\(volume), maximum \(limit)")
        .accessibilityAdjustableAction { onChange(volume + ($0 == .increment ? 5 : -5)) }
    }
}
