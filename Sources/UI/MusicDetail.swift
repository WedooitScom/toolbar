import SwiftUI

struct MusicDetail: View {
    let music: MusicModel

    var body: some View {
        NowPlayingRow(listening: music.shown, fallback: fallback)
        SegmentedChips(items: MusicOutput.allCases, selection: music.output, title: \.title) { music.output = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sortie audio")
        switch music.output {
        case .mac: macControls
        case .kef: SpeakerControls(music: music)
        }
        radios
        if music.lastfm.needsReconnection { DrawerNote("Last.fm : reconnexion nécessaire dans les réglages.").font(Theme.drawerDetail) }
    }

    /// Texte quand aucun morceau n'est identifié.
    private var fallback: (title: String, detail: String?) {
        if music.output == .mac {
            return switch music.player.state {
            case .playing: (music.macStation?.title ?? String(localized: "Radio"), String(localized: "Titre non communiqué"))
            case .connecting: (music.macStation?.title ?? String(localized: "Radio"), String(localized: "Connexion…"))
            case .stopped, .failed: (music.macStation?.title ?? String(localized: "Rien en lecture"),
                                     music.macStation == nil ? nil : String(localized: "À l’arrêt"))
            }
        }
        guard let status = music.speaker.status, !status.isStandby else { return (String(localized: "Rien en lecture"), nil) }
        if status.nowPlaying.playback != .stopped, let title = status.nowPlaying.title, !title.isEmpty {
            let isPaused = status.nowPlaying.playback == .paused
            return (title, status.nowPlaying.artist
                    ?? (isPaused ? String(localized: "En pause") : status.nowPlaying.isLive ? String(localized: "Titre non communiqué") : nil))
        }
        // Les autres entrées ne disent pas ce qu'elles jouent.
        if let source = KefSource(rawValue: status.source), source != .wifi { return (String(localized: "Entrée \(source.title)"), nil) }
        return (String(localized: "Rien en lecture"), nil)
    }

    @ViewBuilder
    private var macControls: some View {
        let isActive = music.player.state.isActive
        HStack(spacing: 8) {
            IconButton(symbol: isActive ? "stop.fill" : "play.fill", label: isActive ? "Arrêter" : "Lecture", isSelected: isActive) {
                music.toggleMac()
            }
            VolumeBar(volume: music.player.volume, limit: 100) { music.player.volume = min(max($0, 0), 100) }
        }
        if case .failed(let message) = music.player.state { DrawerNote(message).font(Theme.drawerDetail) }
    }

    @ViewBuilder
    private var radios: some View {
        let own = music.favorites.stations
        let isSpeaker = music.output == .kef
        let onSpeaker = isSpeaker ? music.speaker.radios.favorites.filter { !music.favorites.contains($0) } : []
        let recents = isSpeaker ? music.speaker.radios.recents.filter { station in
            !music.favorites.contains(station) && !onSpeaker.contains { $0.isSame(as: station) }
        } : []
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                group("Radios favorites", own)
                group("Favoris de l’enceinte", onSpeaker)
                group("Écoutées récemment", recents)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
        .frame(maxHeight: 180)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func group(_ title: LocalizedStringKey, _ stations: [RadioStation]) -> some View {
        if !stations.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.drawerDetail.weight(.semibold)).foregroundStyle(Theme.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(stations) { row($0) }
            }
        }
    }

    private func row(_ station: RadioStation) -> some View {
        let isFavorite = music.favorites.contains(station)
        let canPlay = music.canPlay(station)
        return HStack(spacing: 6) {
            Button { music.play(station) } label: {
                HStack(spacing: 6) {
                    Image(systemName: symbol(station))
                    Text(station.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if !canPlay { Text(music.output == .mac ? "KEF seule" : "Mac seul").font(Theme.drawerDetail) }
                }
                .frame(height: 20)
                .contentShape(.rect)
            }
            .disabled(!canPlay)
            .opacity(canPlay ? 1 : 0.6)
            .accessibilityLabel("Écouter \(station.title)")
            Button { music.favorites.toggle(station) } label: {
                Image(systemName: isFavorite ? "star.fill" : "star").font(.system(size: 11))
                    .frame(width: 22, height: 20).contentShape(.rect)
            }
            .accessibilityLabel(isFavorite ? "Retirer \(station.title) des favoris" : "Ajouter \(station.title) aux favoris")
        }
        .buttonStyle(.plain)
    }

    private func symbol(_ station: RadioStation) -> String {
        if music.output == .kef { return music.speaker.startingStation == station ? "hourglass" : "play.circle" }
        guard music.macStation == station else { return "play.circle" }
        return switch music.player.state {
        case .connecting: "hourglass"
        case .playing: "speaker.wave.2.circle.fill"
        default: "play.circle"
        }
    }
}

private struct NowPlayingRow: View {
    let listening: Listening
    let fallback: (title: String, detail: String?)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ArtistPhoto(listening: listening, diameter: 52)
            VStack(alignment: .leading, spacing: 1) {
                Text(listening.title ?? fallback.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                if let artist = listening.artist ?? fallback.detail { Text(artist).lineLimit(1) }
                ForEach(details, id: \.self) { Text($0).font(Theme.drawerDetail).foregroundStyle(Theme.secondary).lineLimit(1) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var details: [String] {
        guard let track = listening.track else { return [] }
        let duration = (track.duration ?? listening.details?.duration).map {
            Duration.seconds($0).formatted(.time(pattern: .minuteSecond))
        }
        return [[track.album ?? listening.details?.album, listening.details?.year.map(String.init)], [listening.station, duration]]
            .map { $0.compactMap(\.self).joined(separator: " · ") }.filter { !$0.isEmpty }
    }
}

/// Photo ronde de l'artiste, ses initiales si elle n'est pas sûre, une note sans morceau.
struct ArtistPhoto: View {
    let listening: Listening
    let diameter: CGFloat

    var body: some View {
        ZStack {
            if let image = listening.image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                GlassChip(shape: .circle)
                if let artist = listening.artist {
                    Text(Format.initials(artist)).font(.system(size: diameter * 0.34, weight: .semibold))
                } else {
                    Image(systemName: "music.note").font(.system(size: diameter * 0.4))
                }
            }
        }
        .frame(width: diameter, height: diameter)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }
}
