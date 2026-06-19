import XCTest
@testable import FanCtlCore

final class FakeSMCBackend: SMCBackend {
    var values: [String: Int]
    var writes: [String] = []
    var failingWrites: Set<String> = []

    init(values: [String: Int]) { self.values = values }

    func readInt(_ key: String) throws -> Int {
        guard let value = values[key] else { throw FanCtlError.smc("missing key \(key)") }
        return value
    }

    func writeInt(_ key: String, _ value: Int) throws {
        if failingWrites.contains(key) { throw FanCtlError.smc("write failed \(key)") }
        writes.append("\(key)=\(value)")
        values[key] = value
    }
}

final class FanCtlTests: XCTestCase {
    func testCommandParsing() throws {
        XCTAssertEqual(try CommandParser.parse([]), .help)
        XCTAssertEqual(try CommandParser.parse(["status"]), .status)
        XCTAssertEqual(try CommandParser.parse(["set", "3500"]), .set(3500))
        XCTAssertEqual(try CommandParser.parse(["auto"]), .auto)
        XCTAssertEqual(try CommandParser.parse(["max"]), .max)
        XCTAssertEqual(try CommandParser.parse(["profile", "quiet"]), .profile(.quiet))
        XCTAssertThrowsError(try CommandParser.parse(["set", "nope"]))
        XCTAssertThrowsError(try CommandParser.parse(["profile", "loud"]))
        XCTAssertThrowsError(try CommandParser.parse(["status", "extra"]))
    }

    func testStatusReadsAllFans() throws {
        let fake = twoFanBackend()
        let fans = try FanController(backend: fake, sleep: { _ in }).status()
        XCTAssertEqual(fans, [
            FanInfo(index: 0, actualRPM: 2100, targetRPM: 2200, minRPM: 1200, maxRPM: 6200, manualMode: false),
            FanInfo(index: 1, actualRPM: 2300, targetRPM: 2400, minRPM: 1300, maxRPM: 6300, manualMode: true),
        ])
    }

    func testRejectsOutOfRangeBeforeWritingAnything() throws {
        let fake = twoFanBackend()
        XCTAssertThrowsError(try FanController(backend: fake, sleep: { _ in }).setAll(rpm: 1000)) { error in
            XCTAssertEqual(error as? FanCtlError, .rpmOutOfRange(rpm: 1000, min: 1200, max: 6200, fan: 0))
        }
        XCTAssertTrue(fake.writes.isEmpty)
    }

    func testSetAllValidatesThenWritesManualModeAndTargets() throws {
        let fake = twoFanBackend()
        try FanController(backend: fake, sleep: { _ in }).setAll(rpm: 3500)
        XCTAssertEqual(fake.writes, [
            "Ftst=1", "F0Md=1", "F0Tg=3500",
            "Ftst=1", "F1Md=1", "F1Tg=3500",
        ])
    }

    func testManualModeFallsBackToFtstAndLowercaseMode() throws {
        let fake = twoFanBackend()
        fake.failingWrites = ["F0Md", "F1Md"]
        try FanController(backend: fake, sleep: { _ in }).setAll(rpm: 3500)
        XCTAssertTrue(fake.writes.contains("Ftst=1"))
        XCTAssertTrue(fake.writes.contains("F0md=1"))
        XCTAssertTrue(fake.writes.contains("F1md=1"))
        XCTAssertTrue(fake.writes.contains("F0Tg=3500"))
        XCTAssertTrue(fake.writes.contains("F1Tg=3500"))
    }

    func testMaxSetsEachFanToOwnMaximum() throws {
        let fake = twoFanBackend()
        try FanController(backend: fake, sleep: { _ in }).setMax()
        XCTAssertTrue(fake.writes.contains("F0Tg=6200"))
        XCTAssertTrue(fake.writes.contains("F1Tg=6300"))
    }

    func testProfilesMapToExpectedRangeFraction() throws {
        let fake = twoFanBackend()
        let controller = FanController(backend: fake, sleep: { _ in })
        let fans = try controller.status()
        XCTAssertEqual(controller.targetRPM(for: .quiet, fan: fans[0]), 2950)
        XCTAssertEqual(controller.targetRPM(for: .balanced, fan: fans[0]), 3950)
        XCTAssertEqual(controller.targetRPM(for: .cool, fan: fans[0]), 4950)
        try controller.setProfile(.balanced)
        XCTAssertTrue(fake.writes.contains("F0Tg=3950"))
        XCTAssertTrue(fake.writes.contains("F1Tg=4050"))
    }

    func testAutoBestEffortResetsFansAndForceTest() throws {
        let fake = twoFanBackend()
        try FanController(backend: fake, sleep: { _ in }).autoAll()
        XCTAssertEqual(fake.writes, ["F0Md=0", "F1Md=0", "Ftst=0"])
    }

    func testRunnerOutput() throws {
        let output = try CommandRunner(controller: FanController(backend: twoFanBackend(), sleep: { _ in })).run(.status)
        XCTAssertTrue(output.contains("Fan 0: 2100 RPM"))
        XCTAssertTrue(output.contains("mode auto"))
        XCTAssertTrue(output.contains("mode manual"))
    }

    private func twoFanBackend() -> FakeSMCBackend {
        FakeSMCBackend(values: [
            "FNum": 2,
            "F0Ac": 2100, "F0Tg": 2200, "F0Mn": 1200, "F0Mx": 6200, "F0Md": 0,
            "F1Ac": 2300, "F1Tg": 2400, "F1Mn": 1300, "F1Mx": 6300, "F1Md": 1,
        ])
    }
}