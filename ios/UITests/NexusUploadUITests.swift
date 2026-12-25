import XCTest

final class NexusUploadUITests: XCTestCase {
    private func runUpload(scene: String, file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        app.launchArguments = [scene]
        app.launch()
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.waitForExistence(timeout: 25), "webview missing", file: file, line: line)
        let done = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'STREAM_DONE'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 25), "stream done marker missing", file: file, line: line)
        var pick = app.buttons["选择文件"]
        if !pick.waitForExistence(timeout: 5) {
            pick = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label == '选择文件'")).firstMatch
        }
        XCTAssertTrue(pick.waitForExistence(timeout: 10), "upload button missing", file: file, line: line)
        pick.tap()
        let uploaded = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'UPLOADED:simulator-upload.txt'")).firstMatch
        XCTAssertTrue(uploaded.waitForExistence(timeout: 20), "upload result missing", file: file, line: line)
    }

    func testHermesShellSendStreamUpload() {
        runUpload(scene: "shell-hermes-e2e")
    }

    func testDSHShellSendStreamUpload() {
        runUpload(scene: "shell-dsh-e2e")
    }
}
