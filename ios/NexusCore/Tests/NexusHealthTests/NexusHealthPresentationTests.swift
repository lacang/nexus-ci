import Foundation
import XCTest
@testable import NexusCore

final class NexusHealthPresentationTests:XCTestCase {
    private func cal()->Calendar{var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(secondsFromGMT:0)!;return c}
    func testDailyChartsDoNotSumRawDuplicates(){
        let start=Date(timeIntervalSince1970:1728000)
        let raw=[NexusHealthRecord(id:"a",metric:.steps,start:start,end:start.addingTimeInterval(60),value:100,source:"phone"),
                 NexusHealthRecord(id:"b",metric:.steps,start:start,end:start.addingTimeInterval(60),value:100,source:"watch")]
        let distinct=[NexusHealthDay(date:start,value:100)]
        XCTAssertEqual(NexusHealthUIValues.points(metric:.steps,records:raw,days:distinct,calendar:cal()).map(\.value),[100])
        XCTAssertTrue(NexusHealthUIValues.points(metric:.steps,records:raw,days:[],calendar:cal()).isEmpty)
    }
    func testMissingDaysBreakLineWithoutZeros(){
        let start=Date(timeIntervalSince1970:1728000)
        let ds=[NexusHealthDay(date:start,value:55),NexusHealthDay(date:start.addingTimeInterval(2*86400),value:58)]
        let points=NexusHealthUIValues.points(metric:.hrv,records:[],days:ds,calendar:cal())
        XCTAssertEqual(points.map(\.value),[55,58])
        XCTAssertNotEqual(points[0].segment,points[1].segment)
        XCTAssertEqual(points,NexusHealthUIValues.points(metric:.hrv,records:[],days:ds,calendar:cal()))
    }
    func testNonNumericCategoryNeverCreatesFakeValue(){
        let d=Date(timeIntervalSince1970:1728000)
        let rows=[NexusHealthRecord(id:"x",metric:.headache,start:d,end:d,value:nil,label:"轻度",source:"health")]
        XCTAssertTrue(NexusHealthUIValues.points(metric:.headache,records:rows,days:[],calendar:cal()).isEmpty)
        XCTAssertEqual(NexusHealthUIValues.recordValue(rows[0]),"轻度")
    }
    func testHealthRegistryCategoriesAndSources(){
        XCTAssertEqual(NexusHealthUIValues.sleepStage("REM"),"快速眼动 REM")
        XCTAssertFalse(NexusHealthUIValues.summaryLabel(.sleep).isEmpty)
        XCTAssertFalse(NexusHealthUIValues.sourceSummary([]).isEmpty)
    }
}
