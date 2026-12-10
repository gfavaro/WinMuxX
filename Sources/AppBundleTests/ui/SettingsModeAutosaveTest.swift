@testable import AppBundle
import Common
import XCTest

@MainActor final class SettingsModeAutosaveTest: WorkspaceTestCase {

    func testRuleAutosavePreservesEditsMadeDuringReloadAndRebasesNextWrite() async throws {
        var text = "[[on-window-detected]]\nrun = 'layout tiling'\n[on-window-detected.if]\napp-id = 'old.app'\n"
        let rules = SettingsWindowRulesModel(readText: { text })
        var writes = 0
        let second = expectation(description: "second edit saved")
        let access = SettingsConfigAccess(edit: { transform in
            text = try transform(text)
            XCTAssertTrue(parseConfig(text).errors.isEmpty)
            writes += 1
            return URL(filePath: "/unused")
        }, reload: { _ in
            config = parseConfig(text).config
            if writes == 1 { rules.draft?.appRegex = "new-app" }
            if writes == 2 { second.fulfill() }
            return true
        })
        let model = ShortcutSettingsModel(configAccess: access, drafts: SettingsDraftStore())
        rules.load(); rules.select(0)
        rules.draft?.appId = "new.app"
        rules.autosave(using: model)
        rules.autosave(using: model) // suppress duplicate submissions
        await fulfillment(of: [second], timeout: 2)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(writes, 2)
        XCTAssertFalse(rules.isSaving)
        XCTAssertFalse(rules.isDirty)
        XCTAssertTrue(text.contains("new.app"))
        XCTAssertTrue(text.contains("new-app"))
    }

    func testFailedAutosaveRetainsRuleAndDoesNotRetryForever() async {
        let original = "[[on-window-detected]]\nrun = 'layout tiling'\n"
        let rules = SettingsWindowRulesModel(readText: { original })
        var attempts = 0
        let completed = expectation(description: "failure handled")
        let model = ShortcutSettingsModel(configAccess: .init(edit: { _ in
            attempts += 1
            throw SettingsDisplayError("Disk unavailable")
        }, reload: { _ in true }), drafts: SettingsDraftStore())
        rules.load(); rules.select(0); rules.draft?.appId = "new.app"
        rules.autosave(using: model)
        model.saveQueue.enqueue { completed.fulfill() }
        await fulfillment(of: [completed], timeout: 1)
        XCTAssertFalse(rules.isSaving)
        XCTAssertTrue(rules.isDirty)
        XCTAssertEqual(rules.draft?.appId, "new.app")
        XCTAssertNotNil(model.retrySettingsSave)
        for _ in 0..<10 { rules.autosave(using: model) }
        XCTAssertEqual(attempts, 1)
    }
}
