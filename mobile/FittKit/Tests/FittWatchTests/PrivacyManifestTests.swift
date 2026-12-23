import Foundation
import Testing

/// The watch app signs in and writes workouts, so its privacy manifest has to
/// say so. Nothing else reads these files before App Review does.
@Suite struct PrivacyManifestTests {
    /// mobile/, found from this file: Tests/FittWatchTests -> Tests -> FittKit -> mobile.
    private static let mobile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    private func collected(_ target: String) throws -> [[String: Any]] {
        let data = try Data(contentsOf: Self.mobile.appendingPathComponent("\(target)/PrivacyInfo.xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let root = try #require(plist as? [String: Any])
        return try #require(root["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
    }

    private func types(_ entries: [[String: Any]]) -> Set<String> {
        Set(entries.compactMap { $0["NSPrivacyCollectedDataType"] as? String })
    }

    @Test("the watch manifest lists the user id and fitness data, linked and not tracked")
    func watchListsWhatItCollects() throws {
        let entries = try collected("Watch")
        #expect(types(entries) == ["NSPrivacyCollectedDataTypeUserID", "NSPrivacyCollectedDataTypeFitness"])
        for entry in entries {
            #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
            #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
            #expect(entry["NSPrivacyCollectedDataTypePurposes"] as? [String]
                == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
        }
    }

    @Test("the watch declares nothing the iPhone app does not")
    func watchIsWithinTheApp() throws {
        #expect(types(try collected("Watch")).isSubset(of: types(try collected("App"))))
    }
}
