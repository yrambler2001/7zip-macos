// PanelCommands.swift -- CApp::OnCopy (App.cpp:565-856): F5 / F6, the toolbar Copy / Move buttons
// and File > Copy To... / Move To..., plus the frozen OperationContext provider the command scopes
// read (Mac/App/Support/OperationContext.swift).
//
// Parity: 01-fm-feature-inventory.md §3.10, 01b §4.5.

import Cocoa
import SevenZipKit

extension MainWindowController {

    // MARK: - Copy / Move (F5 / F6)

    /// OnCopy(move, copyToSame, srcPanelIndex).
    func performCopyOrMove(move: Bool, copyToSame: Bool) {
        let source = focusedPanel
        guard let sourceSnapshot = source.snapshot else { return }
        // App.cpp:588-609: Shift+F5 / Shift+F6 take the focused item, selected or not; F5 / F6
        // take Get_ItemIndices_OperSmart -- nothing selected means the whole folder (winmatch).
        let rowIndices: [Int]
        if copyToSame {
            let focused = source.focusedIndex
            guard focused >= 0, focused < source.rows.count, !source.rows[focused].isParentRow else { return }
            rowIndices = [focused]
        } else {
            rowIndices = source.operatedSmartRowIndices()
        }
        guard !rowIndices.isEmpty else { return }
        guard sourceSnapshot.supportsOperations else {
            source.showUnsupportedOperation()
            return
        }
        if move, sourceSnapshot.chainIsReadOnly {
            source.showUnsupportedOperation()                       // CheckBeforeUpdate
            return
        }
        let destinationPanel = otherPanel(of: source)
        let destinationSnapshot = (numPanels == 2 && !copyToSame) ? destinationPanel?.snapshot : nil

        // Destination proposal (01 §3.10 step 3).
        let proposal: String
        if copyToSame {
            proposal = sourceSnapshot.fullPath
        } else if let destinationSnapshot {
            proposal = destinationSnapshot.fullPath
        } else {
            // App.cpp:611-613: with one panel the proposal is Reduce_Path_To_RealFileSystemPath of
            // the panel's path, so inside "/a/b/x.zip/sub/" it is the archive's folder "/a/b/".
            proposal = Self.realFileSystemFolder(sourceSnapshot.fullPath)
        }
        let info = PanelFormat.itemsInfo(rows: rowIndices.map { source.rows[$0] }, folderPrefix: sourceSnapshot.fullPath)
        // macOS addition (docs/parity.md): Copy / toolbar Extract out of an archive into the file
        // system offers the Extract dialog's sub-folder row, checked, named after the archive.
        let extractsToFileSystem = sourceSnapshot.isArchive && !move && !copyToSame
            && (destinationSnapshot.map { !$0.isArchive } ?? true)
        let typed: String
        var folderName: String?
        if extractsToFileSystem {
            let name = ArchiveNaming.subfolderNameForExtract(sourceSnapshot.innermostArchiveName)
            guard let answer = CopyMoveDialog.runExtract(value: proposal, history: Settings.copyHistory,
                                                         info: info, folderName: name, parent: window) else { return }
            typed = answer.path
            folderName = answer.folderName
        } else {
            guard let answer = CopyMoveDialog.run(move: move, value: proposal, history: Settings.copyHistory,
                                                  info: info, parent: window) else { return }
            typed = answer
        }
        var destination = typed.trimmingCharacters(in: .whitespaces)
        guard !destination.isEmpty else { return }
        // The history keeps the folder the user picked, not the sub-folder (as Extract's does).
        var historyPath: String?
        if let folderName {
            historyPath = destination
            destination = (destination.hasSuffix("/") ? destination : destination + "/") + folderName + "/"
        }

        // FS -> archive: the destination is the other panel's archive folder, so the *target*
        // panel re-packs (IFolderOperations::CopyFrom).
        if let destinationSnapshot, destinationSnapshot.isArchive, destination == destinationSnapshot.fullPath,
           let destinationPanel {
            let paths = rowIndices.map { source.rows[$0] }.compactMap { $0.fullPath.isEmpty ? nil : $0.fullPath }
            guard paths.count == rowIndices.count else {
                copyArchiveToArchive(source: source, rowIndices: rowIndices, destination: destinationPanel, move: move)
                return
            }
            if destinationPanel.copyItemsIn(paths: paths, move: move) {
                Settings.addToCopyHistory(destination)
                if move { source.refreshAfterOperation() }
                source.killSelection()
            }
            return
        }

        // A trailing separator means "a folder" (App.cpp:705-712 only splits off a new name when
        // there is none); NSString's path methods drop it, so it is remembered here.
        let wantsFolder = destination.hasSuffix("/")
        destination = (destination as NSString).expandingTildeInPath
        if !(destination as NSString).isAbsolutePath {
            // relative paths are resolved against the source file-system folder
            let base = sourceSnapshot.isFileSystem ? sourceSnapshot.fullPath : sourceSnapshot.fileSystemPath
            destination = (base as NSString).appendingPathComponent(destination)
        }
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        let exists = manager.fileExists(atPath: destination, isDirectory: &isDirectory)
        var finalPath = destination
        if exists && isDirectory.boolValue {
            finalPath = destination.hasSuffix("/") ? destination : destination + "/"
        } else if exists && wantsFolder {
            // "/a/b/x.zip/": a file where a folder is asked for (the archive itself, typically).
            // Windows fails to create the folder here; never treat the file as the target.
            source.showError(message: Lang.format(Lang.text(3003, "Cannot create folder '{0}'"), destination + "/"))
            return
        } else if exists, sourceSnapshot.isArchive,
                  Self.samePath(destination, ExtractCommands.realFileSystemPath(sourceSnapshot.fullPath)) {
            // The archive being browsed: Windows keeps it open and locked so the copy fails; on
            // macOS it would be overwritten while open.
            source.showError(message: "Cannot copy files onto itself")    // not a lang string on Windows
            return
        } else if exists {
            // an existing file: only a single item may be copied onto it
            if rowIndices.count != 1 {
                source.showError(message: Lang.text(6008, "The operation is not supported."))
                return
            }
        } else {
            let parent = (destination as NSString).deletingLastPathComponent
            let single = rowIndices.count == 1
            var parentIsFolder: ObjCBool = false
            if manager.fileExists(atPath: parent, isDirectory: &parentIsFolder), parentIsFolder.boolValue,
               single && !wantsFolder {
                finalPath = destination                              // rename-on-copy
            } else {
                do {
                    try manager.createDirectory(atPath: destination, withIntermediateDirectories: true)
                } catch {
                    source.showError(error)
                    return
                }
                finalPath = destination.hasSuffix("/") ? destination : destination + "/"
            }
        }
        // App.cpp:663-668: the destination is the folder the items are in. Compared the way the
        // volume compares names (01 §9 #24): without case unless the volume tells case apart.
        if sourceSnapshot.isFileSystem, finalPath.hasSuffix("/"),
           Self.samePath(finalPath, sourceSnapshot.fullPath) {
            source.showError(message: "Cannot copy files onto itself")    // not a lang string on Windows
            return
        }
        if source.copyItemsOut(rowIndices: rowIndices, to: finalPath, move: move) {
            Settings.addToCopyHistory(historyPath ?? finalPath)
            destinationPanel?.refreshAfterOperation()
            if numPanels == 1 { source.refreshAfterOperation() }
        }
    }

    /// Archive -> archive: extract into a 7zE temp folder, add from there, remove the temp folder
    /// (01 §3.10 step 6).
    private func copyArchiveToArchive(source: PanelViewController, rowIndices: [Int],
                                      destination: PanelViewController, move: Bool) {
        guard let temp = PanelDragDrop.makeTempDirectory() else { return }
        defer { try? FileManager.default.removeItem(atPath: temp) }
        guard source.copyItemsOut(rowIndices: rowIndices, to: temp + "/", move: false) else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temp)) ?? []
        let paths = names.map { (temp as NSString).appendingPathComponent($0) }
        guard destination.copyItemsIn(paths: paths, move: false) else { return }
        if move {
            // copyItemsOut killed the selection, so the rows captured before the copy are used.
            source.deleteItems(rowIndices: rowIndices, toTrash: false, confirm: false)
        }
    }

    /// Reduce_Path_To_RealFileSystemPath (App.cpp:420-442): cut `path` back to the nearest folder
    /// that exists on disk (following links), with a trailing "/"; "/" when nothing is left.
    static func realFileSystemFolder(_ path: String) -> String {
        var current = path
        while current.count > 1, current.hasSuffix("/") { current.removeLast() }
        let manager = FileManager.default
        while !current.isEmpty, current != "/" {
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: current, isDirectory: &isDirectory), isDirectory.boolValue {
                return current + "/"
            }
            current = (current as NSString).deletingLastPathComponent
        }
        return "/"
    }

    /// CompareFileNames(a, b) == 0 for two file-system folder paths, on the volume of `b`.
    static func samePath(_ a: String, _ b: String) -> Bool {
        let x = a.hasSuffix("/") ? a : a + "/"
        let y = b.hasSuffix("/") ? b : b + "/"
        if SZFolder.volumeIsCaseSensitive(atPath: b) { return x == y }
        return x.compare(y, options: .caseInsensitive) == .orderedSame
    }

    func otherPanel(of panel: PanelViewController) -> PanelViewController? {
        guard numPanels == 2 else { return nil }
        return panels.first { $0 !== panel }
    }

    // MARK: - Menu commands owned by the window (both panels are needed)

    @objc func fileCopyTo(_ sender: Any?) { performCopyOrMove(move: false, copyToSame: false) }   // IDM_COPY_TO 546
    @objc func fileMoveTo(_ sender: Any?) { performCopyOrMove(move: true, copyToSame: false) }    // IDM_MOVE_TO 547
}

// MARK: - The frozen OperationContext contract (Mac/App/Support/OperationContext.swift)

extension MainWindowController: OperationContextProviding {

    func currentOperationContext() -> OperationContext? {
        focusedPanel.operationContext(rowIndices: focusedPanel.operatedRowIndices())
    }

    func refreshAfterOperation() {
        focusedPanel.refreshAfterOperation()
    }

    func refreshAllPanels() {
        for panel in panels { panel.refreshAfterOperation() }
    }
}

extension PanelViewController {

    /// The frozen `OperationContext` for an explicit set of this panel's rows. `ActiveContext`
    /// hands commands the focused panel's operated items; the panel uses this when it has to
    /// name the rows itself -- Open Outside of several archive members, one at a time.
    func operationContext(rowIndices: [Int]) -> OperationContext? {
        guard let snapshot, let folder = currentFolderForContext() else { return nil }
        let picked = rowIndices.filter { $0 >= 0 && $0 < rows.count }.map { rows[$0] }
        let window = hostWindow
        let controller = window?.windowController as? MainWindowController
        return OperationContext(folder: folder,
                                displayPath: snapshot.fullPath,
                                isArchive: snapshot.isArchive,
                                isFileSystem: snapshot.isFileSystem,
                                indices: picked.map { $0.engineIndex },
                                names: picked.map { $0.name },
                                paths: snapshot.isFileSystem ? picked.map { $0.fullPath } : [],
                                folderPath: snapshot.isFileSystem ? snapshot.fullPath : "",
                                otherPanelPath: controller?.otherPanel(of: self)?.snapshot?.fullPath,
                                window: window)
    }
}
