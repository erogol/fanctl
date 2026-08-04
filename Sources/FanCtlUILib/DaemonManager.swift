import Foundation
import FanCtlCore

/// Manages an embedded fanctld process lifecycle.
/// When the app is bundled, fanctld lives in Contents/Resources/.
/// The daemon needs root for SMC access, so we spawn it via osascript
/// (admin password prompt). On quit, we terminate the process.
@MainActor
public final class DaemonManager {
    private var daemonProcess: Process?
    public private(set) var isManaging: Bool = false
    public private(set) var lastError: String?

    public init() {}

    /// Socket path for the embedded daemon. Uses /tmp so it works without root
    /// for the socket itself (the daemon still needs root for SMC).
    public static var embeddedSocketPath: String {
        "/tmp/fanctld-\(getuid()).sock"
    }

    /// Returns the path to the embedded fanctld binary if running inside a .app bundle,
    /// nil otherwise.
    public static var embeddedDaemonPath: String? {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app" else { return nil }
        let candidate = bundle.path(forResource: "fanctld", ofType: nil)
        return candidate
    }

    /// True when we should manage the daemon lifecycle (bundled app, not fixture/CLI mode).
    public static var shouldManage: Bool {
        guard embeddedDaemonPath != nil else { return false }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--fixture") || args.contains("--fixture-window") ||
            args.contains("--fixture-dashboard") || args.contains("--fixture-settings") ||
            args.contains("--fixture-appearance") || args.contains("--render-fixture") {
            return false
        }
        return true
    }

    /// Launch the embedded daemon. If the socket is already connectable, skip.
    public func launchIfNeeded() async {
        guard Self.shouldManage else { return }
        guard let daemonPath = Self.embeddedDaemonPath else { return }

        let socketPath = Self.embeddedSocketPath

        // Check if daemon is already running on our socket
        if isSocketReachable(socketPath) {
            isManaging = false  // Someone else started it (e.g. system install)
            return
        }

        isManaging = true

        // Spawn via osascript with admin privileges. The daemon needs root for SMC.
        // We use a detached process so it survives if the UI crashes,
        // but we track the PID for cleanup on quit.
        let uid = getuid()
        let logPath = "/tmp/fanctld-\(uid).log"
        let pidPath = "/tmp/fanctld-\(uid).pid"
        // Pass FANCTLD_SOCKET so the daemon listens on our user-writable path,
        // not the default /var/run/fanctld.sock which requires root to create.
        let script = "do shell script \"FANCTLD_SOCKET=\\\"\(socketPath)\\\" \(daemonPath) &> \(logPath) & echo $! > \(pidPath)\" with administrator privileges"

        let task = Process()
        task.launchPath = "/usr/bin/osascript"
        task.arguments = ["-e", script]

        do {
            try task.run()
            // Wait for it to finish (it just launches the daemon and exits)
            task.waitUntilExit()

            // Give the daemon a moment to bind the socket
            try? await Task.sleep(nanoseconds: 1_000_000_000)

            if isSocketReachable(socketPath) {
                lastError = nil
            } else {
                lastError = "Daemon was launched but socket is not reachable"
            }
        } catch {
            lastError = "Failed to launch daemon: \(error.localizedDescription)"
            isManaging = false
        }
    }

    /// Stop the embedded daemon if we started it.
    public func stopIfNeeded() {
        guard isManaging else { return }
        isManaging = false

        // Read the PID file and kill the process
        let pidPath = "/tmp/fanctld-\(getuid()).pid"
        guard let pidStr = try? String(contentsOfFile: pidPath),
              let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            // Try killing via the socket cleanup
            cleanupSocket()
            return
        }

        // Send SIGTERM to the daemon
        kill(pid, SIGTERM)

        // Wait briefly, then SIGKILL if still alive
        Thread.sleep(forTimeInterval: 0.5)
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }

        cleanupSocket()
    }

    private func cleanupSocket() {
        let socketPath = Self.embeddedSocketPath
        let pidPath = "/tmp/fanctld-\(getuid()).pid"
        unlink(socketPath)
        unlink(pidPath)
    }

    /// Check if a Unix socket is connectable.
    private func isSocketReachable(_ path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for i in 0..<min(bytes.count, buf.count - 1) {
                buf[i] = bytes[i]
            }
        }

        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return connected == 0
    }
}