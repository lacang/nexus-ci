import Foundation
import XCTest
@testable import NexusCore

final class NexusHealthSigningEvidenceTests: XCTestCase {
    private let key="com.apple.developer.healthkit"

    private func plist(_ dict:[String:Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList:dict,format:.xml,options:0)
    }

    private func append(_ value:UInt32,to data:inout Data,little:Bool=false) {
        var word=little ? value.littleEndian:value.bigEndian
        withUnsafeBytes(of:&word){data.append(contentsOf:$0)}
    }

    /// Synthetic Mach-O layout, not valid code signing or an Apple profile.
    private func binary(_ dictionary:[String:Any]?,badOffset:Bool=false) throws -> Data {
        var payload=Data()
        let xml=try dictionary.map{try plist($0)} ?? Data([1,2,3,4])
        append(dictionary == nil ? 0xfade7172:0xfade7171,to:&payload)
        append(UInt32(8+xml.count),to:&payload);payload.append(xml)

        var superblob=Data()
        append(0xfade0cc0,to:&superblob)
        append(UInt32(20+payload.count),to:&superblob);append(1,to:&superblob)
        append(dictionary == nil ? 7:5,to:&superblob)
        append(badOffset ? UInt32.max:20,to:&superblob);superblob.append(payload)

        var result=Data()
        let words:[UInt32] = [0xfeedfacf,0x0100000c,0,2,1,16,0,0,0x1d,16,48,UInt32(superblob.count)]
        for word in words {
            append(word,to:&result,little:true)
        }
        result.append(superblob)
        return result
    }

    func testBinaryEntitlementPresentAbsentFalse() throws {
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(try binary([key:true])),.present)
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(try binary([:])),.absent)
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(try binary([key:false])),.absent)
    }
    func testDEROnlyCorruptAndBadOffsetsStayUnknown() throws {
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(try binary(nil)),.unknown)
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(try binary([key:true],badOffset:true)),.unknown)
        XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(Data([0,1,2])),.unknown)
        let full=try binary([key:true])
        for n in [0,31,47,full.count-1] {
            XCTAssertEqual(NexusHealthSigningEvidence.signatureEvidence(Data(full.prefix(n))),.unknown)
        }
    }
    func testProfileObservationNeverMeansPermissionGrant() throws {
        func envelope(_ dict:[String:Any]) throws -> Data {
            var bytes=Data([0x30,0,0]);bytes.append(try plist(dict));bytes.append(contentsOf:[0,0,1]);return bytes
        }
        XCTAssertEqual(NexusHealthSigningEvidence.profileEvidence(try envelope(["Entitlements":[key:true]])),.present)
        XCTAssertEqual(NexusHealthSigningEvidence.profileEvidence(try envelope(["Entitlements":[:]])),.absent)
        XCTAssertEqual(NexusHealthSigningEvidence.profileEvidence(try envelope(["Entitlements":[key:false]])),.absent)
        XCTAssertEqual(NexusHealthSigningEvidence.profileEvidence(try envelope([:])),.unknown)
        XCTAssertEqual(NexusHealthSigningEvidence.profileEvidence(Data([0,2,3,4])),.unknown)
        let evidence=NexusHealthSigningEvidence(signature:.present,profile:.present,profileIncluded:true)
        XCTAssertTrue(evidence.explanation.contains("仍需"))
    }
}
