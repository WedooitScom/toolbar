import SwiftUI

/// Volet ChatGPT : limites et tokens de Codex CLI, lus dans ses journaux. Ils datent du dernier usage de Codex.
struct CodexDetail: View {
    @Bindable var model: TabModel

    var body: some View {
        // Les délais avancent chaque minute, seulement quand le volet est ouvert.
        TimelineView(.everyMinute) { context in
            if let codex = model.panel.codex {
                if !codex.hasFolder, codex.usage.fileCount == 0 {
                    DrawerNote("Aucun journal de Codex CLI sur ce Mac. Ces chiffres viennent de Codex, utilisé avec votre compte ChatGPT : ils apparaîtront après son premier usage.")
                } else {
                    content(codex, now: context.date)
                }
            } else {
                DrawerNote("Lecture des journaux de Codex…")
            }
        }
    }

    private func content(_ codex: CodexSnapshot, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if let date = codex.lastActivity {
                    Text("Via Codex CLI, mis à jour \(Format.ago(date, from: now))")
                } else {
                    Text("Via Codex CLI")
                }
            }
            .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            VStack(alignment: .leading, spacing: 7) {
                heading("Limites de Codex")
                if let limits = codex.limits {
                    ForEach(Array(limits.windows.enumerated()), id: \.offset) { CodexLimitRow(window: $1, readAt: limits.readAt, now: now) }
                    if let plan = limits.planName {
                        Text("Forfait ChatGPT \(plan)").font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
                    }
                } else {
                    DrawerNote("Aucune limite relevée par Codex.")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                heading("Part des tokens par modèle")
                usage(codex.usage)
            }
        }
    }

    private func heading(_ text: LocalizedStringKey) -> some View {
        Text(text).font(Theme.drawerDetail.weight(.semibold)).foregroundStyle(Theme.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func usage(_ usage: UsageSnapshot) -> some View {
        if usage.fileCount == 0 {
            DrawerNote("Aucun journal de Codex CLI sur ce Mac.")
        } else {
            let report = usage[model.period]
            if report.models.isEmpty {
                DrawerNote("Aucune utilisation sur cette période.")
            } else {
                ForEach(ModelShare.list(report)) { ModelRow(share: $0) }
                Text("Cache : \(Format.compact(report.total.cacheRead)) lu")
                    .font(Theme.drawerDetail).foregroundStyle(Theme.secondary)
            }
            PeriodPicker(period: $model.period)
        }
    }
}

private struct CodexLimitRow: View {
    let window: CodexLimits.Window
    let readAt: Date
    let now: Date

    var body: some View {
        let isCurrent = window.isCurrent(at: now, readAt: readAt)
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(window.name)
                Spacer()
                Text(isCurrent ? "\(Format.percent(window.used / 100)) utilisés" : "Réinitialisée").monospacedDigit()
            }
            if isCurrent {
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
            } else {
                Text("Pourcentage inconnu jusqu’au prochain usage de Codex")
                    .font(Theme.drawerDetail).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
