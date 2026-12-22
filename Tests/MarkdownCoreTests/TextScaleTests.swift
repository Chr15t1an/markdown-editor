import AppKit
import XCTest
@testable import MarkdownCore
@testable import MarkdownEditor

/// View › Bigger / Smaller / Actual Size.
@MainActor
final class TextScaleTests: XCTestCase {
    var defaults: UserDefaults!
    let suite = "TextScaleTests"

    override func setUp() async throws {
        _ = NSApplication.shared   // the registry reads NSApp.keyWindow
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testStepsUpAndDownAndStopAtTheEnds() {
        XCTAssertEqual(TextScale.bigger(1), 1.15)
        XCTAssertEqual(TextScale.smaller(1), 0.85)
        XCTAssertEqual(TextScale.bigger(3), 3)
        XCTAssertEqual(TextScale.smaller(0.5), 0.5)
        XCTAssertFalse(TextScale.canGrow(3))
        XCTAssertFalse(TextScale.canShrink(0.5))
        // An off-step stored value moves to the neighbouring step.
        XCTAssertEqual(TextScale.bigger(1.2), 1.25)
        XCTAssertEqual(TextScale.smaller(1.2), 1.15)
    }

    func testStoreAndClamp() {
        XCTAssertEqual(TextScale.stored(defaults), 1)
        TextScale.store(1.5, defaults)
        XCTAssertEqual(TextScale.stored(defaults), 1.5)
        TextScale.store(1, defaults)
        XCTAssertNil(defaults.object(forKey: TextScale.defaultsKey))
        defaults.set(40.0, forKey: TextScale.defaultsKey)
        XCTAssertEqual(TextScale.stored(defaults), 3)
    }

    func testScaledThemeGrowsDocumentTypeAndColumnOnly() {
        let base = Theme()
        let t = base.scaled(by: 2)
        XCTAssertEqual(t.bodySize, 30)
        XCTAssertEqual(t.headingSizes, [56, 48, 40, 34, 30, 30])
        XCTAssertEqual(t.codeSize, 27)
        XCTAssertEqual(t.readableWidth, 1520)
        XCTAssertEqual(t.sidebarIconSize, base.sidebarIconSize)
        XCTAssertEqual(t.imageMaxHeight, base.imageMaxHeight)
        XCTAssertEqual(t.editorInsetVertical, base.editorInsetVertical)
    }

    /// The real path: the registry scales every open window's note, new windows open at the
    /// stored size, and Actual Size puts the 15pt body back.
    func testRegistryScalesEveryWindowAndRemembers() throws {
        let registry = WindowRegistry(defaults: defaults)
        registry.show = { _ in }
        registry.focus = { _ in }
        let a = registry.makeWindow()
        a.editor.loadViewIfNeeded()
        a.editor.load("# Title\n\nBody text\n")
        XCTAssertEqual(bodyFontSize(a), 15)

        registry.setTextScale(TextScale.bigger(TextScale.bigger(registry.textScale)))   // ⌘+ twice
        XCTAssertEqual(registry.textScale, 1.25)
        XCTAssertEqual(bodyFontSize(a), 18.75, accuracy: 0.01)
        XCTAssertEqual(headingFontSize(a), 35, accuracy: 0.01)
        XCTAssertEqual(TextScale.stored(defaults), 1.25)

        let b = registry.makeWindow()
        b.editor.loadViewIfNeeded()
        b.editor.load("Body\n")
        XCTAssertEqual(bodyFontSize(b, at: 0), 18.75, accuracy: 0.01)

        // A relaunch reads the stored size.
        XCTAssertEqual(WindowRegistry(defaults: defaults).textScale, 1.25)

        registry.setTextScale(TextScale.actual)   // ⌘0
        XCTAssertEqual(bodyFontSize(a), 15)
        XCTAssertEqual(bodyFontSize(b, at: 0), 15)
        XCTAssertNil(defaults.object(forKey: TextScale.defaultsKey))
        for c in registry.controllers { c.session.close() }
    }

    func testMenuShortcuts() {
        let view = MainMenu.viewMenu().items
        func items(_ action: Selector) -> [NSMenuItem] { view.filter { $0.action == action } }
        let bigger = items(#selector(TextSizeActions.makeTextBigger(_:)))
        XCTAssertEqual(Set(bigger.map(\.keyEquivalent)), ["+", "="])
        XCTAssertEqual(items(#selector(TextSizeActions.makeTextSmaller(_:))).first?.keyEquivalent, "-")
        let reset = items(#selector(TextSizeActions.resetTextSize(_:))).first
        XCTAssertEqual(reset?.keyEquivalent, "0")
        XCTAssertEqual(reset?.keyEquivalentModifierMask, [.command])
        // Format › Paragraph no longer takes ⌘0.
        let paragraph = MainMenu.formatMenu().items.first { $0.title == "Paragraph" }
        XCTAssertEqual(paragraph?.keyEquivalentModifierMask, [.command, .option])
    }

    private func bodyFontSize(_ c: MainWindowController, at loc: Int? = nil) -> CGFloat {
        let s = c.editor.textStorage
        let i = loc ?? ((s.string as NSString).range(of: "Body").location)
        return (s.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
    }

    private func headingFontSize(_ c: MainWindowController) -> CGFloat {
        let s = c.editor.textStorage
        let i = (s.string as NSString).range(of: "Title").location
        return (s.attribute(.font, at: i, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
    }
}
