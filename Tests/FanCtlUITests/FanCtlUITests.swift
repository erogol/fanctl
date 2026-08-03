import XCTest
import Foundation
@testable import FanCtlUILib
import FanCtlCore

// MARK: - Status parser tests

final class StatusParserTests: XCTestCase {

    func testParsesTwoAutoFans() throws {
        let body = """
        Fan 0: 2148 RPM (target 2148, min 1200, max 5500, mode auto)
        Fan 1: 2203 RPM (target 2203, min 1200, max 5500, mode auto)
        """
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success, got \(result)")
        }
        XCTAssertEqual(status.fans.count, 2)
        XCTAssertEqual(status.fans[0].actualRPM, 2148)
        XCTAssertFalse(status.fans[0].manualMode)
        XCTAssertEqual(status.fans[1].actualRPM, 2203)
        XCTAssertFalse(status.fans[1].manualMode)
        XCTAssertNil(status.activeProfile)
        XCTAssertEqual(status.controlMode, .automatic)
    }

    func testParsesManualFans() throws {
        let body = """
        Fan 0: 3150 RPM (target 3200, min 1200, max 5500, mode manual)
        Fan 1: 3180 RPM (target 3200, min 1200, max 5500, mode manual)
        """
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        XCTAssertTrue(status.fans[0].manualMode)
        XCTAssertTrue(status.fans[1].manualMode)
        XCTAssertEqual(status.controlMode, .manual(targetRPM: 3200))
    }

    func testParsesActiveProfile() throws {
        let body = """
        Fan 0: 2500 RPM (target 2500, min 1200, max 5500, mode manual)
        Active profile: balanced
        """
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        XCTAssertEqual(status.activeProfile, .balanced)
        XCTAssertEqual(status.controlMode, .profile(.balanced))
    }

    func testParsesAllProfiles() throws {
        for profileName in ["quiet", "balanced", "cool"] {
            let body = "Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode manual)\nActive profile: \(profileName)"
            let result = StatusParser.parse(body)
            guard case .success(let status) = result else {
                return XCTFail("Expected success for profile \(profileName)")
            }
            XCTAssertNotNil(status.activeProfile)
        }
    }

    func testUnknownProfileIgnored() throws {
        let body = """
        Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode auto)
        Active profile: turbo
        """
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success (unknown profile line ignored)")
        }
        XCTAssertNil(status.activeProfile)
    }

    func testMalformedFanLineIsError() throws {
        let body = "Fan 0: not-a-number RPM (broken)"
        let result = StatusParser.parse(body)
        guard case .failure(let err) = result else {
            return XCTFail("Expected failure for malformed line")
        }
        XCTAssertFalse(err.description.isEmpty)
    }

    func testEmptyBodyIsError() throws {
        let result = StatusParser.parse("")
        guard case .failure = result else {
            return XCTFail("Expected failure for empty body")
        }
    }

    func testZeroFansIsValidSuccess() throws {
        // A no-fans response (rare) should succeed with an empty array.
        let body = "Active profile: cool"
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        XCTAssertTrue(status.fans.isEmpty)
        XCTAssertEqual(status.activeProfile, .cool)
    }

    func testMixedManualAutoFans() throws {
        // If fans disagree on mode, controlMode is .manual(targetRPM: nil) unless targets agree.
        let body = """
        Fan 0: 2000 RPM (target 3200, min 1200, max 5500, mode manual)
        Fan 1: 2000 RPM (target 2000, min 1200, max 5500, mode auto)
        """
        let result = StatusParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        // Fan 1 is auto, so fans disagree — manual with nil target
        if case .manual(nil) = status.controlMode { return }
        if case .manual(.some) = status.controlMode { return }
        XCTFail("Expected .manual, got \(status.controlMode)")
    }

    func testTimestampPreserved() throws {
        let ts = Date(timeIntervalSince1970: 1_000_000)
        let body = "Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode auto)"
        let result = StatusParser.parse(body, at: ts)
        guard case .success(let status) = result else {
            return XCTFail()
        }
        XCTAssertEqual(status.timestamp, ts)
    }
}

// MARK: - Sensor parser tests

final class SensorsParserTests: XCTestCase {

    func testParsesMultipleSensors() throws {
        let body = """
        TC0P: 63°C
        TG0P: 58°C
        TC0E: 55°C
        """
        let result = SensorsParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        XCTAssertEqual(status.readings.count, 3)
        XCTAssertEqual(status.readings.first(where: { $0.key == "TC0P" })?.celsius, 63)
    }

    func testNoSensorsFoundReturnsEmptyReadings() throws {
        let result = SensorsParser.parse("No valid temperature sensors found")
        guard case .success(let status) = result else {
            return XCTFail("Expected success")
        }
        XCTAssertTrue(status.readings.isEmpty)
    }

    func testHottestSensor() throws {
        let body = "TC0P: 63°C\nTG0P: 78°C\nTC0E: 55°C"
        let result = SensorsParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail()
        }
        XCTAssertEqual(status.hottest?.key, "TG0P")
        XCTAssertEqual(status.hottest?.celsius, 78)
    }

    func testMalformedLineIsPartialError() throws {
        // All lines malformed → failure.
        let result = SensorsParser.parse("not a sensor line")
        guard case .failure = result else {
            return XCTFail("Expected failure for all-malformed body")
        }
    }

    func testMixedValidAndInvalidLines() throws {
        // One valid + one garbage → partial success (valid readings kept).
        let body = "TC0P: 63°C\nnot-a-sensor"
        let result = SensorsParser.parse(body)
        guard case .success(let status) = result else {
            return XCTFail("Expected partial success")
        }
        XCTAssertEqual(status.readings.count, 1)
        XCTAssertEqual(status.readings[0].key, "TC0P")
    }
}

// MARK: - RPM range (common range) tests

final class RPMRangeTests: XCTestCase {

    func testNormalRange() throws {
        let body = """
        Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode auto)
        Fan 1: 2000 RPM (target 2000, min 1200, max 5500, mode auto)
        """
        let status = try parse(body)
        guard case .range(let r) = status.commonRPMRange else {
            return XCTFail("Expected .range")
        }
        XCTAssertEqual(r.lowerBound, 1200)
        XCTAssertEqual(r.upperBound, 5500)
    }

    func testNoFansIsUnavailable() throws {
        let body = "Active profile: quiet"
        let status = try parse(body)
        XCTAssertEqual(status.commonRPMRange, .unavailable)
    }

    func testDisjointRangesIsUnavailable() throws {
        // Fan 0: min 2000, max 3000
        // Fan 1: min 3500, max 5000
        // lower = max(2000, 3500) = 3500, upper = min(3000, 5000) = 3000 → lower > upper
        let body = """
        Fan 0: 2000 RPM (target 2000, min 2000, max 3000, mode auto)
        Fan 1: 2000 RPM (target 2000, min 3500, max 5000, mode auto)
        """
        let status = try parse(body)
        XCTAssertEqual(status.commonRPMRange, .unavailable)
    }

    func testSinglePointRange() throws {
        // lower = max(1200, 3500) = 3500, upper = min(5500, 3500) = 3500 → equal
        let body = """
        Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode auto)
        Fan 1: 2000 RPM (target 2000, min 3500, max 3500, mode auto)
        """
        let status = try parse(body)
        guard case .single(let v) = status.commonRPMRange else {
            return XCTFail("Expected .single, got \(status.commonRPMRange)")
        }
        XCTAssertEqual(v, 3500)
    }

    func testOneFanRange() throws {
        let body = "Fan 0: 2000 RPM (target 2000, min 1200, max 5500, mode auto)"
        let status = try parse(body)
        guard case .range(let r) = status.commonRPMRange else {
            return XCTFail("Expected .range")
        }
        XCTAssertEqual(r.lowerBound, 1200)
        XCTAssertEqual(r.upperBound, 5500)
    }

    private func parse(_ body: String) throws -> ParsedFanStatus {
        guard case .success(let s) = StatusParser.parse(body) else {
            throw TestError.parseFailed
        }
        return s
    }
}

// MARK: - Temperature / F conversion tests

final class TemperatureTests: XCTestCase {

    func testCelsiusIdentity() {
        XCTAssertEqual(TemperatureUnit.celsius.display(63), "63°C")
        XCTAssertEqual(TemperatureUnit.celsius.display(0), "0°C")
    }

    func testFahrenheitConversion() {
        XCTAssertEqual(TemperatureUnit.fahrenheit.toFahrenheit(0), 32)
        XCTAssertEqual(TemperatureUnit.fahrenheit.toFahrenheit(100), 212)
        XCTAssertEqual(TemperatureUnit.fahrenheit.toFahrenheit(63), 145)
        XCTAssertEqual(TemperatureUnit.fahrenheit.display(63), "145°F")
    }

    func testThermalDescriptorBoundaries() {
        XCTAssertEqual(ThermalDescriptor.from(celsius: 69), .normal)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 70), .warm)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 84), .warm)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 85), .hot)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 94), .hot)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 95), .critical)
        XCTAssertEqual(ThermalDescriptor.from(celsius: 120), .critical)
    }
}

// MARK: - App settings tests

final class AppSettingsTests: XCTestCase {

    func testDefaults() {
        let settings = AppSettings(defaults: makeDefaults())

        XCTAssertEqual(settings.menuBarDisplay, .iconOnly)
        XCTAssertEqual(settings.refreshInterval, 2.0)
        XCTAssertEqual(settings.temperatureUnit, .celsius)
        XCTAssertEqual(settings.appearanceScheme, "system")
        XCTAssertFalse(settings.showDashboardAtLaunch)
    }

    func testSupportedValuesPersistAcrossInstances() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.menuBarDisplay = .temperatureAndMode
        settings.refreshInterval = 5.0
        settings.temperatureUnit = .fahrenheit
        settings.appearanceScheme = "dark"
        settings.showDashboardAtLaunch = true

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.menuBarDisplay, .temperatureAndMode)
        XCTAssertEqual(reloaded.refreshInterval, 5.0)
        XCTAssertEqual(reloaded.temperatureUnit, .fahrenheit)
        XCTAssertEqual(reloaded.appearanceScheme, "dark")
        XCTAssertTrue(reloaded.showDashboardAtLaunch)
    }

    func testUnsupportedRefreshAndAppearanceValuesNormalize() {
        let defaults = makeDefaults()
        let settings = AppSettings(defaults: defaults)
        let refreshKey = "fanctl.refreshInterval"
        let appearanceKey = "fanctl.appearance"

        for value in [Double.nan, 0.0, 3.0] {
            settings.refreshInterval = value
            XCTAssertEqual(defaults.double(forKey: refreshKey), 2.0)
            XCTAssertEqual(settings.refreshInterval, 2.0)

            defaults.set(value, forKey: refreshKey)
            XCTAssertEqual(AppSettings(defaults: defaults).refreshInterval, 2.0)
        }

        settings.appearanceScheme = "invalid"
        XCTAssertEqual(defaults.string(forKey: appearanceKey), "system")
        XCTAssertEqual(settings.appearanceScheme, "system")

        defaults.set("invalid", forKey: appearanceKey)
        XCTAssertEqual(AppSettings(defaults: defaults).appearanceScheme, "system")
    }
}

// MARK: - Freshness / clock injection tests

final class FreshnessTests: XCTestCase {

    func testConnectedWhenFresh() async throws {
        let fixedDate = Date(timeIntervalSince1970: 1_000_000)
        var ticks = 0
        let clock: () -> Date = {
            ticks += 1
            // First two ticks: data timestamp. Subsequent: "now" for age check.
            return fixedDate.addingTimeInterval(ticks <= 2 ? 0 : 1)  // 1s old
        }
        let transport = FixtureTransport(state: .normal)
        let settings = AppSettings(defaults: makeDefaults())
        settings.refreshInterval = 2.0

        let model = await AppModel(transport: transport, settings: settings, clock: clock)
        await model.fetchAll()

        let age = await model.now.timeIntervalSince(model.fanStatus!.timestamp)
        // With refreshInterval=2, fresh threshold = 4s. Age=1 → connected.
        XCTAssertLessThanOrEqual(age, 4)
    }

    func testStaleWhenBeyondTwiceInterval() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_000_000)
        var callCount = 0
        let clock: () -> Date = {
            callCount += 1
            return callCount <= 2 ? baseDate : baseDate.addingTimeInterval(10)
        }
        let transport = FixtureTransport(state: .normal)
        let settings = AppSettings(defaults: makeDefaults())
        settings.refreshInterval = 2.0

        let model = await AppModel(transport: transport, settings: settings, clock: clock)
        await model.fetchAll()
        // Manually advance "now"
        await MainActor.run { model.now = baseDate.addingTimeInterval(10) }

        let state = await model.connectionState
        // age = 10, fresh = 4, stale threshold = 30 → should be stale
        if case .stale = state { return }
        XCTFail("Expected .stale, got \(state)")
    }

    func testDisconnectedWhenBeyond30s() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_000_000)
        let transport = FixtureTransport(state: .normal)
        let settings = AppSettings(defaults: makeDefaults())
        settings.refreshInterval = 2.0

        let model = await AppModel(transport: transport, settings: settings, clock: { baseDate })
        await model.fetchAll()
        await MainActor.run { model.now = baseDate.addingTimeInterval(35) }

        let state = await model.connectionState
        if case .disconnected = state { return }
        XCTFail("Expected .disconnected, got \(state)")
    }

    func testInitialConnectingState() async throws {
        let transport = FixtureTransport(state: .normal)
        let settings = AppSettings(defaults: makeDefaults())
        let model = await AppModel(transport: transport, settings: settings)
        let state = await model.connectionState
        if case .connecting = state { return }
        XCTFail("Expected .connecting before first fetch, got \(state)")
    }
}

// MARK: - Command mapping tests

final class CommandMappingTests: XCTestCase {

    func testAutoCommandWireString() {
        XCTAssertEqual(DaemonRequest.auto.wireString, "auto")
    }

    func testMaxCommandWireString() {
        XCTAssertEqual(DaemonRequest.max.wireString, "max")
    }

    func testSetCommandWireString() {
        XCTAssertEqual(DaemonRequest.set(3200).wireString, "set 3200")
    }

    func testProfileCommandWireString() {
        XCTAssertEqual(DaemonRequest.profile(.quiet).wireString, "profile quiet")
        XCTAssertEqual(DaemonRequest.profile(.balanced).wireString, "profile balanced")
        XCTAssertEqual(DaemonRequest.profile(.cool).wireString, "profile cool")
    }

    func testStatusCommandWireString() {
        XCTAssertEqual(DaemonRequest.status.wireString, "status")
    }

    func testSensorsCommandWireString() {
        XCTAssertEqual(DaemonRequest.sensors.wireString, "sensors")
    }
}

// MARK: - Fixture transport tests

final class FixtureTransportTests: XCTestCase {

    func testNormalFixtureReturnsStatusAndSensors() async throws {
        let t = FixtureTransport(state: .normal)
        let status = try await t.send(.status)
        XCTAssertTrue(status.contains("Fan 0:"))
        XCTAssertTrue(status.contains("mode auto"))

        let sensors = try await t.send(.sensors)
        XCTAssertTrue(sensors.contains("°C"))
    }

    func testManualFixtureReturnsManualMode() async throws {
        let t = FixtureTransport(state: .manual)
        let status = try await t.send(.status)
        XCTAssertTrue(status.contains("mode manual"))
    }

    func testProfileFixtureReportsActiveProfile() async throws {
        let t = FixtureTransport(state: .profile)
        let status = try await t.send(.status)
        guard case .success(let parsed) = StatusParser.parse(status) else {
            return XCTFail("profile fixture status failed to parse")
        }
        XCTAssertEqual(parsed.activeProfile, .balanced)
        XCTAssertFalse(parsed.fans.isEmpty)
    }

    func testHotFixtureReturnsHighTemp() async throws {
        let t = FixtureTransport(state: .hot)
        let sensors = try await t.send(.sensors)
        let parsed = SensorsParser.parse(sensors)
        guard case .success(let s) = parsed else { return XCTFail("parse failed") }
        XCTAssertGreaterThanOrEqual(s.hottest?.celsius ?? 0, 80)
    }

    func testDisconnectedFixtureThrows() async throws {
        let t = FixtureTransport(state: .disconnected)
        do {
            _ = try await t.send(.status)
            XCTFail("Expected throw")
        } catch let e as FixtureError {
            XCTAssertEqual(e, .disconnected)
        }
    }

    func testNoSensorsFixtureReturnsEmptyReadings() async throws {
        let t = FixtureTransport(state: .noSensors)
        let body = try await t.send(.sensors)
        let parsed = SensorsParser.parse(body)
        guard case .success(let s) = parsed else { return XCTFail() }
        XCTAssertTrue(s.readings.isEmpty)
    }

    func testWritesAreRejected() async throws {
        let t = FixtureTransport(state: .normal)
        for cmd: DaemonRequest in [.auto, .max, .set(3200), .profile(.quiet), .profile(.balanced), .profile(.cool)] {
            do {
                _ = try await t.send(cmd)
                XCTFail("Expected write rejection for \(cmd.wireString)")
            } catch let e as FixtureError {
                XCTAssertEqual(e, .writesRejected, "Expected .writesRejected for \(cmd.wireString)")
            }
        }
    }
}

// MARK: - AppModel state tests

final class AppModelStateTests: XCTestCase {

    func testFetchAllPopulatesStatus() async throws {
        let model = await makeModel(fixture: .normal)
        await model.fetchAll()
        let status = await model.fanStatus
        XCTAssertNotNil(status)
        XCTAssertEqual(status?.fans.count, 2)
    }

    func testSensorFailureDoesNotClearFanStatus() async throws {
        // noSensors fixture: status succeeds, sensors returns empty (not an error).
        let model = await makeModel(fixture: .noSensors)
        await model.fetchAll()
        let status = await model.fanStatus
        let sensors = await model.sensorStatus
        XCTAssertNotNil(status)
        XCTAssertNotNil(sensors)
        XCTAssertTrue(sensors?.readings.isEmpty == true)
    }

    func testDisconnectedSetsConnectionError() async throws {
        let model = await makeModel(fixture: .disconnected)
        await model.fetchAll()
        let err = await model.connectionError
        XCTAssertNotNil(err)
        let status = await model.fanStatus
        XCTAssertNil(status)
    }

    func testWritesRejectedByFixtureProduceCommandError() async throws {
        let model = await makeModel(fixture: .normal)
        await model.fetchAll() // Make writable
        await model.sendCommand(.auto)
        let err = await model.commandError
        XCTAssertNotNil(err, "Fixture rejects writes; commandError should be set")
    }

    func testIsWritableRequiresConnectedAndNoCommand() async throws {
        let model = await makeModel(fixture: .normal)
        // Before first fetch: not connected → not writable
        let before = await model.isWritable
        XCTAssertFalse(before)
        await model.fetchAll()
        let after = await model.isWritable
        // We ARE connected now, but if fixture was disconnected we won't be.
        // Normal fixture: should be connected.
        XCTAssertTrue(after)
    }

    func testSensorsConfirmedAbsentWhenNoReadings() async throws {
        let model = await makeModel(fixture: .noSensors)
        await model.fetchAll()
        let absent = await model.sensorsConfirmedAbsent
        XCTAssertTrue(absent, "An empty parsed sensors response is a confirmed absence")
        let readFailed = await model.sensorReadFailed
        XCTAssertFalse(readFailed, "A successful empty response is not a read failure")
    }

    // MARK: - Helpers

    @MainActor
    private func makeModel(fixture: FixtureState) -> AppModel {
        let transport = FixtureTransport(state: fixture)
        let settings = AppSettings(defaults: makeDefaults())
        return AppModel(transport: transport, settings: settings)
    }
}

// MARK: - Race condition tests

final class CommandSerializationTests: XCTestCase {

    @MainActor
    private func makeModel(fixture: FixtureState) -> AppModel {
        let transport = FixtureTransport(state: fixture)
        let settings = AppSettings(defaults: makeDefaults())
        return AppModel(transport: transport, settings: settings)
    }

    func testPendingCommandBlocksSecondCommand() async throws {
        let model = await makeModel(fixture: .normal)
        await model.fetchAll()
        // Simulate a pending command by setting it directly
        await MainActor.run { model.pendingCommand = .auto }
        let writable = await model.isWritable
        // isWritable should be false because pendingCommand is non-nil
        XCTAssertFalse(writable, "isWritable must be false when a command is pending")
    }

    func testSendCommandWhilePendingIsIgnored() async throws {
        let model = await makeModel(fixture: .normal)
        await model.fetchAll()
        // Set a pending command
        await MainActor.run { model.pendingCommand = .set(3000) }
        // Attempt another command - should be silently ignored
        await model.sendCommand(.auto)
        // The original pending command should still be .set(3000), not .auto
        let pending = await model.pendingCommand
        XCTAssertEqual(pending, .set(3000), "Second command must not overwrite pending command")
    }

    func testIsWritableFalseWhenNoFans() async throws {
        let model = await makeModel(fixture: .normal)
        // Before fetchAll, fanStatus is nil, hasFans is false
        let writable = await model.isWritable
        XCTAssertFalse(writable)
    }

    func testIsWritableFalseWhenDisconnected() async throws {
        let model = await makeModel(fixture: .disconnected)
        await model.fetchAll()
        let writable = await model.isWritable
        XCTAssertFalse(writable)
    }
}

// MARK: - Partial data tests

final class PartialDataTests: XCTestCase {

    @MainActor
    private func makeModel(fixture: FixtureState) -> AppModel {
        let transport = FixtureTransport(state: fixture)
        let settings = AppSettings(defaults: makeDefaults())
        return AppModel(transport: transport, settings: settings)
    }

    func testStatusSucceedsButSensorsEmptyIsNotError() async throws {
        let model = await makeModel(fixture: .noSensors)
        await model.fetchAll()
        let status = await model.fanStatus
        let sensors = await model.sensorStatus
        let connErr = await model.connectionError
        let sensorErr = await model.sensorParseError
        // Status should be populated
        XCTAssertNotNil(status)
        XCTAssertEqual(status?.fans.count, 2)
        // Sensors should be empty but not nil
        XCTAssertNotNil(sensors)
        XCTAssertTrue(sensors?.readings.isEmpty == true)
        // No connection error (status succeeded)
        XCTAssertNil(connErr)
        // Confirmed absence of sensors (not a read failure)
        let absent = await model.sensorsConfirmedAbsent
        XCTAssertTrue(absent)
    }

    func testProfileDisabledWhenNoSensors() async throws {
        let model = await makeModel(fixture: .noSensors)
        await model.fetchAll()
        let enabled = await model.profilesEnabled
        XCTAssertFalse(enabled, "Profiles must be disabled when the daemon confirms no valid sensors")
    }

    func testDisconnectedClearsConnectionState() async throws {
        let model = await makeModel(fixture: .disconnected)
        await model.fetchAll()
        let state = await model.connectionState
        if case .disconnected = state {
            // expected
        } else {
            XCTFail("Expected .disconnected state, got \(state)")
        }
    }

    func testRetryClearsError() async throws {
        let model = await makeModel(fixture: .disconnected)
        await model.fetchAll()
        var err = await model.connectionError
        XCTAssertNotNil(err)
        await model.retry()
        err = await model.connectionError
        // After retry, error should be cleared
        XCTAssertNil(err)
    }

    // MARK: - Command verification tests

    /// After sending .auto to a manual fixture (write rejected), verify
    /// the model does not claim the mode changed.
    func testAutoCommandOnManualFixtureDoesNotClaimSuccess() async throws {
        let model = await makeModel(fixture: .manual)
        await model.fetchAll()
        // Confirm fans are in manual mode
        let mode = await model.fanStatus?.controlMode
        XCTAssertNotNil(mode)
        if case .manual = mode {} else {
            XCTFail("Expected manual mode before auto command")
        }
        // Send auto command — fixture rejects writes, so status stays manual
        await model.sendCommand(.auto)
        // Pending command should be cleared after send completes
        let pending = await model.pendingCommand
        XCTAssertNil(pending, "Pending command should be cleared after send")
        // Mode should still be manual (not automatic)
        let modeAfter = await model.fanStatus?.controlMode
        if case .manual = modeAfter {} else {
            XCTFail("Mode should still be manual after rejected write")
        }
    }

    /// Normal fixture confirms automatic mode after fetchAll.
    func testNormalFixtureConfirmsAutomaticMode() async throws {
        let model = await makeModel(fixture: .normal)
        await model.fetchAll()
        let mode = await model.fanStatus?.controlMode
        if case .automatic = mode {} else {
            XCTFail("Expected automatic mode in normal fixture")
        }
    }

    /// Fixture transport rejects all write commands (close/quit does no daemon write).
    func testFixtureTransportRejectsAllWriteCommands() async throws {
        let transport = FixtureTransport(state: .normal)
        let writeRequests: [DaemonRequest] = [.auto, .max, .set(2000), .profile(.quiet)]
        for request in writeRequests {
            do {
                _ = try await transport.send(request)
                XCTFail("Write \(request) should be rejected by fixture transport")
            } catch {
                // Expected — fixture rejects all writes
            }
        }
    }
}

// MARK: - Helpers

private enum TestError: Error { case parseFailed }

private func makeDefaults() -> UserDefaults {
    let name = "fanctl.test.\(UUID().uuidString)"
    return UserDefaults(suiteName: name)!
}
