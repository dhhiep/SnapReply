import XCTest
@testable import SnapReply

final class ModelCatalogTests: XCTestCase {
    func testFiltersToChatModelsAndHidesDatedSnapshots() {
        let ids = ["gpt-4.1", "gpt-4.1-2025-04-14", "gpt-4.1-mini", "text-embedding-3-small", "whisper-1",
                   "gpt-4o-audio-preview", "gpt-4o-realtime-preview", "dall-e-3", "gpt-image-1",
                   "o3", "omni-moderation-latest", "gpt-4o-mini-tts", "gpt-4o-2024-08-06"]
        let out = ModelCatalog.chatModels(from: ids)
        XCTAssertEqual(out, ["gpt-4.1", "gpt-4.1-mini", "gpt-4o-2024-08-06", "o3"])
    }

    func testEmptyInput() {
        XCTAssertTrue(ModelCatalog.chatModels(from: []).isEmpty)
    }
}
