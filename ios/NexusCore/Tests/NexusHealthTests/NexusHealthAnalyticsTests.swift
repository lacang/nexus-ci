import Foundation
import XCTest
@testable import NexusCore

final class NexusHealthAnalyticsTests: XCTestCase {
    private var calendar: Calendar {var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!;return c}
    private let d=Date(timeIntervalSince1970:17280000)
    private func row(_ id:String,_ m:NexusHealthMetric,_ a:Double,_ b:Double,_ label:String?=nil,_ source:String="watch",_ value:Double?=nil)->NexusHealthRecord{
        .init(id:id,metric:m,start:d.addingTimeInterval(a),end:d.addingTimeInterval(b),value:value,label:label,source:source)
    }
    func testRegistryHasCompletePresentation() {
        XCTAssertEqual(Set(NexusHealthMetric.allCases.map(\.id)).count,NexusHealthMetric.allCases.count)
        XCTAssertEqual(NexusHealthMetric.allCases.count,127)
        XCTAssertFalse(NexusHealthMetric.ecg.supportsDailySummary)
        XCTAssertFalse(NexusHealthMetric.audiogram.supportsDailySummary)
        XCTAssertFalse(NexusHealthMetric.atrialFibrillationBurden.supportsDailySummary)
        for m in NexusHealthMetric.allCases {XCTAssertFalse(m.title.isEmpty);XCTAssertFalse(m.unit.isEmpty);XCTAssertFalse(m.category.isEmpty)}
    }
    func testOverlappingSleepNotAddedTwiceOrToTimeInBed(){
        let a=row("a",.sleep,-7200,0,"core"),b=row("b",.sleep,0,3600,"REM")
        let r=[a,a,b,row("other",.sleep,-10800,4000,"asleepUnspecified","manual"),row("in",.sleep,-14000,8000,"inBed")]
        let days=NexusHealthAnalytics.durationDays(.sleep,records:r,calendar:calendar,from:d,to:d.addingTimeInterval(86400))
        XCTAssertEqual(days.count,1);XCTAssertEqual(days.first?.value ?? -1,180,accuracy:0.01)
    }
    func testDuplicateWorkoutAndPauseAreNotDoubleCounted(){
        let rows=[row("one",.workouts,0,3600,nil,"watch",45),row("two",.workouts,0,3600,nil,"other",45)]
        let day=NexusHealthAnalytics.durationDays(.workouts,records:rows,calendar:calendar,from:d,to:d.addingTimeInterval(86400))
        XCTAssertEqual(day.first?.value ?? -1,45,accuracy:0.001)
    }
    func testNoReadCannotBecomeNormalOrZero(){XCTAssertTrue(NexusHealthAnalytics.week(records:[],ending:d,calendar:calendar).joined().contains("尚无"))}
    func testSparsePairIsNotCorrelation(){
        let rows=[row("a",.sleep,-7200,0,"deep"),row("h",.hrv,200,210,nil,"watch",42)]
        let report=NexusHealthAnalytics.week(records:rows,ending:d.addingTimeInterval(600),calendar:calendar).joined()
        XCTAssertTrue(report.contains("1 个成对日"));XCTAssertFalse(report.contains("ρ="))
    }
    func testAnchorReplayAndTombstones() {
        let one=row("one",.steps,1,1,nil,"watch",1),two=row("two",.steps,1,1,nil,"watch",2),three=row("one",.steps,1,1,nil,"watch",3)
        var i=NexusHealthHistoryIndex()
        i.apply(records:[one,two],deletedIDs:[]);i.apply(records:[three,two],deletedIDs:["two"])
        XCTAssertEqual(i.newestFirst.count,1);XCTAssertEqual(i.newestFirst.first?.value,3)
        i.apply(records:[],deletedIDs:["one","two"]);XCTAssertTrue(i.newestFirst.isEmpty)
    }
    func testNoZeroWhenDeviceUnavailable() async {
        #if !os(iOS)
        let s=NexusHealthStore();XCTAssertFalse(s.isAvailable)
        do {_ = try await s.read(.steps,from:d,to:d.addingTimeInterval(3600));XCTFail("unavailable returned fabricated records")}catch{}
        #endif
    }
}
