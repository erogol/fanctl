import SwiftUI
import FanCtlUILib
import FanCtlCore

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings

    @State private var showManualControls = false
    @State private var didPresentFixtureManualControls = false
    @State private var didScrollFixtureToBottom = false
    @State private var searchText = ""
    @State private var sensorSortByTemp = true

    var body: some View {
        ScrollViewReader { proxy in
            dashboardScroll
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("--fixture-scroll-bottom"),
                          !didScrollFixtureToBottom else { return }
                    didScrollFixtureToBottom = true
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                }
        }
    }

    static let bottomAnchorID = "fanctl.dashboard.bottom"

    private var dashboardScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                overviewSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                fansSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                controlSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                sensorsSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                diagnosticsSection
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(Self.bottomAnchorID)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .padding(.bottom, 24)
        }
        .scrollIndicators(.visible)
        .frame(minWidth: 540, minHeight: 480)
        .navigationTitle("fanctl")
        .toolbar { toolbarContent }
        .sheet(isPresented: $showManualControls) {
            ManualControlsSheet()
                .environmentObject(model)
                .environmentObject(settings)
        }
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains("--fixture-dashboard"),
                  arguments.contains("--fixture-manual-controls"),
                  !didPresentFixtureManualControls else { return }
            didPresentFixtureManualControls = true
            await model.fetchAll()
            showManualControls = true
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 6) {
                Text("fanctl").font(.headline)
                connectionBadge
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button {
                Task { await model.fetchAll() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Refresh fan and sensor data")
        }
    }

    private var connectionBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(badgeColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(connectionLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Connection: \(connectionLabel)")
    }

    private var connectionLabel: String {
        switch model.connectionState {
        case .connecting: return "Connecting…"
        case .connected:
            if let age = model.statusAge {
                return age < 2 ? "Connected · now" : "Connected · \(Int(age))s ago"
            }
            return "Connected"
        case .stale:
            if let age = model.statusAge { return "Stale · \(Int(age))s ago" }
            return "Stale"
        case .disconnected: return "Disconnected"
        }
    }

    private var badgeColor: Color {
        switch model.connectionState {
        case .connecting: return .yellow
        case .connected: return .green
        case .stale: return .orange
        case .disconnected: return .red
        }
    }

    // MARK: - Overview

    private var overviewSection: some View {
        GroupBox("Overview") {
            if case .connecting = model.connectionState {
                ProgressView("Connecting…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let hottest = model.sensorStatus?.hottest {
                            let descriptor = ThermalDescriptor.from(celsius: hottest.celsius)
                            HStack(spacing: 8) {
                                Text(settings.temperatureUnit.display(hottest.celsius))
                                    .font(.system(.title, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(descriptor == .critical ? Color.red : .primary)
                                Text(descriptor.rawValue)
                                    .font(.subheadline)
                                    .foregroundStyle(thermalColor(descriptor))
                            }
                            Text("\(hottest.key) · \(ageLabel(model.sensorStatus.map { model.now.timeIntervalSince($0.timestamp) }))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("–")
                                .font(.title)
                                .foregroundStyle(.secondary)
                            if model.sensorParseError != nil {
                                Label("Sensor data unavailable", systemImage: "exclamationmark.triangle")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 4) {
                        if let mode = model.fanStatus?.controlMode {
                            Text(mode.displayName)
                                .font(.headline)
                                .foregroundStyle(mode.isAutomatic ? Color.primary : Color.orange)
                        } else {
                            Text("Unknown").font(.headline).foregroundStyle(.secondary)
                        }
                        if let age = model.statusAge {
                            Text("data \(ageLabel(age))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Fans

    @ViewBuilder
    private var fansSection: some View {
        GroupBox("Fans") {
            if let fans = model.fanStatus?.fans, !fans.isEmpty {
                VStack(spacing: 0) {
                    ForEach(fans, id: \.index) { fan in
                        DashboardFanRow(fan: fan, settings: settings)
                        if fan.index < fans.count - 1 {
                            Divider()
                        }
                    }
                }
            } else if case .connecting = model.connectionState {
                ProgressView("Loading fans…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else if model.fanStatus != nil {
                Text("No fans detected on this Mac")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding()
            } else if let err = model.connectionError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ProgressView().padding()
            }
        }
    }

    // MARK: - Control

    @ViewBuilder
    private var controlSection: some View {
        GroupBox("Control") {
            if case .connecting = model.connectionState {
                ProgressView("Connecting…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    // Return to Auto (shown when non-automatic)
                    if let mode = model.fanStatus?.controlMode, mode.isNonAutomatic {
                        Button {
                            Task { await model.sendCommand(.auto) }
                        } label: {
                            HStack {
                                if model.pendingCommand == .auto {
                                    ProgressView().scaleEffect(0.8)
                                }
                                Text("Return to Automatic Control")
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.isWritable)
                        .accessibilityHint("Returns all fans to macOS automatic control mode")
                    }

                    // Profiles
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Profiles:")
                            .font(.subheadline.weight(.medium))
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                profileButtons
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            VStack(alignment: .leading, spacing: 8) {
                                profileButtons
                            }
                        }
                        Text("Temperature-driven daemon curves. Use 'Return to Automatic Control' to stop any profile.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if model.sensorsUnavailable {
                            Label("Profiles are disabled when sensor data is unavailable", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    // Command error
                    if let err = model.commandError {
                        commandErrorView(err)
                    }

                    Button("Manual Controls…") {
                        showManualControls = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.isWritable)
                }
                .padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private var profileButtons: some View {
        ForEach(FanProfile.allCases, id: \.rawValue) { profile in
            DashboardProfileButton(
                profile: profile,
                isActive: model.fanStatus?.activeProfile == profile,
                isEnabled: model.isWritable && !model.sensorsUnavailable,
                isPending: model.pendingCommand == .profile(profile)
            ) {
                Task { await model.sendCommand(.profile(profile)) }
            }
        }
    }

    private func commandErrorView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(.red)
            if model.isWritable {
                Button("Retry Auto") {
                    Task { await model.sendCommand(.auto) }
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }
        }
        .padding(8)
        .background(Color.red.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    // MARK: - Sensors

    private var sensorsSection: some View {
        DisclosureGroup {
            if let status = model.sensorStatus {
                VStack(spacing: 0) {
                    HStack {
                        TextField("Search sensors", text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                        Spacer()
                        Button {
                            sensorSortByTemp.toggle()
                        } label: {
                            Label(sensorSortByTemp ? "Sorted by temperature" : "Sorted by key",
                                  systemImage: sensorSortByTemp ? "thermometer.medium" : "textformat")
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                    }
                    .padding(.vertical, 6)

                    ForEach(filteredSortedReadings(status.readings), id: \.key) { reading in
                        SensorRow(reading: reading, settings: settings, now: model.now)
                    }
                }
            } else if model.sensorParseError != nil {
                Label("Sensor data unavailable", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .padding(.vertical, 4)
            } else {
                ProgressView().padding()
            }
        } label: {
            HStack {
                Text("Sensors")
                    .font(.headline)
                if let count = model.sensorStatus?.readings.count {
                    Text("(\(count))")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func filteredSortedReadings(_ readings: [TemperatureReading]) -> [TemperatureReading] {
        let filtered = searchText.isEmpty ? readings : readings.filter {
            $0.key.localizedCaseInsensitiveContains(searchText)
        }
        return sensorSortByTemp
            ? filtered.sorted { $0.celsius > $1.celsius }
            : filtered.sorted { $0.key < $1.key }
    }

    // MARK: - Diagnostics

    private var diagnosticsSection: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                LabeledContent("Socket path") {
                    Text(model.socketPath)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }

                if let err = model.connectionError {
                    LabeledContent("Error") {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }

                HStack(spacing: 8) {
                    Button("Retry") { model.retry() }
                        .buttonStyle(.bordered)
                    Button("Open Installation Instructions") { openInstallInstructions() }
                        .buttonStyle(.bordered)
                }
            }
            .padding(.vertical, 6)
        } label: {
            Text("Daemon Diagnostics")
                .font(.headline)
        }
        .padding()
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Helpers

    private func thermalColor(_ d: ThermalDescriptor) -> Color {
        switch d {
        case .normal: return .secondary
        case .warm, .hot: return .orange
        case .critical: return .red
        }
    }

    private func ageLabel(_ age: TimeInterval?) -> String {
        guard let age else { return "–" }
        if age < 2 { return "now" }
        return "\(Int(age))s ago"
    }

    private func openInstallInstructions() {
        if let url = URL(string: "https://github.com/egolge/fanctl#installation") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Dashboard fan row

private struct DashboardFanRow: View {
    let fan: FanInfo
    let settings: AppSettings

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                // Name
                Text("Fan \(fan.index + 1)")
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 50, alignment: .leading)

                Spacer()

                // RPM + target
                VStack(alignment: .trailing, spacing: 2) {
                    Text(rpmString(fan.actualRPM))
                        .font(.system(.body, design: .monospaced))
                    if fan.manualMode, fan.targetRPM != fan.actualRPM {
                        Text("target \(rpmString(fan.targetRPM))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                // Range
                Text("\(rpmString(fan.minRPM))–\(rpmString(fan.maxRPM))")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                // Mode
                Text(fan.manualMode ? "Manual" : "Auto")
                    .font(.caption)
                    .foregroundStyle(fan.manualMode ? Color.orange : .secondary)
                    .frame(minWidth: 45, alignment: .trailing)
            }
            .frame(minWidth: 560)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Fan \(fan.index + 1)")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text(rpmString(fan.actualRPM))
                        .font(.system(.body, design: .monospaced))
                }

                if fan.manualMode, fan.targetRPM != fan.actualRPM {
                    Text("target \(rpmString(fan.targetRPM))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(rpmString(fan.minRPM))–\(rpmString(fan.maxRPM))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Text(fan.manualMode ? "Manual" : "Auto")
                        .font(.caption)
                        .foregroundStyle(fan.manualMode ? Color.orange : .secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Fan \(fan.index + 1): \(fan.actualRPM) RPM actual, target \(fan.targetRPM), range \(fan.minRPM) to \(fan.maxRPM), \(fan.manualMode ? "manual" : "automatic")")
    }

    private func rpmString(_ rpm: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return (f.string(from: NSNumber(value: rpm)) ?? "\(rpm)") + " RPM"
    }
}

// MARK: - Dashboard profile button

private struct DashboardProfileButton: View {
    let profile: FanProfile
    let isActive: Bool
    let isEnabled: Bool
    let isPending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isPending {
                    ProgressView().scaleEffect(0.7)
                } else if isActive {
                    Image(systemName: "checkmark").imageScale(.small)
                }
                Text(profile.rawValue.capitalized)
            }
        }
        .buttonStyle(.bordered)
        .tint(isActive ? .accentColor : nil)
        .disabled(!isEnabled || isPending)
        .accessibilityLabel("\(profile.rawValue.capitalized) profile\(isActive ? ", active" : "")")
    }
}

// MARK: - Sensor row

private struct SensorRow: View {
    let reading: TemperatureReading
    let settings: AppSettings
    let now: Date

    var body: some View {
        HStack {
            Text(reading.key)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer()
            Text(settings.temperatureUnit.display(reading.celsius))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(reading.celsius >= 95 ? Color.red : .primary)
        }
        .padding(.vertical, 3)
    }
}
