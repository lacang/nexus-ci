import XCTest

final class NexusAppSmokeTests:XCTestCase {
    override func setUp() { super.setUp();continueAfterFailure=false }

    private func launchFixture(reduceMotion:Bool=false)->XCUIApplication {
        let app=XCUIApplication()
        app.launchArguments += ["--nexus-ui-fixture","-nexus.serverURL","https://nexus-ui-fixture.invalid/nexus","-nexus.startupDestination","home","-nexus.biometric","NO"]
        if reduceMotion {app.launchArguments += ["-nexus.reduceMotion","YES"]}
        app.launch()
        let login=app.buttons["login.submit"]
        if login.waitForExistence(timeout:8) {
            let password=app.secureTextFields["login.password"]
            XCTAssertTrue(password.waitForExistence(timeout:5))
            password.tap();password.typeText("simulator-fixture-only")
            login.tap()
        }
        XCTAssertTrue(app.buttons["dock.terminal"].waitForExistence(timeout:90),"Actual app shell must follow fixture login")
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
        let copy=app.buttons["复制消息"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout:10))
        copy.tap()
        let toast=element(app,"clipboard.toast")
        XCTAssertTrue(toast.waitForExistence(timeout:6),"Clipboard write must show the real confirmation")
        XCTAssertEqual(toast.label,"已复制")
        attachScreen(app,"audit-copy-confirmation")
        let gone=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:toast)
        XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:12),.completed,"Copy confirmation should dismiss automatically")
        tap(app,"workbench.return")
        XCTAssertTrue(app.buttons["workbench.web"].waitForExistence(timeout:10),"Back must return to the workbench list")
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
        XCTAssertTrue(app.buttons["workbench.web"].waitForExistence(timeout:10),"Back must return to list after creating")
        XCTAssertTrue(element(app,"workbench.row.hermes.fixture-created-hermes").waitForExistence(timeout:15))
    }
    private func openHubTool(_ app:XCUIApplication,_ id:String,_ label:String) {
        if !element(app,"hub.root").exists { tap(app,"dock.circle.grid.2x2.fill") }
        XCTAssertTrue(element(app,"hub.root").waitForExistence(timeout:10))
        let direct=app.buttons[id],fallback=app.buttons.matching(NSPredicate(format:"label CONTAINS %@",label)).firstMatch
        let hub=app.scrollViews["hub.root"].firstMatch
        // The hub can exist during the tab animation before its cards have
        // stable hit points. Wait for a tappable button, not just existence.
        func tryTap(_ timeout:TimeInterval)->Bool {
            let predicate=NSPredicate { _,_ in
                (direct.exists && direct.isHittable) || (fallback.exists && fallback.isHittable)
            }
            let expectation=XCTNSPredicateExpectation(predicate:predicate,object:nil)
            guard XCTWaiter.wait(for:[expectation],timeout:timeout) == .completed else{return false}
            if direct.exists && direct.isHittable{direct.tap();return true}
            if fallback.exists && fallback.isHittable{fallback.tap();return true}
            return false
        }
        if tryTap(8){return}
        // Recover both scroll directions: a restored scroll offset must
        // not cause the test to skip a card above the visible viewport.
        for _ in 0..<3 {
            if hub.exists && hub.isHittable{hub.swipeDown()}else{app.swipeDown()}
            if tryTap(3){return}
        }
        for _ in 0..<8 {
            if hub.exists && hub.isHittable{hub.swipeUp()}else{app.swipeUp()}
            if tryTap(3){return}
        }
        attachScreen(app,"hub-action-unreachable")
        XCTFail("Hub action not reachable: "+label)
    }
    private func attachScreen(_ app:XCUIApplication,_ name:String) {
        let capture=XCTAttachment(screenshot:app.screenshot());capture.name=name;capture.lifetime = .keepAlways
        add(capture)
    }
    func testHubSearchAndImageComposer() {
        let app=launchFixture()
        tap(app,"dock.circle.grid.2x2.fill")
        let search=app.textFields["hub.search"]
        XCTAssertTrue(search.waitForExistence(timeout:10))
        search.tap();search.typeText("HealthKit")
        XCTAssertTrue(element(app,"hub.health").waitForExistence(timeout:10))
        XCTAssertFalse(element(app,"hub.tool.images").exists)
        app.buttons["清空搜索"].tap()
        let keyboardHidden=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[keyboardHidden],timeout:15),.completed,"Clearing search must dismiss the keyboard")
        XCTAssertTrue(element(app,"hub.tool.images").waitForExistence(timeout:15),"Clearing search must restore image creation")
        openHubTool(app,"hub.tool.images","图像工坊")
        let prompt=element(app,"image.composer.prompt")
        XCTAssertTrue(prompt.waitForExistence(timeout:15))
        prompt.tap();prompt.typeText("Audit image prompt")
        XCTAssertTrue(String(describing:prompt.value ?? "").contains("Audit image prompt"))
        attachScreen(app,"audit-image-composer")
        // Deliberately no paid image generation or actual provider call.
    }
    func testHealthLocalControlsWithoutSharing() {
        let app=launchFixture()
        openHubTool(app,"hub.health","健康")
        XCTAssertTrue(app.navigationBars["健康"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["先连接睡眠"].exists,"Fresh simulator must not imply health authorization")
        XCTAssertTrue(app.buttons["浏览全部健康类别"].exists)
        app.buttons["浏览全部健康类别"].tap()
        tap(app,"health.category.睡眠")
        XCTAssertTrue(element(app,"health.range").waitForExistence(timeout:15))
        let month=app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "30")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout:10));month.tap()
        XCTAssertTrue(element(app,"health.endDate").exists)
        XCTAssertTrue(month.isSelected,"30-day range must actually be selected")
        attachScreen(app,"audit-health-local")
        // Do not grant real Apple authorization or upload health records.
    }
    func testSkillAndConnectorStoreRoutes() {
        let app=launchFixture()
        openHubTool(app,"hub.tool.skills","技能商店")
        tap(app,"skills.market.mySkills")
        XCTAssertTrue(app.navigationBars["我的技能"].waitForExistence(timeout:12))
        attachScreen(app,"audit-my-skills")
        app.terminate()
        let fresh=launchFixture()
        openHubTool(fresh,"hub.tool.connectors","连接器商店")
        XCTAssertTrue(fresh.staticTexts["连接器目录暂不可用"].waitForExistence(timeout:15))
        attachScreen(fresh,"audit-connector-unavailable")
        // A missing fixture endpoint must remain visibly unavailable.
        tap(fresh,"connector.market.open")
        XCTAssertTrue(fresh.staticTexts["公开连接器目录"].waitForExistence(timeout:15))
        XCTAssertTrue(element(fresh,"connector.market.search").waitForExistence(timeout:10))
        attachScreen(fresh,"audit-connector-market-unavailable")
        fresh.buttons["返回连接器管理"].tap()
        fresh.buttons["搜索连接器"].tap()
        XCTAssertTrue(fresh.textFields["搜索连接器"].waitForExistence(timeout:8))
    }
    func testSchedulesProjectsAndDevicesNavigation() {
        var app=launchFixture()
        openHubTool(app,"hub.tool.schedules","定时任务")
        XCTAssertTrue(app.navigationBars["定时任务"].waitForExistence(timeout:15))
        attachScreen(app,"audit-schedules")
        app.terminate();app=launchFixture()
        openHubTool(app,"hub.projects","工程")
        XCTAssertTrue(app.navigationBars["工程"].waitForExistence(timeout:15))
        attachScreen(app,"audit-projects")
        app.terminate();app=launchFixture()
        openHubTool(app,"hub.tool.devices","设备")
        XCTAssertTrue(app.navigationBars["设备"].waitForExistence(timeout:15))
        attachScreen(app,"audit-devices")
        tap(app,"device.catalog.server")
        tap(app,"device.capability.index")
        XCTAssertTrue(app.navigationBars["能力索引"].waitForExistence(timeout:12))
        XCTAssertTrue(element(app,"capability.index.row.model:fixture").waitForExistence(timeout:15))
        XCTAssertTrue(app.staticTexts["已配置 · 未实测"].firstMatch.exists,"Configuration must not appear verified")
        attachScreen(app,"audit-capability-index")
        app.navigationBars["能力索引"].buttons.firstMatch.tap()
        tap(app,"device.server.operator")
        XCTAssertTrue(app.navigationBars["服务器统一执行器"].waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts["服务器执行器未获确认授权"].waitForExistence(timeout:12),"Fixture must not claim root or Docker")
        attachScreen(app,"audit-operator-unverified")
    }
    func testDotToolTimelineCollapsesAndExpands() {
        let app=launchFixture(reduceMotion:true)
        tap(app,"dock.sparkles")
        let composer=element(app,"composer.text")
        XCTAssertTrue(composer.waitForExistence(timeout:15))
        composer.tap();composer.typeText("audit tool timeline")
        tap(app,"composer.send")
        let live=app.buttons.matching(NSPredicate(format:"identifier == %@ OR label == %@", "chat.toolTrace.row.0","正在读取文件")).firstMatch
        XCTAssertTrue(live.waitForExistence(timeout:35),"A real streamed fixture tool action must appear in the feed")
        XCTAssertEqual(live.label,"正在读取文件")
        attachScreen(app,"audit-live-tool-timeline")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "模拟器工具记录已完成")).firstMatch.waitForExistence(timeout:100))
        let completed=element(app,"provider.reply.receipt")
        XCTAssertTrue(completed.waitForExistence(timeout:35),"Completed turn must keep one collapsed receipt")
        XCTAssertFalse(element(app,"provider.toolTrace.row.0").exists,"Finished details must be collapsed by default")
        XCTAssertFalse(app.staticTexts["已完成：读取文件"].exists)
        completed.tap()
        let first=app.descendants(matching:.any).matching(NSPredicate(format:"identifier == %@ OR label == %@", "provider.toolTrace.row.0","已完成：读取文件")).firstMatch
        let second=app.descendants(matching:.any).matching(NSPredicate(format:"identifier == %@ OR label == %@", "provider.toolTrace.row.1","已完成：联网搜索")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout:25),"Tap must reveal actual observed tool phases")
        XCTAssertEqual(first.label,"已完成：读取文件")
        XCTAssertTrue(second.waitForExistence(timeout:20))
        XCTAssertEqual(second.label,"已完成：联网搜索")
        attachScreen(app,"audit-expanded-tool-timeline")
    }

    func testDotBusyRejectionRetainsDraft() {
        let app=launchFixture(reduceMotion:true)
        tap(app,"dock.sparkles")
        let composer=element(app,"composer.text")
        XCTAssertTrue(composer.waitForExistence(timeout:15))
        composer.tap();composer.typeText("audit busy rejection")
        tap(app,"composer.send")
        let retained=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@", "audit busy rejection"),object:composer)
        XCTAssertEqual(XCTWaiter.wait(for:[retained],timeout:35),.completed,"Explicit server busy rejection must restore the original input")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "上一轮仍在运行")).firstMatch.waitForExistence(timeout:8))
        attachScreen(app,"audit-busy-retained-draft")
    }

    func testDotFollowUpQueuesThenSends() {
        let app=launchFixture(reduceMotion:true)
        tap(app,"dock.sparkles")
        let composer=element(app,"composer.text")
        XCTAssertTrue(composer.waitForExistence(timeout:15))
        composer.tap();composer.typeText("audit queue first")
        tap(app,"composer.send")
        XCTAssertTrue(element(app,"composer.stop").waitForExistence(timeout:10))
        composer.tap();composer.typeText("audit queue second")
        tap(app,"composer.queue")
        XCTAssertTrue(element(app,"composer.queue.notice").waitForExistence(timeout:6))
        XCTAssertTrue(String(describing:composer.value ?? "").contains("audit queue second"),"Keep the queued content in its draft until dispatch")
        attachScreen(app,"audit-queued-follow-up")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@", "模拟器排队消息已收到")).firstMatch.waitForExistence(timeout:120))
        attachScreen(app,"audit-queued-follow-up-completed")
    }

    func testOrdinaryChatComposerAndModelPicker() {
        let app=launchFixture()
        tap(app,"dock.house")
        let composer=element(app,"composer.text")
        XCTAssertTrue(composer.waitForExistence(timeout:15))
        composer.tap();composer.typeText("Unsent audit draft")
        XCTAssertTrue(String(describing:composer.value ?? "").contains("Unsent audit draft"))
        tap(app,"composer.attach")
        XCTAssertTrue(app.buttons["照片"].waitForExistence(timeout:8))
        XCTAssertTrue(app.buttons["文件"].exists)
        XCTAssertTrue(app.buttons["技能"].exists)
        XCTAssertTrue(app.buttons["连接器"].exists)
        XCTAssertTrue(app.buttons["专家与专家团"].exists)
        XCTAssertTrue(app.buttons["录音笔"].exists)
        attachScreen(app,"audit-ordinary-chat-attachments")
        // No model selected and no production request is sent.
    }

    func testDocumentsProvidersSettingsAndOpsNavigation() {
        var app=launchFixture()
        openHubTool(app,"hub.tool.documents","资料空间")
        XCTAssertTrue(app.navigationBars["资料空间"].waitForExistence(timeout:15))
        attachScreen(app,"audit-documents")
        app.terminate();app=launchFixture()
        openHubTool(app,"hub.tool.providers","模型连接")
        XCTAssertTrue(app.navigationBars["模型供应商"].waitForExistence(timeout:15))
        attachScreen(app,"audit-providers")
        app.terminate();app=launchFixture()
        tap(app,"dock.circle.grid.2x2.fill")
        tap(app,"hub.headerSettings")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout:15))
        attachScreen(app,"audit-settings")
        app.terminate();app=launchFixture()
        openHubTool(app,"hub.tool.ops","运维中心")
        XCTAssertTrue(app.navigationBars["运维消息"].waitForExistence(timeout:15))
        attachScreen(app,"audit-ops")
    }

    func testExpertAndRecorderNavigation() {
        var app=launchFixture()
        openHubTool(app,"hub.experts","召唤专家")
        XCTAssertTrue(app.navigationBars["召唤专家"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "我的专家")).firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["45 位专家 · 3 个专家团"].waitForExistence(timeout:15))
        XCTAssertTrue(element(app,"expert.card.gh:fixture-expert-1").waitForExistence(timeout:15))
        attachScreen(app,"audit-expert-catalog")
        let search=app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText("45")
        XCTAssertTrue(element(app,"expert.card.gh:fixture-expert-45").waitForExistence(timeout:15),"Search must find a record not on the first page")
        if app.buttons["Cancel"].exists {app.buttons["Cancel"].tap()}
        else if app.buttons["取消"].exists {app.buttons["取消"].tap()}
        else {search.tap();let clear=search.buttons.firstMatch;if clear.exists {clear.tap()}}
        let team=app.buttons["专家团"]
        XCTAssertTrue(team.waitForExistence(timeout:10));team.tap()
        let card=element(app,"expert.card.gh:fixture-team-1")
        XCTAssertTrue(card.waitForExistence(timeout:15));card.tap()
        XCTAssertTrue(app.navigationBars["专家详情"].waitForExistence(timeout:15))
        XCTAssertTrue(app.staticTexts["验收研究员"].firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["验收审阅员"].firstMatch.exists)
        attachScreen(app,"audit-expert-teams")
        app.terminate();app=launchFixture()
        openHubTool(app,"hub.recorder","录音笔")
        XCTAssertTrue(app.navigationBars["录音笔"].waitForExistence(timeout:15))
        XCTAssertTrue(app.buttons["开始录音"].waitForExistence(timeout:10))
        let deviceFiles=app.buttons["设备文件"]
        XCTAssertTrue(deviceFiles.waitForExistence(timeout:10));deviceFiles.tap()
        XCTAssertTrue(app.buttons["导入音频文件"].waitForExistence(timeout:10))
        attachScreen(app,"audit-recorder-import")
        // No microphone permission, actual recording, device connection or paid expert calls.
    }

}
