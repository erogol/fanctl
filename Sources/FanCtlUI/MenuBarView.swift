import SwiftUI
import FanCtlUILib
import FanCtlCore

// MARK: - Menu bar label (the button visible in the menu bar)

@MainActor
struct MenuBarLabel: View {
    // Observed, not plain stored properties: the MenuBarExtra label is hosted
    // outside the normal window hierarchy, so it only re-renders when it
    // subscribes to these objects itself. Without this, changing
    // "Menu bar display" never updates the visible menu bar item.
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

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
            guard let mode = model.fanStatus?.controlMode else { return temp }
            // Middle dot keeps the mode token clear of the unit suffix.
            return "\(temp) · \(mode.compactModeLabel)"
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
    /// Renders the popover with the inline manual area already expanded
    /// (fixture QA only).
    var manualExpandedAtLaunch = ProcessInfo.processInfo.arguments
        .contains("--fixture-manual-controls")

    @State private var manualExpanded = false
    @State private var targetRPM: Int = 0
    @State private var showMaxConfirmation = false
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
        .confirmationDialog(
            "Set every fan to its detected maximum?",
            isPresented: $showMaxConfirmation,
            titleVisibility: .visible
        ) {
            Button("Set Maximum", role: .destructive) {
                Task { await model.sendCommand(.max) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cooling will increase and the Mac may become loud. This mode persists after fanctl quits.")
        }
        .task {
            guard !didStart else { return }
            didStart = true
            if manualExpandedAtLaunch {
                await model.fetchAll()
                manualExpanded = true
                initRPM()
                model.startPolling()
            } else {
                model.start()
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
        default: return .secondary
        }
    }

    // MARK: Body

    @ViewBuilder
    private var popoverBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                if let parseError = model.statusParseError, model.fanStatus == nil {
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
        if let parseError = model.statusParseError {
            statusErrorNotice(parseError)
            Divider().padding(.horizontal, 16)
        }

        if case .stale = model.connectionState {
            staleNotice
            Divider().padding(.horizontal, 16)
        }

        if let cmdError = model.commandError {
            commandErrorNotice(cmdError)
            Divider().padding(.horizontal, 16)
        }

        if let hottest = model.sensorStatus?.hottest {
            thermalSummary(hottest: hottest)
            Divider().padding(.horizontal, 16)
        } else if model.sensorReadFailed || model.sensorsConfirmedAbsent {
            sensorWarning
            Divider().padding(.horizontal, 16)
        }

        if let mode = model.fanStatus?.controlMode, mode.isNonAutomatic {
            persistenceRow
            Divider().padding(.horizontal, 16)
        }

        if let fans = model.fanStatus?.fans, !fans.isEmpty {
            SectionHeader(title: "FANS")
            VStack(spacing: 10) {
                ForEach(fans, id: \.index) { fan in
                    FanGauge(fan: fan, compact: true)
                }
            }
            .padding(.horizontal, Theme.inset)
            .padding(.bottom, 8)
            Divider().padding(.horizontal, 16)
        } else if model.fanStatus != nil {
            noFansNotice
            Divider().padding(.horizontal, 16)
        }

        profileSection
    }

    private func thermalSummary(hottest: TemperatureReading) -> some View {
        let age = model.sensorStatus.map { model.now.timeIntervalSince($0.timestamp) }
        return ThermalHero(
            reading: hottest,
            unit: settings.temperatureUnit,
            age: age,
            size: 30
        )
        .padding(.horizontal, Theme.inset)
        .padding(.vertical, 8)
    }

    private var sensorWarning: some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle")
                .adaptiveSecondary()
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
        .adaptiveSecondary()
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

    // Compact persistence warning: icon + text on left, small Return to Auto button on right
    private var persistenceRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .adaptiveSecondary()
                .font(.caption)
            Text("Mode persists after quit")
                .font(.caption)
                .adaptiveSecondary()
            Spacer()
            Button("Auto") {
                Task { await model.sendCommand(.auto) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.isWritable)
            .accessibilityHint("Returns all fans to macOS automatic control")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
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
            ProfilePicker(
                active: model.fanStatus?.activeProfile,
                isEnabled: model.profilesEnabled,
                pending: pendingProfile
            ) { profile in
                Task { await model.sendCommand(.profile(profile)) }
            }
            .padding(.horizontal, Theme.inset)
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
            manualSpeedArea
        }
        .padding(.vertical, 8)
    }

    // MARK: Manual speed (inline, collapsible)

    private var manualSpeedArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                manualExpanded.toggle()
                if manualExpanded { initRPM() }
            } label: {
                HStack(spacing: 6) {
                    Text("Manual speed")
                        .font(.subheadline)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .rotationEffect(.degrees(manualExpanded ? 90 : 0))
                        .adaptiveSecondary()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Manual speed")
            .accessibilityHint("Sets one fixed speed for every fan")

            if manualExpanded {
                manualControls
            }
        }
        .padding(.horizontal, Theme.inset)
        .padding(.top, 6)
        .motionSafeAnimation(value: manualExpanded)
    }

    @ViewBuilder
    private var manualControls: some View {
        switch rpmRange {
        case .unavailable:
            Text("No common speed across fans")
                .font(.caption)
                .adaptiveSecondary()

        case .single(let value):
            VStack(alignment: .leading, spacing: 10) {
                rpmReadout(value, percent: nil)
                Text("All fans support exactly \(formattedRPM(value)).")
                    .font(.caption)
                    .adaptiveSecondary()
                manualActions(apply: value)
            }

        case .range(let range):
            VStack(alignment: .leading, spacing: 10) {
                rpmReadout(targetRPM, percent: percent(for: targetRPM, in: range))

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { Double(targetRPM) },
                            set: { targetRPM = Int($0.rounded()) }
                        ),
                        in: Double(range.lowerBound)...Double(range.upperBound)
                    )
                    .accessibilityLabel("Target RPM")
                    .accessibilityValue("\(targetRPM) RPM")

                    HStack {
                        Text(rpmDigits(range.lowerBound))
                        Spacer()
                        Text(rpmDigits(range.upperBound))
                    }
                    .font(.caption2)
                    .monospacedDigit()
                    .adaptiveSecondary()
                }

                manualActions(apply: targetRPM)
            }
        }
    }

    private func rpmReadout(_ rpm: Int, percent: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(rpmDigits(rpm))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text("RPM")
                .font(.caption)
                .adaptiveSecondary()
            Spacer(minLength: 6)
            if let percent {
                Text("\(percent)%")
                    .font(.caption)
                    .monospacedDigit()
                    .adaptiveSecondary()
            }
        }
    }

    private func manualActions(apply rpm: Int) -> some View {
        HStack(spacing: 12) {
            Button("Apply") {
                Task { await model.sendCommand(.set(rpm)) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!model.isWritable)

            Button("Set Maximum…") { showMaxConfirmation = true }
                .buttonStyle(.plain)
                .font(.caption)
                .adaptiveSecondary()
                .disabled(!model.isWritable)
                .accessibilityHint("Sets every fan to its detected maximum speed")

            Spacer(minLength: 0)
        }
    }

    private var rpmRange: RPMRange {
        model.fanStatus?.commonRPMRange ?? .unavailable
    }

    private func percent(for rpm: Int, in range: ClosedRange<Int>) -> Int {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 100 }
        return Int(((Double(rpm - range.lowerBound) / Double(span)) * 100).rounded())
    }

    private func initRPM() {
        switch rpmRange {
        case .unavailable: break
        case .single(let value): targetRPM = value
        case .range(let range):
            if let existing = model.fanStatus?.fans.first?.targetRPM, range.contains(existing) {
                targetRPM = existing
            } else {
                targetRPM = (range.lowerBound + range.upperBound) / 2
            }
        }
    }

    // MARK: Footer

    private var popoverFooter: some View {
        VStack(spacing: 2) {
            // SettingsLink is the supported way to open the Settings scene from a
            // MenuBarExtra (the showSettingsWindow: selector is unreliable for an
            // agent app that is not frontmost). Styled to match FooterButton.
            // The package still declares macOS 13, so the old selector remains
            // as the pre-14 fallback.
            if #available(macOS 14.0, *) {
                SettingsLink {
                    HStack(spacing: 8) {
                        Text("Settings…")
                        Spacer(minLength: 8)
                        Text("⌘,")
                            .adaptiveSecondary()
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 3)
                .keyboardShortcut(",", modifiers: .command)
                .simultaneousGesture(TapGesture().onEnded {
                    activateSettingsWindow()
                })
            } else {
                FooterButton("Settings…", shortcut: KeyboardShortcut(",", modifiers: .command), glyph: "⌘,") {
                    activateSettingsWindow()
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }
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

    private var pendingProfile: FanProfile? {
        if case .profile(let p) = model.pendingCommand { return p }
        return nil
    }

    // MARK: Helpers

    /// Brings the agent app (and therefore the freshly opened Settings window)
    /// to the front. The deferred pass covers the case where SettingsLink
    /// creates the window after this gesture fires.
    private func activateSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.isVisible && $0.title == "Settings" }?
                .makeKeyAndOrderFront(nil)
        }
    }
}

// MARK: - Supporting views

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
