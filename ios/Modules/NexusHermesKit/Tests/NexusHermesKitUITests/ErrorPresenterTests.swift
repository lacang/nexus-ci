import XCTest
import NexusHermesKit
@testable import NexusHermesKitUI

final class ErrorPresenterTests: XCTestCase {
    func testErrorKeysAreStable() {
        XCTAssertEqual(HermesErrorPresenter.key(for: NexusHermesError.timeout), "error.timeout")
        XCTAssertEqual(HermesErrorPresenter.key(for: NexusHermesError.notConnected), "error.notConnected")
        XCTAssertEqual(HermesErrorPresenter.key(for: NexusHermesError.unauthorized(nil)), "error.auth.expired")
        XCTAssertEqual(HermesErrorPresenter.key(for: NexusHermesError.server(status: 503, message: nil)), "error.server.unavailable")
    }

    func testUnknownErrorFallsBack() {
        struct Synthetic: Error {}
        XCTAssertEqual(HermesErrorPresenter.key(for: Synthetic()), "error.generic")
    }
}
