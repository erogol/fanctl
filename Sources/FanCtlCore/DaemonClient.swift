import Foundation

public enum DaemonClientError: Error, CustomStringConvertible {
    case unavailable(String)

    public var description: String {
        if case .unavailable(let msg) = self { return msg }
        return "daemon unavailable"
    }
}

public final class DaemonClient {
    public static var defaultSocketPath: String { ProcessInfo.processInfo.environment["FANCTLD_SOCKET"] ?? "/var/run/fanctld.sock" }
    public let socketPath: String

    public init(socketPath: String = DaemonClient.defaultSocketPath) {
        self.socketPath = socketPath
    }

    /// Send a wire command string (e.g. "set 3500") and return the response body on OK,
    /// or throw FanCtlError on ERR, or throw DaemonClientError if the daemon is unreachable.
    public func send(_ command: String) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DaemonClientError.unavailable(notRunningMessage)
        }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        fillSunPath(&addr, socketPath)

        let connected = withUnsafePointer(to: &addr) { addrPtr in
            addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw DaemonClientError.unavailable(notRunningMessage)
        }

        let wireBytes = Array((command + "\n").utf8)
        let sent = wireBytes.withUnsafeBytes { buf in
            write(fd, buf.baseAddress!, buf.count)
        }
        guard sent > 0 else {
            throw DaemonClientError.unavailable("write to daemon socket failed")
        }

        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buffer, buffer.count - 1)
        guard n > 0 else {
            throw DaemonClientError.unavailable("no response from daemon")
        }

        let responseStr = String(bytes: buffer.prefix(n), encoding: .utf8) ?? ""
        let response = DaemonResponse.parse(responseStr)
        if response.ok { return response.body }
        throw FanCtlError.smc(response.body)
    }

    private var notRunningMessage: String {
        "fanctld is not running. Install with: sudo ./install_fanctld.sh"
    }
}

// Writes a null-terminated C string into sockaddr_un.sun_path (104 bytes on Darwin).
private func fillSunPath(_ addr: inout sockaddr_un, _ path: String) {
    let bytes = Array(path.utf8)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for i in 0..<min(bytes.count, buf.count - 1) {
            buf[i] = bytes[i]
        }
    }
}
