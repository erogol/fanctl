import Foundation
import FanCtlCore

// Transport abstraction — the model only depends on this protocol.
// Production impl uses DaemonClient; fixture impl returns canned data.
public protocol FanTransport {
    func send(_ request: DaemonRequest) async throws -> String
}

// Thrown when a request exceeds the 2-second timeout.
public struct TransportTimeoutError: Error, LocalizedError {
    public var errorDescription: String? { "Request timed out after 2 seconds" }
    public init() {}
}
