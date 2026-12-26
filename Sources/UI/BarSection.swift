import SwiftUI

/// Barre lumineuse du bord de l'écran. La languette lit les mêmes réglages : l'effet est immédiat.
struct BarSection: View {
    @AppStorage(BarSettings.shapeKey) private var shape = BarShape.wave
    @AppStorage(BarSettings.sizeKey) private var size = BarSize.medium
    @AppStorage(BarSettings.glowKey) private var glow = BarGlow.normal
    @AppStorage(BarSettings.discKey) private var showsDisc = true
    @AppStorage(BarSettings.limitKey) private var showsLimit = true
    @AppStorage(BarSettings.meetingKey) private var showsMeeting = true
    @AppStorage(BarSettings.leadKey) private var lead = BarSettings.defaultLead
    @AppStorage(LimitAlerts.thresholdKey) private var threshold = LimitAlerts.defaultThreshold

    var body: some View {
        Section {
            Picker("Forme", selection: $shape) {
                Text("Vague").tag(BarShape.wave)
                Text("Languette").tag(BarShape.tab)
                Text("Trait seul").tag(BarShape.line)
            }
            Picker("Taille", selection: $size) {
                Text("Petite").tag(BarSize.small)
                Text("Moyenne").tag(BarSize.medium)
                Text("Grande").tag(BarSize.large)
            }
            Picker("Éclat au repos", selection: $glow) {
                Text("Discret").tag(BarGlow.discreet)
                Text("Normal").tag(BarGlow.normal)
                Text("Vif").tag(BarGlow.vivid)
            }
            Toggle("Disque quand la musique joue", isOn: $showsDisc)
            Toggle(isOn: $showsLimit) {
                Text("Orange quand la limite Claude approche")
                Text("Même seuil que les alertes de limite : \(threshold) %")
            }
            Toggle("Bleu avant une réunion", isOn: $showsMeeting)
            Picker("Passer au bleu", selection: $lead) {
                ForEach(BarSettings.leads, id: \.self) { Text("\($0) min avant").tag($0) }
            }
            .disabled(!showsMeeting)
        } header: {
            Text("Barre")
        } footer: {
            Text("Au bord droit de l’écran quand la languette est repliée. Un survol ou un clic la déploie, sur Musique si le pointeur est sur le disque, sinon sur le volet de l’alerte en cours.")
        }
    }
}
