import XCTest
@testable import SnapReply

final class ModelPricingTests: XCTestCase {
    func testLabelShowsInputAndOutputPerMillion() {
        XCTAssertEqual(ModelPricing.label("gpt-5.4-mini"), "gpt-5.4-mini  ·  $0.75 / $4.50")
        XCTAssertEqual(ModelPricing.label("gpt-6.2-sol"), "gpt-6.2-sol  ·  $2 / $10")
        XCTAssertEqual(ModelPricing.label("gpt-6-luna"), "gpt-6-luna  ·  $0.10 / $0.50")
    }

    func testDeprecatedModelsAreMarkedAndUnknownOnesStayPlain() {
        XCTAssertTrue(ModelPricing.label("gpt-4.1-mini").hasSuffix("⚠︎"))
        XCTAssertEqual(ModelPricing.label("some-new-model"), "some-new-model")
    }

    func testDatedSnapshotUsesTheAliasPrice() {
        XCTAssertEqual(ModelPricing.price(for: "gpt-4.1-2025-04-14"), ModelPricing.price(for: "gpt-4.1"))
        XCTAssertNil(ModelPricing.price(for: "gpt-live-1"))
    }

    func testMoneyFormatting() {
        XCTAssertEqual(ModelPricing.money(0.025), "$0.025")
        XCTAssertEqual(ModelPricing.money(1.25), "$1.25")
        XCTAssertEqual(ModelPricing.money(30), "$30")
    }
}
