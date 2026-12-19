// ExtractFixTests.swift -- Copy / toolbar Extract out of an open archive (mac/extractfix):
//
//   1. the proposed destination is the archive's folder (Reduce_Path_To_RealFileSystemPath with
//      one panel), not the archive's own path;
//   2. a destination that runs through a file (the archive itself, "x.zip/") is refused instead
//      of reaching the engine as "errno=20 : Not a directory";
//   3. the Copy dialog carries the Extract dialog's sub-folder row (checked, named after the
//      archive) when it extracts out of an archive (docs/parity.md).

import AppKit
import SevenZipKit
import XCTest
@testable import SevenZipAppHost

final class ExtractFixTests: AppHostTestCase {

    override var screenshotPrefix: String { "extractfix" }

    private var controllers: [MainWindowController] = []
    private var scratchDirectories: [String] = []
    private var saved: [String: Any] = [:]

    override func setUpWithError() throws {
        try super.setUpWithError()
        saved = Settings.domainContents()
    }

    override func tearDown() {
        while NSApp.modalWindow != nil { NSApp.abortModal() }
        for controller in controllers { controller.window?.close() }
        controllers = []
        for path in scratchDirectories { try? FileManager.default.removeItem(atPath: path) }
        scratchDirectories = []
        Settings.replaceDomainContents(with: saved)
        super.tearDown()
    }

    // MARK: helpers

    private func makeScratch(_ name: String) -> String {
        let path = (TestPaths.artifacts as NSString).appendingPathComponent("extractfix-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        scratchDirectories.append(path)
        return path
    }

    /// `<dir>/dvr1.zip` holding a.txt and b.txt, opened in a one-panel window, a.txt selected.
    private func openArchive(in dir: String) throws -> (MainWindowController, PanelViewController) {
        let source = dir + "/src"
        try FileManager.default.createDirectory(atPath: source, withIntermediateDirectories: true)
        for name in ["a.txt", "b.txt"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: source + "/" + name, contents: Data(name.utf8)))
        }
        let options = SZUpdateOptions.options(archivePath: dir + "/dvr1.zip")
        options.formatName = "zip"
        _ = try SZUpdater.update(with: options, sourcePaths: [source + "/a.txt", source + "/b.txt"], progress: nil)

        Settings.numPanels = 1
        Settings.setListMode(3, 0)
        let controller = MainWindowController()
        controllers.append(controller)
        controller.window?.setContentSize(NSSize(width: 1000, height: 600))
        controller.showWindow(nil)
        let panel = controller.focusedPanel
        var done = false
        panel.navigate(to: dir) { _ in done = true }
        XCTAssertTrue(wait(for: "panel bound to \(dir)") { done })
        let zip = try XCTUnwrap(panel.rows.first { $0.name == "dvr1.zip" })
        panel.openRow(zip, insideOnly: false, formatHint: nil)
        XCTAssertTrue(wait(for: "inside dvr1.zip") { panel.currentPath.hasSuffix("dvr1.zip/") && !panel.rows.isEmpty })
        let index = try XCTUnwrap(panel.rows.firstIndex { $0.name == "a.txt" })
        panel.tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        return (controller, panel)
    }

    private func views<T: NSView>(_ type: T.Type, in root: NSView?) -> [T] {
        guard let root else { return [] }
        return root.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] } + root.subviews.flatMap { views(type, in: $0) }
    }

    private struct CopyDialogParts {
        let combo: NSComboBox
        let nameField: NSTextField?
        let nameBox: NSButton?
        let ok: NSButton
    }

    private func parts(of window: NSWindow) throws -> CopyDialogParts {
        let content = window.contentView
        let combo = try XCTUnwrap(views(NSComboBox.self, in: content).first)
        let nameField = views(NSTextField.self, in: content).first {
            $0.isEditable && !($0 is NSComboBox) && !($0 is NSSecureTextField)
        }
        let nameBox = views(NSButton.self, in: content).first { $0.title.isEmpty && $0.bezelStyle != .rounded }
        let ok = try XCTUnwrap(views(NSButton.self, in: content).first { $0.title == "OK" })
        return CopyDialogParts(combo: combo, nameField: nameField, nameBox: nameBox, ok: ok)
    }

    // MARK: 1 + 3: the proposal and the sub-folder row

    func testExtractFromArchiveProposesTheArchiveFolderAndASubfolder() throws {
        let dir = makeScratch("proposal")
        let (controller, _) = try openArchive(in: dir)

        var seen: (path: String, name: String?, box: Bool?, height: CGFloat)?
        let shown = ModalProbe.present({ controller.performCopyOrMove(move: false, copyToSame: false) }) { window in
            guard let parts = try? self.parts(of: window) else { return XCTFail("Copy dialog controls") }
            _ = self.attach(window, "copy-extract-subfolder")
            seen = (parts.combo.stringValue, parts.nameField?.stringValue, parts.nameBox.map { $0.state == .on },
                    window.contentLayoutRect.height)
            parts.ok.performClick(nil)
        }
        XCTAssertTrue(shown, "the Copy dialog came up")
        XCTAssertEqual(seen?.path, dir + "/", "the archive's folder, not \(dir)/dvr1.zip/")
        XCTAssertEqual(seen?.name, "dvr1", "GetSubFolderNameForExtract of the archive")
        XCTAssertEqual(seen?.box, true, "the sub-folder box starts checked")
        XCTAssertEqual(seen?.height ?? 0, RcDialog(96).size.height + DLU.y(20), accuracy: 1,
                       "the Copy dialog plus the 20 DLU row")

        XCTAssertTrue(wait(for: "a.txt extracted into dvr1/") {
            FileManager.default.fileExists(atPath: dir + "/dvr1/a.txt")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/dvr1/b.txt"), "only the selection")
        XCTAssertEqual(Settings.copyHistory.first, dir + "/", "the history keeps the folder, not the sub-folder")
    }

    func testUncheckedSubfolderExtractsIntoThePathAsTyped() throws {
        let dir = makeScratch("unchecked")
        let (controller, _) = try openArchive(in: dir)
        let shown = ModalProbe.present({ controller.performCopyOrMove(move: false, copyToSame: false) }) { window in
            guard let parts = try? self.parts(of: window), let box = parts.nameBox else {
                return XCTFail("Copy dialog controls")
            }
            box.performClick(nil)
            XCTAssertEqual(parts.nameField?.isHidden, true, "unchecking hides the name, as in Extract")
            parts.ok.performClick(nil)
        }
        XCTAssertTrue(shown)
        XCTAssertTrue(wait(for: "a.txt extracted next to the archive") {
            FileManager.default.fileExists(atPath: dir + "/a.txt")
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/dvr1"))
    }

    // MARK: 2: a path through the archive file

    func testDestinationInsideTheArchiveFileIsRefused() throws {
        let dir = makeScratch("errno20")
        let (controller, _) = try openArchive(in: dir)
        let zipData = try Data(contentsOf: URL(fileURLWithPath: dir + "/dvr1.zip"))
        recordedBoxes = []
        let shown = ModalProbe.present({ controller.performCopyOrMove(move: false, copyToSame: false) }) { window in
            guard let parts = try? self.parts(of: window) else { return XCTFail("Copy dialog controls") }
            parts.nameBox?.performClick(nil)                  // no sub-folder: the path alone
            parts.combo.stringValue = dir + "/dvr1.zip/"      // what the port used to propose
            parts.ok.performClick(nil)
        }
        XCTAssertTrue(shown)
        XCTAssertTrue(wait(for: "the error box") { !self.recordedBoxes.isEmpty })
        XCTAssertTrue(recordedBoxes.contains { $0.text.contains("Cannot create folder") },
                      "boxes: \(recordedBoxes.map(\.text))")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dir + "/dvr1.zip")), zipData, "the archive is untouched")
    }

    func testDestinationOverTheOpenArchiveIsRefused() throws {
        let dir = makeScratch("ontoarc")
        let (controller, _) = try openArchive(in: dir)
        let zipData = try Data(contentsOf: URL(fileURLWithPath: dir + "/dvr1.zip"))
        recordedBoxes = []
        let shown = ModalProbe.present({ controller.performCopyOrMove(move: false, copyToSame: false) }) { window in
            guard let parts = try? self.parts(of: window) else { return XCTFail("Copy dialog controls") }
            parts.nameBox?.performClick(nil)
            parts.combo.stringValue = dir + "/dvr1.zip"       // no separator: "copy a.txt as dvr1.zip"
            parts.ok.performClick(nil)
        }
        XCTAssertTrue(shown)
        XCTAssertTrue(wait(for: "the error box") { !self.recordedBoxes.isEmpty })
        XCTAssertTrue(recordedBoxes.contains { $0.text.contains("Cannot copy files onto itself") },
                      "boxes: \(recordedBoxes.map(\.text))")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: dir + "/dvr1.zip")), zipData, "the archive is untouched")
    }

    // MARK: Reduce_Path_To_RealFileSystemPath

    func testRealFileSystemFolder() throws {
        let dir = makeScratch("reduce")
        let zip = dir + "/x.zip"
        XCTAssertTrue(FileManager.default.createFile(atPath: zip, contents: Data([0])))
        XCTAssertEqual(MainWindowController.realFileSystemFolder(zip + "/sub/inner.7z/"), dir + "/")
        XCTAssertEqual(MainWindowController.realFileSystemFolder(dir), dir + "/")
        XCTAssertEqual(MainWindowController.realFileSystemFolder(dir + "/"), dir + "/")
        XCTAssertEqual(MainWindowController.realFileSystemFolder("/no/such/path/at/all/"), "/")
    }
}
