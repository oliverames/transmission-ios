import SwiftUI

struct AboutSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        Form {
            LabeledContent("Version", value: appVersion)
            LabeledContent("Engine", value: "libtransmission \(store.transmissionLongVersion)")
            if let server = store.server, !store.serverVersion.isEmpty {
                LabeledContent(server.name, value: "Transmission \(store.serverVersion)")
            }
            LabeledContent("License", value: "GPLv2 / GPLv3 / MIT")
        }
        .settingsPageTitle(.about)
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? store.transmissionVersion
        guard let build = info?["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }
}
