@testable import AppBundle
import AppKit
import Common
import SwiftUI
import XCTest

/// Renders our own test component, not the desktop or the installed application.
@MainActor
final class SettingsRefinementRenderingTest: WorkspaceTestCase {

    func testRuleEditorActionsFitCompactAndWideLayouts() throws {
        setEnhancedUserInterfaceForTests(true)
        defer { setEnhancedUserInterfaceForTests(false) }
        for size in [CGSize(width: 500, height: 360), CGSize(width: 500, height: 650), CGSize(width: 900, height: 650)] {
            let width = size.width
            var document = "[[on-window-detected]]\nif.app-id = 'com.example.long-application-name'\nrun = ['exec-and-forget echo custom', 'layout floating']\n"
            let rules = SettingsWindowRulesModel(readText: { document })
            rules.load(); rules.select(0)
            rules.draft?.titleRegex = "Preferences"
            let access = SettingsConfigAccess(edit: { transform in
                document = try transform(document)
                return URL(filePath: "/unused-render-fixture")
            }, reload: { _ in true })
            let view = SettingsWindowRulesView(model: ShortcutSettingsModel(configAccess: access, drafts: SettingsDraftStore()), rules: rules, onRawEditor: {})
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            window.orderFront(nil)
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let frame = window.convertToScreen(host.convert(host.bounds, to: nil))
            let buttons = accessibilityButtons(host)
            for title in ["Add Rule", "Discard changes"] {
                let button = try XCTUnwrap(buttons.first {
                    if title == "Add Rule" { return $0.accessibilityIdentifier?() == "settings.rules.add" }
                    return $0.accessibilityRole?() == .button && ($0.accessibilityLabel?() ?? $0.accessibilityTitle?()) == title
                }, "Missing \(title) at width \(width)")
                let bounds = try XCTUnwrap(button.accessibilityFrame?())
                XCTAssertGreaterThan(bounds.width, 0)
                XCTAssertTrue(frame.insetBy(dx: -1, dy: -1).contains(bounds), "\(title) overflows the editor at width \(width): \(bounds) outside \(frame)")
            }
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("WinMuxX-settings-previews")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("rules-\(Int(width))x\(Int(size.height)).png"))
        }
    }

    func testModeOptionsRenderFromConfigWithoutSavingOnLoad() throws {
        setEnhancedUserInterfaceForTests(true)
        defer { setEnhancedUserInterfaceForTests(false) }
        config = parseConfig("""
        [mode.main.binding]
        [mode.navigation]
        timeout-ms = 1500
        show-indicator = true
        indicator-color = '#5E9EFF'
        [mode.navigation.binding]
        esc = 'mode main'
        """).config
        var writes = 0
        let model = ShortcutSettingsModel(configAccess: .init(edit: { _ in
            writes += 1
            return URL(filePath: "/unused-render-fixture")
        }, reload: { _ in true }), drafts: SettingsDraftStore())
        for scheme in [ColorScheme.light, .dark] {
            let root = Form { SettingsModeOptionsView(model: model, initialMode: "navigation") }
                .formStyle(.grouped).environment(\.colorScheme, scheme)
            let host = NSHostingView(rootView: root)
            let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 550, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            let labels = accessibilityLabels(host)
            XCTAssertTrue(labels.contains { $0.contains("Inactivity timeout") }, labels.joined(separator: ", "))
            XCTAssertTrue(labels.contains { $0.contains("Show mode indicator") }, labels.joined(separator: ", "))
            XCTAssertTrue(labels.contains { $0.contains("Use system accent color") }, labels.joined(separator: ", "))
            window.close()
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(writes, 0, "Loading Settings must not save existing config values")
    }

    func testEverySearchDescriptorExistsOnItsDestinationPage() throws {
        setEnhancedUserInterfaceForTests(true)
        defer { setEnhancedUserInterfaceForTests(false) }
        var writes = 0
        let model = ShortcutSettingsModel(configAccess: .init(edit: { _ in
            writes += 1
            return URL(filePath: "/unused-search-fixture")
        }, reload: { _ in true }), drafts: SettingsDraftStore())
        let pages: [(SettingsSidebarItem, AnyView)] = [
            (.general, AnyView(ShortcutGeneralSettingsView(model: model))),
            (.appearance, AnyView(ShortcutAppearanceSettingsView(model: model))),
            (.sidebar, AnyView(ShortcutSidebarSettingsView(model: model))),
            (.windows, AnyView(ShortcutBehaviorSettingsView(model: model))),
            (.workspaces, AnyView(ShortcutSettingsWorkspacePane(model: model))),
            (.shortcuts, AnyView(ShortcutSettingsShortcutsView(model: model, query: .constant("")))),
            (.automation, AnyView(ShortcutAutomationSettingsView(model: model,
                                                                 rules: SettingsWindowRulesModel(readText: { "" }),
                                                                 onRawEditor: {}))),
        ]
        for (page, view) in pages {
            // One render per disclosure a search target can expand; identifiers union across renders.
            let revealTargets: [SettingsSearchDestination?] = switch page {
                case .general: [SettingsSearchDestination(id: SettingsControl.autoReloadConfig.id)]
                case .appearance: [SettingsSearchDestination(id: SettingsControl.borderExclusions.id),
                                   SettingsSearchDestination(id: SettingsControl.menuBarIndicator.id),
                                   SettingsSearchDestination(id: SettingsControl.glideEnabled.id),
                                   SettingsSearchDestination(id: SettingsControl.dimInactive.id)]
                case .sidebar: [SettingsSearchDestination(id: SettingsControl.sidebarWidth.id),
                                SettingsSearchDestination(id: SettingsControl.showClock.id)]
                case .windows: [SettingsSearchDestination(id: SettingsControl.gapInnerHorizontal.id),
                                SettingsSearchDestination(id: SettingsControl.flattenContainers.id),
                                SettingsSearchDestination(id: SettingsControl.autoAddNewWindowsToTabGroup.id),
                                SettingsSearchDestination(id: SettingsControl.windowActionsHold.id),
                                SettingsSearchDestination(id: SettingsControl.defaultOrientation.id),
                                SettingsSearchDestination(id: SettingsControl.fullscreenWidth.id),
                                SettingsSearchDestination(id: SettingsControl.masterSize.id),
                                SettingsSearchDestination(id: SettingsControl.scrollingColumnWidth.id),
                                SettingsSearchDestination(id: SettingsControl.followAppActivation.id),
                                SettingsSearchDestination(id: SettingsControl.tabHeight.id),
                                SettingsSearchDestination(id: SettingsControl.shakeToToggleTiling.id)]
                case .workspaces: [SettingsSearchDestination(id: SettingsControl.persistentWorkspaces.id)]
                case .automation: [SettingsSearchDestination(id: SettingsControl.afterStartupCommand.id)]
                default: [nil]
            }
            var identifiers: Set<String> = []
            for revealTarget in revealTargets {
                let size = CGSize(width: settingsWindowWidth, height: 8000)
                let host = NSHostingView(rootView: view.environment(\.settingsSearchTarget, revealTarget))
                let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20000, y: -20000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                window.orderFront(nil)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                identifiers.formUnion(accessibilityIdentifiers(host))
                window.close()
            }
            for control in SettingsControl.allCases.filter({ $0.page == page }) {
                // Numeric controls expose their editable child as <anchor>.value.
                XCTAssertTrue(identifiers.contains(control.id) || identifiers.contains(control.id + ".value")
                    || identifiers.contains(control.id + ".accent"), "Missing \(control.id) on \(page)")
            }
        }
        XCTAssertEqual(writes, 0, "Rendering search destinations must not save config")
        XCTAssertEqual(Set(SettingsControl.allCases.map(\.page)), Set(pages.map(\.0)))
    }

    private func accessibilityIdentifiers(_ element: AnyObject) -> Set<String> {
        var result = Set([element.accessibilityIdentifier?()].compactMap { $0 })
        for child in element.accessibilityChildren?() ?? [] {
            result.formUnion(accessibilityIdentifiers(child as AnyObject))
        }
        return result
    }

    private func accessibilityLabels(_ element: AnyObject) -> [String] {
        var labels = [element.accessibilityLabel?(), element.accessibilityTitle?()].compactMap { $0 }
        for child in element.accessibilityChildren?() ?? [] { labels += accessibilityLabels(child as AnyObject) }
        return labels
    }

    private func accessibilityButtons(_ element: AnyObject) -> [AnyObject] {
        let role = element.accessibilityRole?()?.rawValue
        var result: [AnyObject] = ["AXButton", "AXMenuButton", "AXPopUpButton"].contains(role ?? "") ? [element] : []
        for child in element.accessibilityChildren?() ?? [] {
            result += accessibilityButtons(child as AnyObject)
        }
        return result
    }
}
