import Foundation
@preconcurrency import FanCtlCore

// Production transport: wraps DaemonClient, performs socket I/O off-main-thread
// via a serial DispatchQueue. Each call is independent (DaemonClient opens a
// new socket per send). The queue serializes concurrent callers.
public final class DaemonTransport: FanTransport {
    private let client: DaemonClient
    private let queue = DispatchQueue(label: "fanctl.daemon-transport", qos: .userInitiated)

    public init(socketPath: String = DaemonClient.defaultSocketPath) {
        self.client = DaemonClient(socketPath: socketPath)
    }

    public var socketPath: String { client.socketPath }

    public func send(_ request: DaemonRequest) async throws -> String {
        let wireString = request.wireString
        // Capture client reference for use on background queue. DaemonClient opens
        // a fresh socket per send() and has no shared mutable state between calls.
        let client = self.client
        return try await withCheckedThrowingContinuation { continuation in
            self.queue.async {
                do {
                    let result = try client.send(wireString)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
