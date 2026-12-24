import XCTest
@testable import Locus

final class CellularConnectMachineTests: XCTestCase {
    func testDefaultShortcutURL() {
        let url = CellularConnectMachine.shortcutRunURL(name: CellularConnectMachine.defaultShortcutName)
        XCTAssertEqual(url?.scheme, "shortcuts")
        XCTAssertEqual(url?.host, "run-shortcut")
        XCTAssertEqual(
            URLComponents(url: url!, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name == "name" })?
                .value,
            "Locus Cellular Connect"
        )
    }

    func testCustomShortcutNameIsEncoded() {
        let url = CellularConnectMachine.shortcutRunURL(name: "Blink Cellular")
        XCTAssertTrue(url?.absoluteString.contains("Blink") == true)
        XCTAssertEqual(
            URLComponents(url: url!, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first?
                .value,
            "Blink Cellular"
        )
    }

    func testConnectDeepLink() {
        XCTAssertTrue(CellularConnectMachine.isConnectURL(URL(string: "locus://connect")!))
        XCTAssertTrue(CellularConnectMachine.isConnectURL(URL(string: "locus://connect/")!))
        XCTAssertFalse(CellularConnectMachine.isConnectURL(URL(string: "locus://pair")!))
        XCTAssertFalse(CellularConnectMachine.isConnectURL(URL(string: "https://connect")!))
    }

    func testBuiltInFlowArmsAfterVPNThenHandshakesOnReturn() {
        var machine = CellularConnectMachine()
        machine.begin(startBuiltInVPN: true, hasPendingTeleport: true)
        XCTAssertEqual(machine.phase, .startingVPN)
        XCTAssertTrue(machine.pendingTeleport)

        machine.vpnReady()
        XCTAssertEqual(machine.phase, .armed)
        XCTAssertTrue(machine.isArmed)

        XCTAssertTrue(machine.handleReturnToApp())
        XCTAssertEqual(machine.phase, .handshaking)

        machine.handshakeSucceeded()
        XCTAssertEqual(machine.phase, .succeeded)
        XCTAssertFalse(machine.pendingTeleport)
    }

    func testConnectURLStartsHandshakeWhenArmed() {
        var machine = CellularConnectMachine()
        machine.begin(startBuiltInVPN: false, hasPendingTeleport: false)
        XCTAssertEqual(machine.phase, .armed)

        XCTAssertTrue(machine.handleConnectURL(URL(string: "locus://connect")!))
        XCTAssertEqual(machine.phase, .handshaking)
    }

    func testVPNFailureDoesNotArm() {
        var machine = CellularConnectMachine()
        machine.begin(startBuiltInVPN: true, hasPendingTeleport: false)
        machine.vpnFailed("missing entitlement")
        XCTAssertEqual(machine.phase, .failed("missing entitlement"))
        XCTAssertFalse(machine.handleReturnToApp())
    }

    func testShortcutNamePersists() {
        let defaults = UserDefaults(suiteName: "locus.tests.cellular")!
        defaults.removePersistentDomain(forName: "locus.tests.cellular")
        CellularConnectMachine.setShortcutName("  Night Blink  ", defaults: defaults)
        XCTAssertEqual(CellularConnectMachine.storedShortcutName(defaults: defaults), "Night Blink")
        CellularConnectMachine.setShortcutName("   ", defaults: defaults)
        XCTAssertEqual(CellularConnectMachine.storedShortcutName(defaults: defaults), CellularConnectMachine.defaultShortcutName)
    }
}
