import SwiftUI
import FanCtlUILib

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            generalSection
            daemonSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 300)
        .padding()
    }

    // MARK: - General

    private var generalSection: some View {
        Section("General") {
            Picker("Menu bar display", selection: displayBinding) {
                ForEach(MenuBarDisplayMode.allCases, id: \.rawValue) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Picker("Refresh interval", selection: intervalBinding) {
                Text("2 seconds").tag(2.0)
                Text("5 seconds").tag(5.0)
                Text("10 seconds").tag(10.0)
            }

            Picker("Temperature unit", selection: unitBinding) {
                ForEach(TemperatureUnit.allCases, id: \.rawValue) { unit in
                    Text(unit.label).tag(unit)
                }
            }
            .pickerStyle(.radioGroup)

            Picker("Appearance", selection: Binding(
                get: { settings.appearanceScheme },
                set: { settings.appearanceScheme = $0 }
            )) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }

            Toggle(isOn: Binding(
                get: { settings.showDashboardAtLaunch },
                set: { settings.showDashboardAtLaunch = $0 }
            )) {
                Text("Show Dashboard at launch")
            }
        }
    }

    // MARK: - Daemon

    private var daemonSection: some View {
        Section("Daemon") {
            LabeledContent("Socket") {
                Text(model.socketPath)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Copy Install Command") {
                    let cmd = "curl -fsSL https://raw.githubusercontent.com/egolge/fanctl/main/install_fanctld.sh | sudo bash"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(cmd, forType: .string)
                }
                .buttonStyle(.bordered)

                Button("Open Installation Instructions") {
                    openInstallInstructions()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Bindings

    private var displayBinding: Binding<MenuBarDisplayMode> {
        Binding(
            get: { settings.menuBarDisplay },
            set: { settings.menuBarDisplay = $0 }
        )
    }

    private var intervalBinding: Binding<Double> {
        Binding(
            get: { settings.refreshInterval },
            set: { settings.refreshInterval = $0 }
        )
    }

    private var unitBinding: Binding<TemperatureUnit> {
        Binding(
            get: { settings.temperatureUnit },
            set: { settings.temperatureUnit = $0 }
        )
    }

    // MARK: - Helpers

    private func openInstallInstructions() {
        if let url = URL(string: "https://github.com/egolge/fanctl#installation") {
            NSWorkspace.shared.open(url)
        }
    }
}
