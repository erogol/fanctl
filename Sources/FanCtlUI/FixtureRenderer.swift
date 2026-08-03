import AppKit
import SwiftUI
import FanCtlUILib
import FanCtlCore

/// Clock with a mutable offset so aged/stale states survive the view's own
/// polling (MenuBarView calls model.start(), which resets `now` every second).
final class OffsetClock: @unchecked Sendable {
    private let lock = NSLock()
    private var offset: TimeInterval = 0

    func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return Date().addingTimeInterval(offset)
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        offset += seconds
        lock.unlock()
    }
}

// Offscreen fixture renderer for deterministic visual QA.
//
// Renders a fixture-backed view into an offscreen window and writes a PNG. No
// screen capture, no Screen Recording permission, no real daemon: the transport
// is always a read-only FixtureTransport, so this can never write fan hardware.
//
//   fanctl-ui --render-fixture --mode menu --state manual \
//             --appearance dark --output /tmp/menu_manual_dark.png
//
// Modes: menu, dashboard, dashboard-min, dashboard-narrow, settings, manual
// --age <seconds> ages the fetched status so stale states can be rendered.
//
// Exit codes: 0 ok, 1 error, 2 clipped (size-to-fit modes), 3 blank/transparent.
@MainActor
enum FixtureRenderer {

    struct Request {
        var mode = "menu"
        var state = FixtureState.normal
        var appearance = "light"
        var output = ""
        var ageSeconds: Double = 0
    }

    static func parse(_ args: [String]) -> Request? {
        guard args.contains("--render-fixture") else { return nil }
        var request = Request()
        var index = 0
        while index < args.count {
            let arg = args[index]
            let next: String? = index + 1 < args.count ? args[index + 1] : nil
            switch arg {
            case "--mode":
                if let next { request.mode = next; index += 1 }
            case "--state":
                if let next { request.state = FixtureState(rawValue: next) ?? .normal; index += 1 }
            case "--appearance":
                if let next { request.appearance = next; index += 1 }
            case "--output":
                if let next { request.output = next; index += 1 }
            case "--age":
                if let next { request.ageSeconds = Double(next) ?? 0; index += 1 }
            default:
                break
            }
            index += 1
        }
        return request.output.isEmpty ? nil : request
    }

    static func run(_ request: Request) async -> Never {
        let suiteName = "fanctl.render.\(ProcessInfo.processInfo.processIdentifier)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fail("could not create an isolated UserDefaults suite")
        }
        defaults.removePersistentDomain(forName: suiteName)

        let settings = AppSettings(defaults: defaults)
        settings.appearanceScheme = request.appearance

        // Always a read-only fixture transport.
        let clock = OffsetClock()
        let model = AppModel(
            transport: FixtureTransport(state: request.state),
            settings: settings,
            clock: { clock.now() }
        )
        if request.state == .loading {
            // Render while the first request is still in flight so the genuine
            // loading state is captured instead of the post-timeout failure.
            Task { await model.fetchAll() }
        } else {
            await model.fetchAll()
        }

        // Age the data so stale presentation renders deterministically. The
        // offset lives in the clock, so later polls cannot reset the age.
        if request.ageSeconds > 0 {
            clock.advance(by: request.ageSeconds)
            model.now = clock.now()
        }

        let scheme: ColorScheme? = request.appearance == "dark" ? .dark
            : (request.appearance == "light" ? .light : nil)

        let content: AnyView
        var requestedSize: NSSize
        let sizeToFitHeight: Bool
        let sizeToFitWidth: Bool

        switch request.mode {
        case "menu":
            content = AnyView(MenuBarView())
            requestedSize = NSSize(width: 360, height: 600)
            sizeToFitHeight = true
            sizeToFitWidth = false

        case "dashboard":
            content = AnyView(DashboardView())
            requestedSize = NSSize(width: 700, height: 620)
            sizeToFitHeight = false
            sizeToFitWidth = false

        case "dashboard-min":
            content = AnyView(DashboardView())
            requestedSize = NSSize(width: 540, height: 480)
            sizeToFitHeight = false
            sizeToFitWidth = false

        case "dashboard-narrow":
            // Minimum supported width, natural height: exposes horizontal
            // clipping that a fixed-height window would hide.
            content = AnyView(DashboardView())
            requestedSize = NSSize(width: 540, height: 480)
            sizeToFitHeight = true
            sizeToFitWidth = false

        case "settings":
            content = AnyView(SettingsView())
            requestedSize = NSSize(width: 500, height: 420)
            sizeToFitHeight = true
            sizeToFitWidth = true

        case "manual":
            content = AnyView(ManualControlsSheet())
            requestedSize = NSSize(width: 420, height: 520)
            sizeToFitHeight = true
            sizeToFitWidth = true

        default:
            fail("unknown mode '\(request.mode)' (menu, dashboard, dashboard-min, dashboard-narrow, settings, manual)")
        }

        // An opaque background guarantees the snapshot has real pixels and makes
        // light/dark contrast inspection meaningful.
        let root = AnyView(
            content
                .environmentObject(model)
                .environmentObject(settings)
                .preferredColorScheme(scheme)
                .background(Color(nsColor: .windowBackgroundColor))
        )

        let hosting = NSHostingView(rootView: root)

        // Host in an offscreen window so SwiftUI performs a real layout/display.
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: requestedSize),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: request.appearance == "dark" ? .darkAqua : .aqua)
        window.isOpaque = true
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hosting
        window.setContentSize(requestedSize)
        hosting.frame = NSRect(origin: .zero, size: requestedSize)
        window.orderBack(nil)
        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        // Let SwiftUI settle before measuring: some content (stale banners,
        // error notices) only appears after the first layout pass.
        try? await Task.sleep(nanoseconds: request.state == .loading ? 250_000_000 : 500_000_000)
        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        if sizeToFitHeight || sizeToFitWidth {
            for _ in 0..<4 {
                let measured = hosting.fittingSize
                let width = sizeToFitWidth
                    ? max(requestedSize.width, ceil(measured.width))
                    : requestedSize.width
                let height = sizeToFitHeight
                    ? max(1, ceil(measured.height))
                    : requestedSize.height
                let target = NSSize(width: width, height: height)
                if abs(target.height - requestedSize.height) < 0.5,
                   abs(target.width - requestedSize.width) < 0.5 {
                    break
                }
                requestedSize = target
                window.setContentSize(requestedSize)
                hosting.frame = NSRect(origin: .zero, size: requestedSize)
                window.displayIfNeeded()
                hosting.layoutSubtreeIfNeeded()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }

        window.displayIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let bounds = hosting.bounds

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else {
            fail("could not allocate a bitmap for \(bounds)")
        }
        hosting.cacheDisplay(in: bounds, to: rep)

        // Mechanical blank/transparency gate: a render that is mostly
        // transparent or one flat colour is not usable QA evidence.
        var sampled = 0
        var opaque = 0
        var histogram: [UInt32: Int] = [:]
        let step = 4
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let colour = rep.colorAt(x: x, y: y) else { continue }
                sampled += 1
                if colour.alphaComponent > 0.98 { opaque += 1 }
                let red = UInt32((colour.redComponent * 255).rounded())
                let green = UInt32((colour.greenComponent * 255).rounded())
                let blue = UInt32((colour.blueComponent * 255).rounded())
                histogram[(red << 16) | (green << 8) | blue, default: 0] += 1
            }
        }
        let opaqueRatio = sampled > 0 ? Double(opaque) / Double(sampled) : 0
        let uniformRatio = sampled > 0 ? Double(histogram.values.max() ?? 0) / Double(sampled) : 1

        // Content touching the outer edge band is the signature of real clipping.
        // Compare against the modal (background) colour at full resolution.
        let backgroundKey = histogram.max(by: { $0.value < $1.value })?.key ?? 0
        func isContent(_ x: Int, _ y: Int) -> Bool {
            guard let colour = rep.colorAt(x: x, y: y) else { return false }
            let red = UInt32((colour.redComponent * 255).rounded())
            let green = UInt32((colour.greenComponent * 255).rounded())
            let blue = UInt32((colour.blueComponent * 255).rounded())
            return ((red << 16) | (green << 8) | blue) != backgroundKey
        }
        let band = 3
        var edgeRight = 0
        var edgeLeft = 0
        for y in 0..<rep.pixelsHigh {
            for offset in 0..<band {
                if isContent(rep.pixelsWide - 1 - offset, y) { edgeRight += 1 }
                if isContent(offset, y) { edgeLeft += 1 }
            }
        }
        var edgeTop = 0
        var edgeBottom = 0
        for x in 0..<rep.pixelsWide {
            for offset in 0..<band {
                if isContent(x, offset) { edgeTop += 1 }
                if isContent(x, rep.pixelsHigh - 1 - offset) { edgeBottom += 1 }
            }
        }

        guard let data = rep.representation(using: .png, properties: [:]) else {
            fail("could not encode PNG data")
        }

        do {
            try data.write(to: URL(fileURLWithPath: request.output))
        } catch {
            fail("could not write \(request.output): \(error)")
        }

        // `fitting` is the view's IDEAL size. For a ScrollView (or a ViewThatFits
        // that has a wider preferred variant) an ideal size larger than the frame
        // is normal, so only treat an overflow as a failure on the dimensions this
        // mode promises to fit.
        let clipped = (sizeToFitHeight && fitting.height > bounds.height + 0.5)
            || (sizeToFitWidth && fitting.width > bounds.width + 0.5)
        let idealOverflow = fitting.height > bounds.height + 0.5 || fitting.width > bounds.width + 0.5
        let blank = opaqueRatio < 0.95 || uniformRatio > 0.97
        print(
            "OK mode=\(request.mode) state=\(request.state.rawValue) appearance=\(request.appearance) "
            + "frame=\(Int(bounds.width))x\(Int(bounds.height)) "
            + "fitting=\(Int(ceil(fitting.width)))x\(Int(ceil(fitting.height))) "
            + "clipped=\(clipped) idealOverflow=\(idealOverflow) "
            + "opaque=\(String(format: "%.3f", opaqueRatio)) "
            + "uniform=\(String(format: "%.3f", uniformRatio)) "
            + "edgeL=\(edgeLeft) edgeR=\(edgeRight) edgeT=\(edgeTop) edgeB=\(edgeBottom) "
            + "blank=\(blank) bytes=\(data.count) path=\(request.output)"
        )

        if blank { exit(3) }
        exit(clipped && (sizeToFitHeight || sizeToFitWidth) ? 2 : 0)
    }

    private static func fail(_ message: String) -> Never {
        fputs("ERROR: \(message)\n", stderr)
        exit(1)
    }
}