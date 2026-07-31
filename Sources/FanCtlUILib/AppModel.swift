import Foundation
import Combine
@preconcurrency import FanCtlCore

@MainActor
public final class AppModel: ObservableObject {
    // MARK: - Published state

    @Published public var fanStatus: ParsedFanStatus?
    @Published public var sensorStatus: ParsedSensorStatus?
    /// Non-nil when the last status fetch returned a parse error.
    @Published public var statusParseError: String?
    /// Non-nil when the sensors fetch returned a parse error (fan controls remain available).
    @Published public var sensorParseError: String?
    /// Non-nil when we cannot reach the daemon at all.
    @Published public var connectionError: String?
    /// The command currently in flight; controls that would conflict are disabled.
    @Published public var pendingCommand: DaemonRequest?
    /// Error from the most recent command (cleared on next command attempt).
    @Published public var commandError: String?
    /// Updated every second by a background timer to drive age labels.
    @Published public var now: Date

    // MARK: - Configuration

    public let transport: any FanTransport
    public let socketPath: String
    public let settings: AppSettings

    // MARK: - Private

    private let clock: () -> Date
    private var pollTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var backoffIndex = 0
    private static let backoffIntervals: [TimeInterval] = [2, 4, 8, 16, 30]

    // MARK: - Init

    public init(
        transport: any FanTransport,
        socketPath: String = DaemonClient.defaultSocketPath,
        settings: AppSettings = AppSettings(),
        clock: @escaping () -> Date = { Date() }
    ) {
        self.transport = transport
        self.socketPath = socketPath
        self.settings = settings
        self.clock = clock
        self.now = clock()
    }

    // MARK: - Computed state

    public var connectionState: ConnectionState {
        guard let ts = fanStatus?.timestamp else {
            if let err = connectionError { return .disconnected(err) }
            return .connecting
        }
        let age = now.timeIntervalSince(ts)
        let freshThreshold = settings.refreshInterval * 2
        if age <= freshThreshold { return .connected }
        if age <= 30 { return .stale }
        return .disconnected(connectionError ?? "No data for \(Int(age))s")
    }

    /// True when user-initiated writes should be accepted.
    public var isWritable: Bool {
        guard case .connected = connectionState else { return false }
        return pendingCommand == nil && fanStatus?.hasFans == true
    }

    /// True when sensors are unavailable — profile commands should be disabled.
    public var sensorsUnavailable: Bool {
        if let s = sensorStatus { return s.readings.isEmpty }
        return sensorParseError != nil
    }

    /// Age of status data for display (nil if never fetched).
    public var statusAge: TimeInterval? {
        fanStatus.map { now.timeIntervalSince($0.timestamp) }
    }

    // MARK: - Lifecycle

    public func start() {
        startTimer()
        startPolling()
    }

    public func stop() {
        pollTask?.cancel()
        timerTask?.cancel()
    }

    // MARK: - Polling

    public func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor in
            await self.pollLoop()
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            if pendingCommand != nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }

            let hadError = connectionError != nil && fanStatus == nil
            await fetchAll()

            let interval: TimeInterval
            let nowHasError = connectionError != nil && fanStatus == nil
            if nowHasError {
                interval = Self.backoffIntervals[min(backoffIndex, Self.backoffIntervals.count - 1)]
                if hadError { backoffIndex = min(backoffIndex + 1, Self.backoffIntervals.count - 1) }
            } else {
                backoffIndex = 0
                interval = settings.refreshInterval
            }

            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        }
    }

    // MARK: - Fetch

    public func fetchAll() async {
        await fetchStatus()
        await fetchSensors()
    }

    private func fetchStatus() async {
        do {
            let body = try await sendWithTimeout(.status)
            switch StatusParser.parse(body, at: clock()) {
            case .success(let s):
                fanStatus = s
                statusParseError = nil
                connectionError = nil
            case .failure(let err):
                statusParseError = err.description
            }
        } catch {
            let msg = describe(error)
            connectionError = msg
            statusParseError = nil
        }
    }

    private func fetchSensors() async {
        do {
            let body = try await sendWithTimeout(.sensors)
            switch SensorsParser.parse(body, at: clock()) {
            case .success(let s):
                sensorStatus = s
                sensorParseError = nil
            case .failure(let err):
                sensorParseError = err.description
                sensorStatus = nil
            }
        } catch {
            sensorParseError = describe(error)
            sensorStatus = nil
        }
    }

    // MARK: - Commands

    /// Send a write command. Cancels the poll loop for its duration, then restarts it.
    /// Closing/quitting the UI while pendingCommand is nil performs no daemon write.
    public func sendCommand(_ request: DaemonRequest) async {
        guard isWritable else { return }
        pollTask?.cancel()

        pendingCommand = request
        commandError = nil

        do {
            _ = try await sendWithTimeout(request)
        } catch {
            commandError = describe(error)
            pendingCommand = nil
            await fetchAll()
            startPolling()
            return
        }

        // Verify by fetching authoritative state.
        await fetchAll()

        if let status = fanStatus, !verifyCommand(request, status: status) {
            commandError = verificationMessage(request, status: status)
        }

        pendingCommand = nil
        startPolling()
    }

    public func retry() {
        connectionError = nil
        backoffIndex = 0
        startPolling()
    }

    // MARK: - Timer

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor in
            while !Task.isCancelled {
                self.now = self.clock()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Helpers

    /// Wraps transport.send with a 2-second timeout. Both the send and timeout
    /// race; the loser is cancelled automatically by the task group.
    private func sendWithTimeout(_ request: DaemonRequest) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await self.transport.send(request) }
            group.addTask {
                try await Task.sleep(nanoseconds: 2_000_000_000)
                throw TransportTimeoutError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func verifyCommand(_ request: DaemonRequest, status: ParsedFanStatus) -> Bool {
        switch request {
        case .auto:
            return status.controlMode.isAutomatic
        case .max:
            // We can't definitively confirm max without per-fan maxRPM comparison from
            // the same status that reports manual mode; accept manual mode as sufficient.
            return status.fans.allSatisfy { $0.manualMode }
        case .set(let rpm):
            return status.fans.allSatisfy { $0.manualMode && $0.targetRPM == rpm }
        case .profile(let p):
            return status.activeProfile == p
        case .status, .sensors:
            return true
        }
    }

    private func verificationMessage(_ request: DaemonRequest, status: ParsedFanStatus) -> String {
        switch request {
        case .auto: return "Expected automatic mode but daemon reports: \(status.controlMode.displayName)"
        case .max: return "Maximum command sent but fans may not be in manual mode"
        case .set(let rpm): return "Expected all fans at \(rpm) RPM but daemon reports: \(status.controlMode.displayName)"
        case .profile(let p): return "Expected \(p.rawValue) profile but daemon reports: \(status.controlMode.displayName)"
        case .status, .sensors: return ""
        }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case let e as DaemonClientError: return e.description
        case let e as FixtureError: return e.errorDescription ?? e.localizedDescription
        case is TransportTimeoutError: return "Request timed out"
        default: return error.localizedDescription
        }
    }
}
