import XCTest

final class FuelDataNamingTests: XCTestCase {
    func testAllCapsNameIsTitleCased() {
        XCTAssertEqual(FuelDataNaming.tidyStationName("SAINSBURYS LOWER RICHMOND ROAD"),
                        "Sainsburys Lower Richmond Road")
    }

    func testAllLowerCaseNameIsTitleCased() {
        XCTAssertEqual(FuelDataNaming.tidyStationName("gulf"), "Gulf")
    }

    func testAlreadyMixedCaseNameIsLeftAlone() {
        XCTAssertEqual(FuelDataNaming.tidyStationName("Greenman Service Station"), "Greenman Service Station")
    }

    func testInitialismsStayUpperCase() {
        XCTAssertEqual(FuelDataNaming.tidyAddress("M25 JUNCTION 9/10, COBHAM"), "M25 Junction 9/10, Cobham")
        XCTAssertEqual(FuelDataNaming.tidyAddress("BP GARAGE, A40 WESTWAY"), "BP Garage, A40 Westway")
    }

    func testDoubleSpacesAndStrayCommasAreCollapsed() {
        XCTAssertEqual(
            FuelDataNaming.tidyAddress("GREEN MAN SERVICE STATION, 13-18,  HOLLYBUSH HILL, LONDON"),
            "Green Man Service Station, 13-18, Hollybush Hill, London")
    }

    func testLowerCaseAddressIsTidied() {
        XCTAssertEqual(FuelDataNaming.tidyAddress("chelsea cloisters garage, sloane avenue, london"),
                        "Chelsea Cloisters Garage, Sloane Avenue, London")
    }

    func testNilAddressStaysNil() {
        XCTAssertNil(FuelDataNaming.tidyAddress(nil))
    }

    func testBlankAddressBecomesNil() {
        XCTAssertNil(FuelDataNaming.tidyAddress("   "))
    }
}
