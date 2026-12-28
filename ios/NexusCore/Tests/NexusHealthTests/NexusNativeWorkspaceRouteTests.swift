import XCTest
@testable import NexusCore

final class NexusNativeWorkspaceRouteTests:XCTestCase {
    func testThirdDockIsNativeWorkspace() {
        XCTAssertEqual(NexusDockDestination.allCases,[.agent,.home,.dsh,.features])
        XCTAssertEqual(NexusDockDestination.allCases[2].title,"智能体工作台")
        XCTAssertEqual(NexusDockDestination.resolve(featureHub:false,auxiliaryTab:false,quick:false,dshChat:false,workbench:true),.dsh)
        XCTAssertEqual(NexusDockDestination.resolve(featureHub:false,auxiliaryTab:false,quick:true,dshChat:false),.home)
        XCTAssertEqual(NexusDockDestination.resolve(featureHub:false,auxiliaryTab:false,quick:false,dshChat:false),.agent)
        XCTAssertEqual(NexusDockDestination.resolve(featureHub:true,auxiliaryTab:false,quick:false,dshChat:false),.features)
    }
    func testOriginalWebSiteMappingOnlyRealSites() {
        XCTAssertEqual(MobileSite.workbenchSite(agent:"hermes"),.hermes)
        XCTAssertEqual(MobileSite.workbenchSite(agent:"dsh"),.server)
        XCTAssertEqual(MobileSite.workbenchSite(agent:"dsh-mac"),.mac)
        XCTAssertEqual(MobileSite.workbenchSite(agent:"dshmac"),.mac)
        XCTAssertNil(MobileSite.workbenchSite(agent:"codex"))
        XCTAssertNil(MobileSite.workbenchSite(agent:"unknown"))
        XCTAssertNil(MobileSite.workbenchSite(agent:nil))
    }
}
