import SwiftUI

struct BandwidthSettingsView: View {
    @Environment(TransmissionStore.self) private var store

    var body: some View {
        @Bindable var store = store

        Form {
            Section("Global Limits") {
                Toggle("Limit Download Speed", isOn: $store.editableSettings.downloadSpeedLimited)
                if store.settings.downloadSpeedLimited {
                    Stepper("Download: \(store.settings.downloadSpeedLimitKBps) KB/s", value: $store.editableSettings.downloadSpeedLimitKBps, in: 10...500_000, step: 100)
                }
                Toggle("Limit Upload Speed", isOn: $store.editableSettings.uploadSpeedLimited)
                if store.settings.uploadSpeedLimited {
                    Stepper("Upload: \(store.settings.uploadSpeedLimitKBps) KB/s", value: $store.editableSettings.uploadSpeedLimitKBps, in: 10...500_000, step: 50)
                }
            }

            Section {
                Toggle("Speed Limit Mode", isOn: $store.editableSettings.altSpeedEnabled)
                Stepper("Download: \(store.settings.altSpeedDownKBps) KB/s", value: $store.editableSettings.altSpeedDownKBps, in: 5...100_000, step: 25)
                Stepper("Upload: \(store.settings.altSpeedUpKBps) KB/s", value: $store.editableSettings.altSpeedUpKBps, in: 5...100_000, step: 25)
            } header: {
                Text("Speed Limit Mode")
            } footer: {
                Text("While it's on, these limits replace the global ones. The bar below your transfers shows when it is on, and tapping that bar has the same switch.")
            }

            Section {
                Toggle("Turn On by Schedule", isOn: $store.editableSettings.altSpeedTimeEnabled)
                if store.settings.altSpeedTimeEnabled {
                    NavigationLink {
                        AltSpeedScheduleView(draft: $store.editableSettings)
                    } label: {
                        LabeledContent("Schedule", value: "\(TRFormat.minutesOfDay(store.settings.altSpeedTimeBeginMinutes)) – \(TRFormat.minutesOfDay(store.settings.altSpeedTimeEndMinutes))")
                    }
                }
            } footer: {
                Text("Turns Speed Limit Mode on and off at the times and on the days you choose.")
            }
        }
        .settingsPageTitle(.bandwidth)
    }
}

// MARK: - Alt-Speed Schedule Editor

private struct AltSpeedScheduleView: View {
    @Binding var draft: SessionSettingsModel

    private let days: [(String, Int)] = [
        ("Sunday", 1 << 0),
        ("Monday", 1 << 1),
        ("Tuesday", 1 << 2),
        ("Wednesday", 1 << 3),
        ("Thursday", 1 << 4),
        ("Friday", 1 << 5),
        ("Saturday", 1 << 6)
    ]

    var body: some View {
        Form {
            Section("Time Window") {
                DatePicker("From", selection: minutesBinding(for: \.altSpeedTimeBeginMinutes), displayedComponents: .hourAndMinute)
                DatePicker("To", selection: minutesBinding(for: \.altSpeedTimeEndMinutes), displayedComponents: .hourAndMinute)
            }

            Section("Active Days") {
                ForEach(days, id: \.1) { day in
                    let isOn = (draft.altSpeedTimeDayMask & day.1) != 0
                    Toggle(day.0, isOn: Binding(
                        get: { isOn },
                        set: { enabled in
                            if enabled {
                                draft.altSpeedTimeDayMask |= day.1
                            } else {
                                draft.altSpeedTimeDayMask &= ~day.1
                            }
                        }
                    ))
                }
            }
        }
        .navigationTitle("Speed Limit Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func minutesBinding(for keyPath: WritableKeyPath<SessionSettingsModel, Int>) -> Binding<Date> {
        Binding(
            get: {
                let mins = draft[keyPath: keyPath]
                var comps = DateComponents()
                comps.hour = mins / 60
                comps.minute = mins % 60
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft[keyPath: keyPath] = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            }
        )
    }
}
