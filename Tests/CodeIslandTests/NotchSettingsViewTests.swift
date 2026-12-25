import XCTest
@testable import CodeIsland

/// Notch-embedded settings: the page enum drives the tab bar, and the
/// section views bind the same keys the (removed) window used.
final class NotchSettingsViewTests: XCTestCase {
    func testSettingsPageHasTenTabs() {
        XCTAssertEqual(SettingsPage.allCases.count, 10)
        XCTAssertEqual(SettingsPage.allCases.first, .general)
        XCTAssertEqual(SettingsPage.allCases.last, .about)
    }

    func testTabKeysMatchL10n() {
        // Every tab label must resolve in English (fallback would return the key).
        for page in SettingsPage.allCases {
            let label = L10n.strings["en"]?[page.tabKey]
            XCTAssertNotNil(label, "missing en L10n for \(page.tabKey)")
            XCTAssertNotEqual(label, page.tabKey, "en L10n for \(page.tabKey) is the raw key")
        }
    }

    func testTabKeysMatchIcons() {
        for page in SettingsPage.allCases {
            XCTAssertFalse(page.icon.isEmpty, "no icon for \(page.rawValue)")
        }
    }
}
