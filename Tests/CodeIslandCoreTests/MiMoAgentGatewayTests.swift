import XCTest
@testable import CodeIslandCore

final class MiMoAgentGatewayTests: XCTestCase {
    /// Trimmed live `POST /v1/contacts` body (2026-12-24).
    static let fixture = Data("""
    {"ok":true,"roles":[
      {"title":"codeisland","id":"ses_ffe5d5a55a1a5ffeEM5GfPZuAA","busy":true,"updatedAt":1798092857346},
      {"title":"学科SDK下载：未进入子应用显示小红点，进入后显示打钩标识","id":"ses_ffe5d596a3142ffedlTlLC4od3","busy":true,"updatedAt":1798092791925},
      {"title":"为什么工作区有 12 个修改","id":"ses_ffe5d5a4e1f17ffe5ZceD9SDvI","busy":false,"updatedAt":1798092433559}
    ]}
    """.utf8)

    func testParseContactsFixture() throws {
        let contacts = try MiMoAgentGateway.parseContacts(Self.fixture)
        XCTAssertEqual(contacts.count, 3)
        XCTAssertEqual(contacts[0].id, "ses_ffe5d5a55a1a5ffeEM5GfPZuAA")
        XCTAssertEqual(contacts[0].title, "codeisland")
        XCTAssertTrue(contacts[0].busy)
        XCTAssertEqual(contacts[0].updatedAt, 1_798_092_857_346)
        XCTAssertFalse(contacts[2].busy)
        XCTAssertEqual(contacts[2].title, "为什么工作区有 12 个修改")
    }

    func testBusyStoreIdsAndCardIds() throws {
        let contacts = try MiMoAgentGateway.parseContacts(Self.fixture)
        let busy = MiMoAgentGateway.busyStoreIds(from: contacts)
        XCTAssertEqual(busy, [
            "ses_ffe5d5a55a1a5ffeEM5GfPZuAA",
            "ses_ffe5d596a3142ffedlTlLC4od3",
        ])
        XCTAssertEqual(
            MiMoAgentGateway.cardId(forStoreId: "ses_abc"),
            "mimo-ses_abc"
        )
        XCTAssertEqual(
            MiMoAgentGateway.cardId(forStoreId: "mimo-ses_abc"),
            "mimo-ses_abc"
        )
    }

    func testParseRejectsNonOkBody() {
        XCTAssertThrowsError(try MiMoAgentGateway.parseContacts(Data(#"{"ok":false}"#.utf8)))
        XCTAssertThrowsError(try MiMoAgentGateway.parseContacts(Data("not-json".utf8)))
        XCTAssertThrowsError(try MiMoAgentGateway.parseContacts(Data(#"{"ok":true}"#.utf8)))
    }

    func testParseSkipsRowsWithoutId() throws {
        let body = Data(#"{"ok":true,"roles":[{"title":"x","busy":true},{"id":"ses_ok","busy":false}]}"#.utf8)
        let contacts = try MiMoAgentGateway.parseContacts(body)
        XCTAssertEqual(contacts.count, 1)
        XCTAssertEqual(contacts[0].id, "ses_ok")
        XCTAssertFalse(contacts[0].busy)
    }

    func testCredentialsLoadFromHome() throws {
        let home = NSTemporaryDirectory() + "mimo-gateway-cred-\(UUID().uuidString)"
        let dir = home + "/Library/Application Support/Xiaomi MiMo"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        let path = dir + "/agent-gateway.json"
        try Data(#"{"api":1,"port":56045,"token":"tok","pid":88398}"#.utf8).write(to: URL(fileURLWithPath: path))

        let cred = try XCTUnwrap(MiMoAgentGatewayCredentials.load(home: home))
        XCTAssertEqual(cred.api, 1)
        XCTAssertEqual(cred.port, 56045)
        XCTAssertEqual(cred.token, "tok")
        XCTAssertEqual(cred.pid, 88398)
        XCTAssertNil(MiMoAgentGatewayCredentials.load(home: home + "/missing"))
    }

    func testCredentialsRejectEmptyToken() throws {
        let home = NSTemporaryDirectory() + "mimo-gateway-cred-\(UUID().uuidString)"
        let dir = home + "/Library/Application Support/Xiaomi MiMo"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data(#"{"api":1,"port":1,"token":"","pid":1}"#.utf8)
            .write(to: URL(fileURLWithPath: dir + "/agent-gateway.json"))
        XCTAssertNil(MiMoAgentGatewayCredentials.load(home: home))
    }
}
