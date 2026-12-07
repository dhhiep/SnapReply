import XCTest
@testable import SnapReply

final class CancellationTests: XCTestCase {
    func testCancellationsAreNotShownAsErrors() {
        XCTAssertTrue(MeetingsController.isCancellation(CancellationError()))
        XCTAssertTrue(MeetingsController.isCancellation(URLError(.cancelled)))
        XCTAssertTrue(MeetingsController.isCancellation(LLMError.network("cancelled")))
        XCTAssertFalse(MeetingsController.isCancellation(URLError(.timedOut)))
        XCTAssertFalse(MeetingsController.isCancellation(LLMError.noKey))
    }
}
