import SwiftUI
import FanCtlUILib
import FanCtlCore

// MARK: - Menu bar label (the button visible in the menu bar)

@MainActor
struct MenuBarLabel: View {
    let model: AppModel
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .imageScale(.medium)

            if let text = labelText {
                Text(text)
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var iconName: String {
        if case .disconnected = model.connectionState { return "fan.slash" }
        return "fan"
    }

    private var labelText: String? {
        guard case .connected = model.connectionState,
              let hottest = model.sensorStatus?.hottest else { return nil }

        switch settings.menuBarDisplay {
        case .iconOnly:
            return nil
        case .temperature:
            return settings.temperatureUnit.display(hottest.celsius)
        case .temperatureAndMode:
            let temp = settings.temperatureUnit.display(hottest.celsius)
            let glyph = model.fanStatus?.controlMode.compactGlyph ?? ""
            return "\(temp) \(glyph)"
        }
    }

    private var accessibilityLabel: String {
        switch model.connectionState {
        case .connecting: return "fanctl: connecting"
        case .connected:
            let mode = model.fanStatus?.controlMode.displayName ?? "unknown mode"
            if let h = model.sensorStatus?.hottest {
                return "fanctl: \(mode), \(settings.temperatureUnit.display(h.celsius))"
            }
            return "fanctl: \(mode)"
        case .stale: return "fanctl: stale data"
        case .disconnected: return "fanctl: disconnected"
        }
    }
}

// MARK: - Popover content (360pt wide)

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    @State private var showManualControls = false
    @State private var didStart = false

    var body: some View {
        VStack(spacing: 0) {
            popoverHeader
            Divider()
            popoverBody
            Divider()
            popoverFooter
        }
        .frame(width: 360)
        .fixedSize(horizontal: true, vertical: true)
        .motionSafeAnimation(value: model.fanStatus?.controlMode)
        .preferredColorScheme(colorScheme)
        .sheet(isPresented: $showManualControls) {
            ManualControlsSheet()
                .environmentObject(model)
                .environmentObject(settings)
        }
        .task {
            guard !didStart else { return }
            didStart = true
            if ProcessInfo.processInfo.arguments.contains("--fixture-manual-controls") {
                await model.fetchAll()
                showManualControls = true
                model.startPolling()
            } else {
                model.start()
            }
            if settings.showDashboardAtLaunch {
                openWindow(id: "dashboard")
            }
        }
    }

    // MARK: Header

    private var popoverHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("fanctl")
                .font(.headline)
            Spacer()
            Text(modeTitle)
                .font(.subheadline)
                .foregroundStyle(modeTitleColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var modeTitle: String {
        switch model.connectionState {
        case .connecting: return "Connecting…"
        case .stale: return "Stale"
        case .disconnected: return "Offline"
        case .connected:
            return model.fanStatus?.controlMode.displayName ?? "–"
        }
    }

    private var modeTitleColor: Color {
        switch model.connectionState {
        case .disconnected: return .red
        case .stale: return .orange
        case .connected:
            let mode = model.fanStatus?.controlMode
            if case .automatic = mode { return .secondary }
            return .orange
        default: return .secondary
        }
    }

    // MARK: Body

    @ViewBuilder
    private var popoverBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if let parseError = model.statusParseError, model.fanStatus == nil {
                    // fanctld answered, but unreadably, and there is no cached
                    // status. Surface the error instead of an endless spinner.
                    statusErrorNotice(parseError)
                } else {
                    switch model.connectionState {
                    case .connecting:
                        connectingView
                    case .disconnected(let err):
                        disconnectedView(error: err)
                    case .connected, .stale:
                        connectedBody
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .frame(maxHeight: 500)
    }

    private var connectingView: some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                ProgressView()
                Text("Connecting to fanctld…")
                    .font(.caption)
                    .adaptiveSecondary()
            }
            .padding()
            Spacer()
        }
    }

    private func disconnectedView(error: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "fan.slash")
                        .font(.largeTitle)
                        .adaptiveSecondary()
                    Text("Cannot reach fanctld")
                        .font(.headline)
                    Text(model.socketPath)
                        .font(.system(.caption2, design: .monospaced))
                        .adaptiveSecondary()
                        .textSelection(.enabled)
                    Text(error)
                        .font(.caption)
                        .adaptiveSecondary()
                        .multilineTextAlignment(.center)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Button("Retry") { model.retry() }
                    .buttonStyle(.bordered)
                Button("Installation Instructions") { openInstallInstructions() }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var connectedBody: some View {
        // Unreadable status response: writes are disabled, raw text in a disclosure.
        if let parseError = model.statusParseError {
            statusErrorNotice(parseError)
            Divider().padding(.horizontal, 16)
        }

        // Stale data: label the age and say plainly that controls are disabled.
        if case .stale = model.connectionState {
            staleNotice
            Divider().padding(.horizontal, 16)
        }

        // Last command failed or could not be verified.
        if let cmdError = model.commandError {
            commandErrorNotice(cmdError)
            Divider().padding(.horizontal, 16)
        }

        // Thermal summary
        if let hottest = model.sensorStatus?.hottest {
            thermalSummary(hottest: hottest)
            Divider().padding(.horizontal, 16)
        } else if model.sensorReadFailed || model.sensorsConfirmedAbsent {
            sensorWarning
            Divider().padding(.horizontal, 16)
        }

        // Persistence notice
        if let mode = model.fanStatus?.controlMode, mode.isNonAutomatic {
            persistenceNotice
            Divider().padding(.horizontal, 16)
        }

        // Fan rows
        if let fans = model.fanStatus?.fans, !fans.isEmpty {
            SectionHeader(title: "FANS")
            VStack(spacing: 0) {
                ForEach(fans, id: \.index) { fan in
                    CompactFanRow(fan: fan, settings: settings)
                }
            }
            Divider().padding(.horizontal, 16)
        } else if model.fanStatus != nil {
            noFansNotice
            Divider().padding(.horizontal, 16)
        }

        // Profile picker
        profileSection
    }

    private func thermalSummary(hottest: TemperatureReading) -> some View {
        let descriptor = ThermalDescriptor.from(celsius: hottest.celsius)
        let age = model.sensorStatus.map { model.now.timeIntervalSince($0.timestamp) }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(settings.temperatureUnit.display(hottest.celsius))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(descriptor == .critical ? Color.red : .primary)
                    Text(descriptor.rawValue)
                        .font(.subheadline)
                        .foregroundStyle(thermalDescriptorColor(descriptor))
                }
                Text("\(hottest.key) · \(ageLabel(age))")
                    .font(.caption)
                    .adaptiveSecondary()
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Hottest sensor: \(hottest.key) at \(settings.temperatureUnit.display(hottest.celsius)), \(descriptor.rawValue)")
    }

    private var sensorWarning: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Text("Sensor data unavailable")
                .font(.caption)
                .adaptiveSecondary()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func statusErrorNotice(_ message: String) -> some View {
        let parts = message.components(separatedBy: "\n\nRaw: ")
        return VStack(alignment: .leading, spacing: 6) {
            Label(
                "fanctld sent a response fanctl could not read. Controls are disabled.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup("Details") {
                Text(parts.count > 1 ? parts[1] : message)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.caption)

            Button("Retry") { model.retry() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Status error: fanctld sent an unreadable response. Controls are disabled.")
    }

    private var staleNotice: some View {
        Label(
            "Showing data from \(Int(model.statusAge ?? 0))s ago. Controls stay disabled until fanctld responds.",
            systemImage: "clock.badge.exclamationmark"
        )
        .font(.caption)
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private func commandErrorNotice(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "xmark.octagon.fill")
                .font(.caption)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)

            Text("The mode shown above is the last state fanctld confirmed.")
                .font(.caption2)
                .adaptiveSecondary()
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Retry") { model.retry() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button("Return to Automatic Control") {
                    Task { await model.sendCommand(.auto) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.isWritable)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Command error: \(message). Last confirmed mode is unchanged.")
    }

    private var persistenceNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("fanctld keeps this mode active after fanctl quits.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
                .labelStyle(.titleAndIcon)

            Button {
                Task { await model.sendCommand(.auto) }
            } label: {
                Text("Return to Automatic Control")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.isWritable)
            .accessibilityHint("Returns all fans to macOS automatic control")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var noFansNotice: some View {
        Text("No controllable fans detected")
            .font(.caption)
            .adaptiveSecondary()
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "PROFILE")
            HStack(spacing: 8) {
                ForEach(FanProfile.allCases, id: \.rawValue) { profile in
                    ProfileButton(
                        profile: profile,
                        isActive: model.fanStatus?.activeProfile == profile,
                        isEnabled: model.profilesEnabled,
                        isPending: model.pendingCommand == .profile(profile)
                    ) {
                        Task { await model.sendCommand(.profile(profile)) }
                    }
                }
            }
            .padding(.horizontal, 16)
            if model.sensorsConfirmedAbsent {
                Text("Profiles unavailable: fanctld reports no valid temperature sensors.")
                    .font(.caption)
                    .adaptiveSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            } else if model.sensorReadFailed {
                Text("Temperature readings unavailable. Profiles use fanctld's own sensors and remain available.")
                    .font(.caption)
                    .adaptiveSecondary()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 8)
    }

    // MARK: Footer

    private var popoverFooter: some View {
        VStack(spacing: 2) {
            FooterButton("Manual Controls…") {
                showManualControls = true
            }
            FooterButton("Open Dashboard", shortcut: KeyboardShortcut("d", modifiers: .command), glyph: "⌘D") {
                openWindow(id: "dashboard")
            }
            FooterButton("Settings…", shortcut: KeyboardShortcut(",", modifiers: .command), glyph: "⌘,") {
                openSettingsWindow()
            }

            Divider().padding(.horizontal, 16).padding(.vertical, 2)

            if let mode = model.fanStatus?.controlMode, mode.isNonAutomatic {
                Text("Quitting does not change the fan mode.")
                    .font(.caption)
                    .adaptiveSecondary()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
            }

            FooterButton("Quit fanctl", shortcut: KeyboardShortcut("q", modifiers: .command), glyph: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Helpers

    private var colorScheme: ColorScheme? {
        switch settings.appearanceScheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private func ageLabel(_ age: TimeInterval?) -> String {
        guard let age else { return "–" }
        if age < 2 { return "updated now" }
        return "updated \(Int(age))s ago"
    }

    private func thermalDescriptorColor(_ d: ThermalDescriptor) -> Color {
        switch d {
        case .normal: return .secondary
        case .warm, .hot: return .orange
        case .critical: return .red
        }
    }

    private func openInstallInstructions() {
        if let url = URL(string: "https://github.com/egolge/fanctl#installation") {
            NSWorkspace.shared.open(url)
        }
    }

    private func openSettingsWindow() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }
}

// MARK: - Supporting views

private struct SectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .adaptiveSecondary()
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }
}

private struct CompactFanRow: View {
    let fan: FanInfo
    let settings: AppSettings

    var body: some View {
        HStack {
            Text("Fan \(fan.index + 1)")
                .font(.subheadline)
            Spacer()
            Group {
                Text(formattedRPM(fan.actualRPM))
                    .font(.system(.subheadline, design: .monospaced))
                if fan.manualMode, fan.targetRPM != fan.actualRPM {
                    Text("· target \(formattedRPM(fan.targetRPM))")
                        .font(.caption)
                        .adaptiveSecondary()
                }
            }
            Text(fan.manualMode ? "Manual" : "Auto")
                .font(.caption)
                .foregroundStyle(fan.manualMode ? Color.orange : .secondary)
                .frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(fanAccessibilityLabel)
    }

    private var fanAccessibilityLabel: String {
        let mode = fan.manualMode ? "manual" : "automatic"
        return "Fan \(fan.index + 1): \(fan.actualRPM) RPM, target \(fan.targetRPM), range \(fan.minRPM)–\(fan.maxRPM), \(mode)"
    }

    private func formattedRPM(_ rpm: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return (f.string(from: NSNumber(value: rpm)) ?? "\(rpm)") + " RPM"
    }
}

private struct ProfileButton: View {
    let profile: FanProfile
    let isActive: Bool
    let isEnabled: Bool
    let isPending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isPending {
                    PendingIndicator(scale: 0.7)
                } else if isActive {
                    Image(systemName: "checkmark").imageScale(.small)
                }
                Text(profile.rawValue.capitalized)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(isActive ? .accentColor : nil)
        .disabled(!isEnabled || isPending)
        .accessibilityLabel("\(profile.rawValue.capitalized) profile\(isActive ? ", active" : "")")
    }
}

private struct FooterButton: View {
    let title: String
    let shortcut: KeyboardShortcut?
    let shortcutGlyph: String?
    let action: () -> Void

    init(
        _ title: String,
        shortcut: KeyboardShortcut? = nil,
        glyph: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.shortcut = shortcut
        self.shortcutGlyph = glyph
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                if let shortcutGlyph {
                    Text(shortcutGlyph)
                        .adaptiveSecondary()
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 3)
        .modifier(OptionalKeyboardShortcut(shortcut: shortcut))
    }
}

private struct OptionalKeyboardShortcut: ViewModifier {
    let shortcut: KeyboardShortcut?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let shortcut {
            content.keyboardShortcut(shortcut)
        } else {
            content
        }
    }
}
