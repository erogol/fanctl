import SwiftUI
import AppKit
import FanCtlUILib
import FanCtlCore

@main
struct FanCtlUIApp: App {
    @StateObject private var model: AppModel
    @StateObject private var settings: AppSettings
    private let fixtureWindow: Bool
    private static var fixturePreviewWindow: NSWindow?

    init() {
        let s = AppSettings()
        let transport = Self.pickTransport()
        let m = AppModel(transport: transport, settings: s)
        _settings = StateObject(wrappedValue: s)
        _model = StateObject(wrappedValue: m)
        fixtureWindow = ProcessInfo.processInfo.arguments.contains("--fixture-window")
        if fixtureWindow {
            DispatchQueue.main.async {
                Self.showFixtureWindow(model: m, settings: s)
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
        if args.contains("--fixture-window") {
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
