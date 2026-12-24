import XCTest
@testable import CodeIslandCore

final class MiMoQuotaTests: XCTestCase {
    /// Live payloads from `mimo.mi.com` (2026-12-24), trimmed.
    static let balance = """
    {"code":0,"message":"","data":{"balance":"0.19","frozenBalance":"0.00","currency":"CNY","overdraftLimit":"0.00","remainingOverdraftLimit":"0.00","giftBalance":"0.19","cashBalance":"0.00","newUserGiftReceived":true}}
    """.data(using: .utf8)!

    static let usage = """
    {"code":0,"message":"","data":{"monthUsage":{"percent":0.0786,"items":[{"name":"month_total_token","used":864326008,"limit":11000000000,"percent":0.0786}]},"usage":{"percent":0.08,"items":[{"name":"plan_total_token","used":864326008,"limit":11000000000,"percent":0.08},{"name":"compensation_total_token","used":0,"limit":0,"percent":0}]}}}
    """.data(using: .utf8)!

    static let detail = """
    {"code":0,"message":"","data":{"planCode":"standard","planName":"Standard","currentPeriodEnd":"2027-01-22 23:59:59","expired":false,"enableAutoRenew":false,"hasAutoRenewSubscribed":true,"clawEnabled":false,"clawPeriodEnd":null,"clawPurchased":false}}
    """.data(using: .utf8)!

    func testParsesLivePayloads() throws {
        let snap = try MiMoQuotaSnapshot.parse(
            balance: Self.balance,
            usage: Self.usage,
            detail: Self.detail,
            fetchedAt: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(snap.balance, 0.19, accuracy: 0.001)
        XCTAssertEqual(snap.giftBalance, 0.19, accuracy: 0.001)
        XCTAssertEqual(snap.cashBalance, 0, accuracy: 0.001)
        XCTAssertEqual(snap.currency, "CNY")
        // used/limit is exact; the API's percent field is rounded to a whole
        // percent (0.08). Both windows share used/limit in this fixture.
        XCTAssertEqual(snap.monthPercent, 7.86, accuracy: 0.01)
        XCTAssertEqual(snap.planPercent, 7.86, accuracy: 0.01)
        XCTAssertEqual(snap.monthUsed, 864_326_008, accuracy: 1)
        XCTAssertEqual(snap.monthLimit, 11_000_000_000, accuracy: 1)
        XCTAssertEqual(snap.planName, "Standard")
        XCTAssertNotNil(snap.planPeriodEnd)
    }

    func testMoneyAndSummary() throws {
        let snap = try MiMoQuotaSnapshot.parse(
            balance: Self.balance, usage: Self.usage, detail: Self.detail
        )
        XCTAssertEqual(snap.moneyText(), "¥0.19")
        // Token Plan percents keep two decimals, computed from used/limit.
        XCTAssertEqual(MiMoQuotaSnapshot.percentText(snap.planPercent), "7.86%")
        XCTAssertEqual(MiMoQuotaSnapshot.percentText(snap.monthPercent), "7.86%")
        let line = snap.summaryLine(l10nMonth: "本月")
        XCTAssertTrue(line.contains("¥0.19"))
        XCTAssertTrue(line.contains("Standard 7.86%"))
        XCTAssertTrue(line.contains("本月 7.86%"))
    }

    func testPercent100AcceptsHundredScale() throws {
        // No used/limit here — the percent field is the only source, and it
        // may already be 0…100.
        let usage = """
        {"monthUsage":{"percent":42},
         "usage":{"percent":55}}
        """.data(using: .utf8)!
        let snap = try MiMoQuotaSnapshot.parse(
            balance: Data(#"{"balance":"1.00","currency":"CNY"}"#.utf8),
            usage: usage,
            detail: nil
        )
        XCTAssertEqual(snap.monthPercent, 42, accuracy: 0.01)
        XCTAssertEqual(snap.planPercent, 55, accuracy: 0.01)
    }

    func testUsedLimitBeatsRoundedPercentField() throws {
        // The API rounds `percent` to a whole percent; used/limit keeps the
        // real share (10.88%, not 11%).
        let usage = """
        {"monthUsage":{"percent":0.11,"items":[{"used":1088,"limit":10000,"percent":0.11}]},
         "usage":{"percent":0.11,"items":[{"used":1088,"limit":10000,"percent":0.11}]}}
        """.data(using: .utf8)!
        let snap = try MiMoQuotaSnapshot.parse(
            balance: Data(#"{"balance":"0"}"#.utf8),
            usage: usage,
            detail: nil
        )
        XCTAssertEqual(snap.monthPercent, 10.88, accuracy: 0.001)
        XCTAssertEqual(snap.planPercent, 10.88, accuracy: 0.001)
        XCTAssertEqual(MiMoQuotaSnapshot.percentText(snap.planPercent), "10.88%")
    }

    func testUsedRatioFallbackWhenNoPercent() throws {
        let usage = """
        {"monthUsage":{"items":[{"used":25,"limit":50}]},
         "usage":{"items":[{"used":10,"limit":100}]}}
        """.data(using: .utf8)!
        let snap = try MiMoQuotaSnapshot.parse(
            balance: Data(#"{"balance":"0"}"#.utf8),
            usage: usage,
            detail: nil
        )
        XCTAssertEqual(snap.monthPercent, 50, accuracy: 0.01)
        XCTAssertEqual(snap.planPercent, 10, accuracy: 0.01)
    }

    func testParseRejectsGarbage() {
        XCTAssertThrowsError(try MiMoQuotaSnapshot.parse(
            balance: Data("nope".utf8),
            usage: Data("{}".utf8),
            detail: nil
        ))
    }

    // MARK: cookie jar

    func testSetCookieSplitKeepsExpiresCommas() {
        let parts = MiMoQuotaClient.CookieJar.splitSetCookie(
            "a=1; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, b=2; Path=/"
        )
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts[0].hasPrefix("a=1"))
        XCTAssertTrue(parts[1].trimmingCharacters(in: .whitespaces).hasPrefix("b=2"))
    }

    func testCookieJarSkipsEmptyClearCookies() {
        let jar = MiMoQuotaClient.CookieJar()
        jar.seed(MiMoQuotaCredentials(passToken: "p", userId: "u", cUserId: "c"))
        // Empty Set-Cookie must not wipe the account cookies (MiMoBal rule).
        let response = HTTPURLResponse(
            url: URL(string: "https://mimo.mi.com/")!,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Set-Cookie": "userId=; Max-Age=0"]
        )!
        jar.merge(response: response)
        XCTAssertTrue(jar.header().contains("userId=u"))
        XCTAssertTrue(jar.header().contains("passToken=p"))
    }

    func testLoginURLComesFrom401Body() throws {
        let body = #"{"code":401,"loginUrl":"https://account.xiaomi.com/pass/serviceLogin?sid=x"}"#.data(using: .utf8)!
        let url = try MiMoQuotaClient.loginURL(from: body)
        XCTAssertEqual(url.host, "account.xiaomi.com")
        XCTAssertThrowsError(try MiMoQuotaClient.loginURL(from: Data(#"{"code":401}"#.utf8)))
    }
}
