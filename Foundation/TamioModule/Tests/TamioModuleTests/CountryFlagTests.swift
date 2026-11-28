//
//  CountryFlagTests.swift
//  TamioModuleTests
//

@testable import TamioModule
import XCTest

final class CountryFlagTests: XCTestCase {
    func testALeadingCountryCodeInAnyCaseGivesItsFlag() {
        XCTAssertEqual(RDMachine.countryFlag(in: "JP Tokyo 1"), "🇯🇵")
        XCTAssertEqual(RDMachine.countryFlag(in: "us-sjc-docker"), "🇺🇸")
        XCTAssertEqual(RDMachine.countryFlag(in: "KR ICN ORACLE"), "🇰🇷")
        XCTAssertEqual(RDMachine.countryFlag(in: "uk_london"), "🇬🇧")
    }

    func testACapitalCodeLaterInTheLabelCounts() {
        XCTAssertEqual(RDMachine.countryFlag(in: "Docker DE Frankfurt"), "🇩🇪")
        XCTAssertEqual(RDMachine.countryFlag(in: "edge-HK-02"), "🇭🇰")
    }

    func testThreeLetterCodesCountriesCitiesAndCJKGiveFlags() {
        XCTAssertEqual(RDMachine.countryFlag(in: "HKG"), "🇭🇰")
        XCTAssertEqual(RDMachine.countryFlag(in: "Malaysia1"), "🇲🇾")
        XCTAssertEqual(RDMachine.countryFlag(in: "Malaysia2"), "🇲🇾")
        XCTAssertEqual(RDMachine.countryFlag(in: "Singapore-Prod"), "🇸🇬")
        XCTAssertEqual(RDMachine.countryFlag(in: "Tokyo-01"), "🇯🇵")
        XCTAssertEqual(RDMachine.countryFlag(in: "SGP-Edge"), "🇸🇬")
        XCTAssertEqual(RDMachine.countryFlag(in: "香港节点"), "🇭🇰")
        XCTAssertEqual(RDMachine.countryFlag(in: "新加坡主站"), "🇸🇬")
        XCTAssertEqual(RDMachine.countryFlag(in: "马来西亚"), "🇲🇾")
    }

    func testMachineInfersFromRegionCodeHostGroupAndTags() {
        var m1 = RDMachine(remoteAddress: "jp1.example.com", name: "Oracle-1")
        XCTAssertEqual(m1.countryFlag, "🇯🇵")
        m1.regionCode = "DE"
        XCTAssertEqual(m1.countryFlag, "🇩🇪")

        let m2 = RDMachine(remoteAddress: "198.51.100.10", name: "Edge-01", group: "Hong Kong")
        XCTAssertEqual(m2.countryFlag, "🇭🇰")

        var m3 = RDMachine(remoteAddress: "198.51.100.11", name: "Worker-02")
        m3.tags = ["prod", "singapore"]
        XCTAssertEqual(m3.countryFlag, "🇸🇬")
    }

    func testWordsThatAreNotCountriesGiveNone() {
        XCTAssertNil(RDMachine.countryFlag(in: "DB primary"))
        XCTAssertNil(RDMachine.countryFlag(in: "prod-web-01"))
        XCTAssertNil(RDMachine.countryFlag(in: "web in prod"))
        XCTAssertNil(RDMachine.countryFlag(in: "iStore"))
        XCTAssertNil(RDMachine.countryFlag(in: "HDNB-ESXI"))
        XCTAssertNil(RDMachine.countryFlag(in: "Primary-TrueNAS"))
        XCTAssertNil(RDMachine.countryFlag(in: ""))
        XCTAssertNil(RDMachine.countryFlag(in: "127.0.0.1"))
    }

    func testPublicRoutableIPFilterSkipsPrivateAddresses() {
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("127.0.0.1"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("10.2.31.25"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("192.168.31.1"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("172.16.0.1"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("100.64.0.6"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("::1"))
        XCTAssertFalse(MachineGeoLocator.isPublicRoutableIP("fe80::1"))
        XCTAssertTrue(MachineGeoLocator.isPublicRoutableIP("1.1.1.1"))
        XCTAssertTrue(MachineGeoLocator.isPublicRoutableIP("8.8.8.8"))
    }
}
