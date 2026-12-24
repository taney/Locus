import XCTest
@testable import Locus

final class VPNModeFallbackTests: XCTestCase {
    func testBuiltInSucceedsWhenEntitledAndManagerLoads() {
        let result = VPNModeFallback.evaluate(
            preferred: .builtIn,
            entitlementPresent: true,
            managerLoadFailed: false,
            startFailed: false
        )
        XCTAssertEqual(result.effectiveMode, .builtIn)
        XCTAssertTrue(result.canUseBuiltIn)
        XCTAssertNil(result.message)
    }

    func testMissingEntitlementSurfacesFallbackMessage() {
        let result = VPNModeFallback.evaluate(
            preferred: .builtIn,
            entitlementPresent: false,
            managerLoadFailed: false,
            startFailed: false
        )
        XCTAssertFalse(result.canUseBuiltIn)
        XCTAssertEqual(result.message, VPNModeFallback.entitlementMissingMessage)
        XCTAssertTrue(VPNModeFallback.shouldOfferExternalSwitch(message: result.message))
    }

    func testManagerLoadFailureKeepsAppUsable() {
        let result = VPNModeFallback.evaluate(
            preferred: .builtIn,
            entitlementPresent: true,
            managerLoadFailed: true,
            startFailed: false
        )
        XCTAssertFalse(result.canUseBuiltIn)
        XCTAssertEqual(result.message, VPNModeFallback.managerFailedMessage)
    }

    func testExternalModeDoesNotRequireBuiltIn() {
        let result = VPNModeFallback.evaluate(
            preferred: .external,
            entitlementPresent: false,
            managerLoadFailed: true,
            startFailed: true
        )
        XCTAssertEqual(result.effectiveMode, .external)
        XCTAssertNil(result.message)
    }

    func testModePersists() {
        let defaults = UserDefaults(suiteName: "locus.tests.vpn")!
        defaults.removePersistentDomain(forName: "locus.tests.vpn")
        XCTAssertEqual(VPNModeFallback.storedMode(defaults: defaults), .builtIn)
        VPNModeFallback.setMode(.external, defaults: defaults)
        XCTAssertEqual(VPNModeFallback.storedMode(defaults: defaults), .external)
    }

    func testEntitlementErrorDetection() {
        XCTAssertTrue(VPNModeFallback.looksLikeMissingEntitlement("Missing entitlement packet-tunnel-provider"))
        XCTAssertTrue(VPNModeFallback.looksLikeMissingEntitlement("configuration is invalid"))
        XCTAssertFalse(VPNModeFallback.looksLikeMissingEntitlement("timed out"))
    }
}
