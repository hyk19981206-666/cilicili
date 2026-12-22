import UIKit
import XCTest

@testable import bili

final class HapticsSettingsTests: XCTestCase {
    private typealias Strength = HapticFeedbackStrength

    func testStorageDefaultsRoundTripAndInvalidValues() throws {
        let suite = "HapticsSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(Strength.read(from: defaults), .clear)
        XCTAssertEqual(Strength.allCases.map(\.rawValue), ["off", "soft", "clear", "strong"])
        for strength in Strength.allCases {
            strength.save(to: defaults)
            XCTAssertEqual(defaults.string(forKey: Strength.storageKey), strength.rawValue)
            XCTAssertEqual(Strength.read(from: defaults), strength)
        }
        defaults.set("unknown", forKey: Strength.storageKey)
        XCTAssertEqual(Strength.read(from: defaults), .clear)
        defaults.set(42, forKey: Strength.storageKey)
        XCTAssertEqual(Strength.read(from: defaults), .clear)
    }

    func testOffSuppressesEveryEvent() {
        for event in Strength.Event.allCases {
            XCTAssertEqual(Strength.off.output(for: event), .silent)
        }
    }

    func testImpactAndSelectionOutputs() {
        XCTAssertEqual(Strength.soft.output(for: .light), .impact(.light, 0.65))
        XCTAssertEqual(Strength.soft.output(for: .medium), .impact(.medium, 0.75))
        XCTAssertEqual(Strength.soft.output(for: .selection), .selection)

        XCTAssertEqual(Strength.clear.output(for: .light), .impact(.medium, 0.72))
        XCTAssertEqual(Strength.clear.output(for: .medium), .impact(.heavy, 0.82))
        XCTAssertEqual(Strength.clear.output(for: .selection), .impact(.light, 0.85))

        XCTAssertEqual(Strength.strong.output(for: .light), .impact(.rigid, 0.95))
        XCTAssertEqual(Strength.strong.output(for: .medium), .impact(.heavy, 1.0))
        XCTAssertEqual(Strength.strong.output(for: .selection), .impact(.medium, 0.90))
    }

    func testEnabledStrengthsKeepNativeNotifications() {
        for strength in Strength.allCases where strength != .off {
            XCTAssertEqual(strength.output(for: .success), .notification(.success))
            XCTAssertEqual(strength.output(for: .warning), .notification(.warning))
            XCTAssertEqual(strength.output(for: .error), .notification(.error))
        }
    }
}
