import XCTest

final class NexusAppSmokeTests:XCTestCase {
    override func setUp() { super.setUp();continueAfterFailure=false }

    private func launchFixture()->XCUIApplication {
        let app=XCUIApplication()
        app.launchArguments += ["--nexus-ui-fixture","-nexus.serverURL","https://nexus-ui-fixture.invalid/nexus","-nexus.startupDestination","home","-nexus.biometric","NO"]
        app.launch()
        let login=app.buttons["login.submit"]
        if login.waitForExistence(timeout:8) {
            let password=app.secureTextFields["login.password"]
            XCTAssertTrue(password.waitForExistence(timeout:5))
            password.tap();password.typeText("simulator-fixture-only")
            login.tap()
        }
        XCTAssertTrue(app.buttons["dock.terminal"].waitForExistence(timeout:20),"Actual app shell must follow fixture login")
        return app
    }
    private func element(_ app:XCUIApplication,_ id:String)->XCUIElement {
        app.descendants(matching:.any).matching(identifier:id).firstMatch
    }
    private func tap(_ app:XCUIApplication,_ id:String,file:StaticString=#filePath,line:UInt=#line) {
        let target=element(app,id)
        XCTAssertTrue(target.waitForExistence(timeout:15),"Missing \(id)",file:file,line:line)
        target.tap()
    }
    func testNativeAgentEntryFiltersAndTranscript() {
        let app=launchFixture()
        tap(app,"dock.terminal")
        XCTAssertTrue(app.buttons["workbench.web"].waitForExistence(timeout:10))
        tap(app,"workbench.filter.hermes")
        XCTAssertTrue(element(app,"workbench.row.hermes.fixture-hermes").waitForExistence(timeout:15))
        XCTAssertFalse(element(app,"workbench.row.dsh.fixture-dsh").exists)
        tap(app,"workbench.row.hermes.fixture-hermes")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "模拟器 hermes 回执")).firstMatch.waitForExistence(timeout:15))
        XCTAssertTrue(element(app,"workbench.detail.text").exists)
        tap(app,"workbench.return")
        tap(app,"workbench.filter.dsh")
        XCTAssertTrue(element(app,"workbench.row.dsh.fixture-dsh").waitForExistence(timeout:15))
        XCTAssertFalse(element(app,"workbench.row.hermes.fixture-hermes").exists)
        tap(app,"dock.house")
        XCTAssertTrue(app.buttons["home.history"].waitForExistence(timeout:10))
        tap(app,"dock.sparkles")
        XCTAssertTrue(app.buttons["chat.drawer"].waitForExistence(timeout:10))
        tap(app,"dock.circle.grid.2x2.fill")
        XCTAssertTrue(element(app,"hub.root").waitForExistence(timeout:10))
    }
    func testDraftAcrossNativeWorkspaceNavigationWithoutSending() {
        let app=launchFixture()
        tap(app,"dock.terminal")
        tap(app,"workbench.filter.hermes")
        tap(app,"workbench.row.hermes.fixture-hermes")
        let editor=element(app,"workbench.detail.text")
        XCTAssertTrue(editor.waitForExistence(timeout:10))
        editor.tap();editor.typeText("unsent simulator draft")
        if app.keyboards.firstMatch.exists {
            let scroll=element(app,"workbench.transcript")
            XCTAssertTrue(scroll.exists)
            scroll.swipeDown()
            let hidden=NSPredicate(format:"exists == false")
            let wait=XCTNSPredicateExpectation(predicate:hidden,object:app.keyboards.firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[wait],timeout:8),.completed,"Native transcript must dismiss the software keyboard")
        }
        tap(app,"workbench.return")
        tap(app,"workbench.filter.dsh")
        tap(app,"workbench.filter.hermes")
        tap(app,"workbench.row.hermes.fixture-hermes")
        let recovered=element(app,"workbench.detail.text")
        XCTAssertTrue(recovered.waitForExistence(timeout:10))
        XCTAssertTrue(String(describing:recovered.value ?? "").contains("unsent simulator draft"),"Unsent draft remains bound to its original session")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "模拟器已收到新消息")).firstMatch.exists,"A view transition must not send the draft")
    }
    func testCreateAndContinueViaRealComposer() {
        let app=launchFixture()
        tap(app,"dock.terminal")
        tap(app,"workbench.filter.hermes")
        let input=element(app,"workbench.new.text")
        XCTAssertTrue(input.waitForExistence(timeout:10))
        input.tap();input.typeText("fixture new task")
        tap(app,"workbench.new.send")
        XCTAssertTrue(element(app,"workbench.detail.text").waitForExistence(timeout:20))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "模拟器已收到新消息")).firstMatch.waitForExistence(timeout:25))
        tap(app,"workbench.return")
        XCTAssertTrue(element(app,"workbench.row.hermes.fixture-created-hermes").waitForExistence(timeout:15))
    }
}
