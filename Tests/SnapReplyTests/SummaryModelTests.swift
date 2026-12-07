import XCTest
@testable import SnapReply

final class SummaryModelTests: XCTestCase {
    private let keys = [SummaryModel.providerKey, SummaryModel.modelKey]
    private var saved: [String: Any] = [:]

    override func setUp() {
        for k in keys { if let v = UserDefaults.standard.object(forKey: k) { saved[k] = v }; UserDefaults.standard.removeObject(forKey: k) }
    }
    override func tearDown() {
        for k in keys { UserDefaults.standard.removeObject(forKey: k); if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) } }
    }

    func testFollowsChatUntilAModelIsChosen() {
        XCTAssertNil(SummaryModel.selection)
        XCTAssertEqual(SummaryModel.effective, ProviderSelection.current)
    }

    func testDedicatedChoiceIsUsedAndCanBeReset() {
        SummaryModel.set(ProviderSelection(provider: .openai, model: "gpt-5.4-mini"))
        XCTAssertEqual(SummaryModel.selection, ProviderSelection(provider: .openai, model: "gpt-5.4-mini"))
        XCTAssertEqual(SummaryModel.effective.model, "gpt-5.4-mini")
        SummaryModel.set(ProviderSelection(provider: .claude, model: "opus"))
        XCTAssertEqual(SummaryModel.effective.provider, .claude)
        SummaryModel.set(nil)
        XCTAssertNil(SummaryModel.selection)
    }
}
