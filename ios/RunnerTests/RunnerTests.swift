import XCTest

final class RunnerTests: XCTestCase {
    func testDisplayName() {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Command Center Mobile")
    }

    func testVoicePermissionDescriptionsShipInBothLanguages() throws {
        for language in ["en", "es"] {
            let url = Bundle.main.bundleURL.appendingPathComponent("\(language).lproj/InfoPlist.strings")
            let data = try Data(contentsOf: url)
            let strings = try XCTUnwrap(PropertyListSerialization.propertyList(
                from: data, format: nil) as? [String: String])
            for key in ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"] {
                XCTAssertFalse(try XCTUnwrap(strings[key]).isEmpty)
            }
        }
    }
}
