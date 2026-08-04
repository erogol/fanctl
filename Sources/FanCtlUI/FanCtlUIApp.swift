import SwiftUI
import AppKit
import Combine
import FanCtlUILib
import FanCtlCore

/// Applies the saved appearance preference at the AppKit level.
///
/// `NSApp.appearance` covers every window the process owns uniformly — the
/// Settings window, its nested containers and the MenuBarExtra popover — which
/// SwiftUI's per-view `.preferredColorScheme` does not: passing `nil` for
/// "system" cannot clear a scheme already forced onto a nested container, so
/// switching dark -> system used to leave stale dark content behind.
@MainActor
final class AppearanceController {
    private let settings: AppSettings
    private var cancellable: AnyCancellable?

    init(settings: AppSettings) {
        self.settings = settings
        // Honour the persisted preference at launch. Deferred: NSApp does not
        // exist yet while the App struct is being initialised, so applying
        // synchronously here would trap on a nil implicitly-unwrapped NSApp.
        Task { @MainActor [weak self] in self?.apply() }
        // `objectWillChange` fires BEFORE the new value is stored, so hop onto a
        // fresh main-actor job to read the value that was just written.
        cancellable = settings.objectWillChange.sink { _ in
            Task { @MainActor [weak self] in self?.apply() }
        }
    }

    private func apply() {
        // NSApp is an implicitly-unwrapped Optional that stays nil until AppKit
        // has created the shared application.
        guard NSApp != nil else { return }
        NSApp.appearance = Self.appearance(for: settings.appearanceScheme)
    }

    /// "light" -> aqua, "dark" -> darkAqua, anything else -> nil (follow system).
    static func appearance(for scheme: String) -> NSAppearance? {
        switch scheme {
        case "light": return NSAppearance(named: .aqua)
        case "dark": return NSAppearance(named: .darkAqua)
        default: return nil
        }
    }
}

@main
struct FanCtlUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    @StateObject private var settings: AppSettings
    private let fixtureWindow: Bool
    private let fixtureSettingsAppearance: String?
    private static var fixturePreviewWindow: NSWindow?
    private static var fixtureSettingsWindow: NSWindow?
    private static var fixtureSettingsDefaults: UserDefaults?
    private static var appearanceController: AppearanceController?
    static var daemonManager: DaemonManager?

    init() {
        let args = ProcessInfo.processInfo.arguments
        let settingsAppearance = Self.fixtureSettingsAppearance(from: args)
        // --fixture-appearance forces light/dark for ANY fixture window without
        // also opening the Settings window (deterministic screenshot QA).
        let appearanceOverride = Self.fixtureAppearance(from: args) ?? settingsAppearance

        let s: AppSettings
        if let appearanceOverride {
            let suiteName = "fanctl.fixture.settings.\(ProcessInfo.processInfo.processIdentifier)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let fixtureSettings = AppSettings(defaults: defaults)
            fixtureSettings.appearanceScheme = appearanceOverride
            Self.fixtureSettingsDefaults = defaults
            s = fixtureSettings
        } else {
            s = AppSettings()
        }

        // Drive NSApp.appearance from the saved preference (applies at launch and
        // on every later change). Skipped in --render-fixture mode, where the
        // renderer pins the app/window appearance to the requested value itself.
        if !args.contains("--render-fixture") {
            Self.appearanceController = AppearanceController(settings: s)
        }

        // Offscreen render mode: draw one fixture view to PNG and exit.
        if let renderRequest = FixtureRenderer.parse(args) {
            DispatchQueue.main.async {
                Task { @MainActor in
                    await FixtureRenderer.run(renderRequest)
                }
            }
        }

        let transport = Self.pickTransport()
        let m = AppModel(transport: transport, settings: s)
        _settings = StateObject(wrappedValue: s)
        _model = StateObject(wrappedValue: m)
        fixtureWindow = args.contains("--fixture-window")
        fixtureSettingsAppearance = settingsAppearance

        // Auto-launch embedded daemon when running as a bundled .app
        if DaemonManager.shouldManage {
            let dm = DaemonManager()
            Self.daemonManager = dm
            DispatchQueue.main.async {
                Task { @MainActor in
                    await dm.launchIfNeeded()
                }
            }
        }

        if fixtureWindow {
            DispatchQueue.main.async {
                Self.showFixtureWindow(model: m, settings: s)
            }
        }
        if let settingsAppearance {
            DispatchQueue.main.async {
                Self.showFixtureSettings(settings: s, appearance: settingsAppearance)
            }
        }
        // start() is called via .task in the menu bar content so the main
        // run loop is ready before polling begins.
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
                .environmentObject(settings)
        } label: {
            MenuBarLabel(model: model, settings: settings)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(settings)
        }
    }

    private static func showFixtureWindow(model: AppModel, settings: AppSettings) {
        let content = MenuBarView()
            .environmentObject(model)
            .environmentObject(settings)
            .frame(width: 360)
        let hostingView = NSHostingView(rootView: content)
        // Apply appearance override so fixture window respects dark/light setting
        switch settings.appearanceScheme {
        case "dark":
            hostingView.appearance = NSAppearance(named: .darkAqua)
        case "light":
            hostingView.appearance = NSAppearance(named: .aqua)
        default:
            break
        }
        hostingView.frame = NSRect(x: 0, y: 0, width: 360, height: 600)
        hostingView.layoutSubtreeIfNeeded()
        let measuredHeight = min(max(hostingView.fittingSize.height, 240), 600)
        let contentSize = NSSize(width: 360, height: measuredHeight)
        hostingView.frame = NSRect(origin: .zero, size: contentSize)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "fanctl Fixture Preview"
        window.contentView = hostingView
        window.setContentSize(contentSize)
        window.minSize = contentSize
        window.center()
        fixturePreviewWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private static func showFixtureSettings(settings: AppSettings, appearance: String) {
        let contentSize = NSSize(width: 480, height: 430)
        let content = SettingsView()
            .environmentObject(AppModel(
                transport: FixtureTransport(state: .disconnected),
                settings: settings
            ))
            .environmentObject(settings)
            .preferredColorScheme(colorScheme(for: appearance))
        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(origin: .zero, size: contentSize)

        let nativeAppearance: NSAppearance.Name = appearance == "dark" ? .darkAqua : .aqua
        hostingView.appearance = NSAppearance(named: nativeAppearance)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "fanctl Settings Fixture"
        window.appearance = NSAppearance(named: nativeAppearance)
        window.contentView = hostingView
        window.setContentSize(contentSize)
        window.center()
        fixtureSettingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // Parses `--fixture-appearance <light|dark>`: forces the appearance of every
    // fixture window without opening the Settings window.
    private static func fixtureAppearance(from args: [String]) -> String? {
        guard let index = args.firstIndex(of: "--fixture-appearance"),
              index + 1 < args.count else { return nil }
        let value = args[index + 1]
        return (value == "light" || value == "dark") ? value : nil
    }

    private static func fixtureSettingsAppearance(from args: [String]) -> String? {
        guard let index = args.firstIndex(of: "--fixture-settings"),
              index + 1 < args.count else { return nil }
        switch args[index + 1] {
        case "light", "dark": return args[index + 1]
        default: return nil
        }
    }

    // Pick the transport based on launch arguments or environment variable.
    static func pickTransport() -> any FanTransport {
        let args = ProcessInfo.processInfo.arguments
        if let idx = args.firstIndex(of: "--fixture") {
            guard idx + 1 < args.count,
                  let state = FixtureState(rawValue: args[idx + 1]) else {
                return FixtureTransport(state: .disconnected)
            }
            return FixtureTransport(state: state)
        }
        if let envVal = ProcessInfo.processInfo.environment["FANCTL_FIXTURE"] {
            guard let state = FixtureState(rawValue: envVal) else {
                return FixtureTransport(state: .disconnected)
            }
            return FixtureTransport(state: state)
        }
        if args.contains("--fixture-window") ||
            args.contains("--fixture-settings") ||
            args.contains("--fixture-appearance") ||
            args.contains("--render-fixture") ||
            args.contains("--fixture-manual-controls") {
            return FixtureTransport(state: .disconnected)
        }
        // When bundled (.app), use the embedded socket path so we can talk
        // to the auto-launched daemon without a system-wide install.
        if DaemonManager.shouldManage {
            return DaemonTransport(socketPath: DaemonManager.embeddedSocketPath)
        }
        return DaemonTransport()
    }

    private static func colorScheme(for key: String) -> ColorScheme? {
        switch key {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        // Stop the embedded daemon if we started it
        FanCtlUIApp.daemonManager?.stopIfNeeded()
    }
}
