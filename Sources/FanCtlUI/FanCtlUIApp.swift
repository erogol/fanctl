import SwiftUI
import AppKit
import FanCtlUILib
import FanCtlCore

@main
struct FanCtlUIApp: App {
    @StateObject private var model: AppModel
    @StateObject private var settings: AppSettings
    private let fixtureWindow: Bool
    private let fixtureDashboardSize: NSSize?
    private let fixtureSettingsAppearance: String?
    private static var fixturePreviewWindow: NSWindow?
    private static var fixtureDashboardWindow: NSWindow?
    private static var fixtureSettingsWindow: NSWindow?
    private static var fixtureSettingsDefaults: UserDefaults?

    init() {
        let args = ProcessInfo.processInfo.arguments
        let dashboardSize = Self.fixtureDashboardSize(from: args)
        let settingsAppearance = Self.fixtureSettingsAppearance(from: args)

        let s: AppSettings
        if let settingsAppearance {
            let suiteName = "fanctl.fixture.settings.\(ProcessInfo.processInfo.processIdentifier)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let fixtureSettings = AppSettings(defaults: defaults)
            fixtureSettings.appearanceScheme = settingsAppearance
            Self.fixtureSettingsDefaults = defaults
            s = fixtureSettings
        } else {
            s = AppSettings()
        }

        let transport = Self.pickTransport()
        let m = AppModel(transport: transport, settings: s)
        _settings = StateObject(wrappedValue: s)
        _model = StateObject(wrappedValue: m)
        fixtureWindow = args.contains("--fixture-window")
        fixtureDashboardSize = dashboardSize
        fixtureSettingsAppearance = settingsAppearance
        if fixtureWindow {
            DispatchQueue.main.async {
                Self.showFixtureWindow(model: m, settings: s)
            }
        }
        if let dashboardSize {
            DispatchQueue.main.async {
                Self.showFixtureDashboard(model: m, settings: s, contentSize: dashboardSize)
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

        Window("Dashboard", id: "dashboard") {
            DashboardView()
                .environmentObject(model)
                .environmentObject(settings)
                .preferredColorScheme(Self.colorScheme(for: settings.appearanceScheme))
        }
        .defaultSize(width: 700, height: 620)
        .windowResizability(.contentMinSize)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environmentObject(model)
                .environmentObject(settings)
                .preferredColorScheme(Self.colorScheme(for: settings.appearanceScheme))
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

    private static func showFixtureDashboard(
        model: AppModel,
        settings: AppSettings,
        contentSize: NSSize
    ) {
        let content = DashboardView()
            .environmentObject(model)
            .environmentObject(settings)
            .preferredColorScheme(colorScheme(for: settings.appearanceScheme))
            .frame(width: contentSize.width, height: contentSize.height)
        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(origin: .zero, size: contentSize)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "fanctl Dashboard Fixture"
        window.contentView = hostingView
        window.contentMinSize = contentSize
        window.contentMaxSize = contentSize
        window.setContentSize(contentSize)
        window.center()
        fixtureDashboardWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.setContentSize(contentSize)

        Task { await model.fetchAll() }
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

    private static func fixtureDashboardSize(from args: [String]) -> NSSize? {
        guard let index = args.firstIndex(of: "--fixture-dashboard"),
              index + 1 < args.count else { return nil }
        let manualSheet = args.contains("--fixture-manual-controls")
        switch args[index + 1] {
        case "default":
            return manualSheet
                ? NSSize(width: 760, height: 700)
                : NSSize(width: 700, height: 620)
        case "minimum": return NSSize(width: 540, height: 480)
        default: return nil
        }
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
            args.contains("--fixture-dashboard") ||
            args.contains("--fixture-settings") ||
            args.contains("--fixture-manual-controls") {
            return FixtureTransport(state: .disconnected)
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
