import SwiftUI

/// Volet Claude : limites d'abonnement, puis part des tokens par modèle sur la période choisie.
struct ClaudeDetail: View {
    @Bindable var model: TabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                heading("Limites de l’abonnement")
                // Les délais avancent chaque minute, seulement quand le volet est ouvert.
                TimelineView(.everyMinute) { context in LimitsDetail(state: model.panel.limits, now: context.date) }
            }
            VStack(alignment: .leading, spacing: 7) {
                heading("Part des tokens par modèle")
                usage
            }
        }
    }

    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text).font(Theme.drawerDetail.weight(.semibold)).foregroundStyle(Theme.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var usage: some View {
        if let usage = model.panel.usage {
            if usage.fileCount == 0 {
                DrawerNote("Aucun log Claude Code trouvé sur ce Mac.")
            } else {
                let report = usage[model.period]
                if report.models.isEmpty {
                    DrawerNote("Aucune utilisation sur cette période.")
                } else {
                    ForEach(ModelShare.list(report)) { ModelRow(share: $0) }
                    Text("Cache : \(Format.compact(report.total.cacheCreation)) écrit · \(Format.compact(report.total.cacheRead)) lu")
                        .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
                }
                if model.period == .all {
                    DrawerNote("Claude Code supprime les anciens logs.").font(Theme.drawerDetail)
                }
                PeriodPicker(period: $model.period)
            }
        } else {
            DrawerNote("Lecture des logs…")
        }
    }
}

private struct LimitsDetail: View {
    let state: LimitsState
    let now: Date

    var body: some View {
        let limits = state.limits?.current(at: now)
        VStack(alignment: .leading, spacing: 7) {
            if let limits, !limits.isEmpty {
                LimitRow(title: "5 heures", window: limits.session, now: now)
                LimitRow(title: "7 jours", window: limits.week, now: now)
                ForEach(limits.models, id: \.name) { LimitRow(title: "7 jours, \($0.name)", window: $0.window, now: now) }
                if limits.isStale(at: now) {
                    DrawerNote("Relevé à \(Format.time(limits.readAt))").font(Theme.drawerDetail)
                }
            } else if state.isLoading {
                DrawerNote("Lecture des limites…")
            } else {
                Text("Donnée non disponible")
            }
            if let failure = state.failure { DrawerNote(failure).font(Theme.drawerDetail) }
        }
    }
}

private struct LimitRow: View {
    let title: LocalizedStringKey
    let window: SubscriptionLimits.Window?
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer()
                Text(window.map { "\(Format.percent($0.used / 100)) utilisés" } ?? "Non disponible").monospacedDigit()
            }
            if let window {
                Capsule().fill(Theme.track)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(Theme.limit(window.used))
                                .frame(width: window.used == 0 ? 0 : max(5, proxy.size.width * window.used / 100))
                        }
                    }
                    .frame(height: 5)
                Text(window.resetsAt.map { "Réinitialisation \(Format.delay(until: $0, from: now))" }
                     ?? "Heure de réinitialisation inconnue")
                    .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ModelRow: View {
    let share: ModelShare

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(share.tint.color).frame(width: 7, height: 7)
                Text(share.name).lineLimit(1)
                Spacer()
                Text(Format.percent(share.share)).monospacedDigit()
            }
            Text("\(Format.compact(share.counts.input)) entrée · \(Format.compact(share.counts.output)) sortie")
                .font(Theme.drawerDetail).foregroundStyle(Theme.secondary).lineLimit(1)
                .padding(.leading, 13)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PeriodPicker: View {
    @Binding var period: UsagePeriod

    var body: some View {
        HStack(spacing: 2) {
            ForEach(UsagePeriod.allCases) { option in
                Button { period = option } label: {
                    Text(option.shortTitle)
                        .font(Theme.drawerDetail)
                        .foregroundStyle(option == period ? Theme.onSelection : Theme.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background { if option == period { GlassChip(shape: .capsule, isSelected: true) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(option == period ? .isSelected : [])
            }
        }
        .padding(2)
        .background { GlassChip(shape: .capsule) }
        .padding(.leading, -4)
    }
}
