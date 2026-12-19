// CopyMoveDialog.swift -- CCopyDialog / IDD_COPY 96 (CopyDialog.cpp/.rc), built in code.
// Parity: 01b-fm-dialogs-settings.md 4.5. 320 x 144 du, resizable (OnSize stretches the combo
// and the info text); the .rc caption "Copy" is replaced by Title (IDS_COPY 6000 / IDS_MOVE 6001).
// Label IDT_COPY 100 = IDS_COPY_TO 6002 / IDS_MOVE_TO 6003, the edit combo IDC_COPY 101 lists
// the CopyHistory and starts with Value, "..." IDB_COPY_SET_PATH 102 browses for a folder, and
// IDT_COPY_INFO 103 (SS_NOPREFIX | SS_LEFTNOWORDWRAP) shows at most kCopyDialog_NumInfoLines
// = 11 lines of Info (CopyDialog.h:11). OnOK (:99-103) reads the edit text back untrimmed.
//
// macOS addition (docs/parity.md, "Extract from an open archive"): when the items are extracted
// out of an archive, the Extract dialog's sub-folder row -- IDX_EXTRACT_NAME_ENABLE 131 with
// IDE_EXTRACT_NAME 130 (ExtractDialog.rc) -- is added under the path combo, checked by default
// and filled with the archive's GetSubFolderNameForExtract name. The info text moves down by
// that row and the dialog grows by the same 20 DLU.

import AppKit

/// The Copy / Move destination dialog. Main thread only.
enum CopyMoveDialog {

    /// `move` picks the Move titles, `info` is the pre-formatted multi-line info text.
    /// Returns the typed destination path, or nil when cancelled.
    static func run(move: Bool, value: String, history: [String], info: String,
                    parent: NSWindow?) -> String? {
        // IDD_COPY 96: Title = IDS_COPY 6000 "Copy" / IDS_MOVE 6001 "Move" (App.cpp); IDT_COPY 100:
        // IDS_COPY_TO 6002 "Copy to:" / IDS_MOVE_TO 6003 "Move to:".
        run(title: move ? Lang.text(6001, "Move") : Lang.text(6000, "Copy"),
            label: move ? Lang.text(6003, "Move to:") : Lang.text(6002, "Copy to:"),
            value: value, history: history, info: info, parent: parent)
    }

    /// The same dialog with another caption and label: Combine (IDS_COMBINE 7400 + the first
    /// part's name, IDS_COMBINE_TO 7401, PanelSplitFile.cpp:412-492).
    static func run(title: String, label: String, value: String, history: [String], info: String,
                    parent: NSWindow?) -> String? {
        let dialog = CopyMoveDialogController(title: title, label: label, value: value, history: history,
                                              info: info, folderName: nil, parent: parent)
        return dialog.run()?.path
    }

    /// The Copy dialog for items extracted out of an archive, with the sub-folder row (see the
    /// file comment). `path` is the combo's text as typed; `folderName` is the trimmed name when
    /// the box is checked and the name is not empty, else nil.
    static func runExtract(value: String, history: [String], info: String, folderName: String,
                           parent: NSWindow?) -> (path: String, folderName: String?)? {
        let dialog = CopyMoveDialogController(title: Lang.text(6000, "Copy"), label: Lang.text(6002, "Copy to:"),
                                              value: value, history: history, info: info,
                                              folderName: folderName, parent: parent)
        return dialog.run()
    }
}

private final class CopyMoveDialogController: NSObject {

    /// kCopyDialog_NumInfoLines (CopyDialog.h:11)
    private static let numInfoLines = 11

    private let window: NSWindow
    private let combo = WinComboBox()                  // IDC_COPY 101 (MY_COMBO_WITH_EDIT)
    private let nameEnableBox = DialogKit.checkbox("", target: nil, action: nil)   // IDX_EXTRACT_NAME_ENABLE 131
    private let nameField = NSTextField()               // IDE_EXTRACT_NAME 130
    private let hasNameRow: Bool
    private var result: (path: String, folderName: String?)?

    /// The sub-folder row's height: from the Extract dialog's name edit (y 40) to its path-mode
    /// label (y 60), 20 DLU.
    private static let nameRowDLU = 20

    init(title: String, label: String, value: String, history: [String], info: String,
         folderName: String?, parent: NSWindow?) {
        hasNameRow = folderName != nil
        window = DialogKit.window(title: title, resizable: true)
        super.init()

        // CopyDialog.cpp:30-32: AddString(Strings[i]) + SetText(Value).
        combo.isEditable = true
        combo.completes = true
        combo.usesDataSource = false
        combo.numberOfVisibleItems = 12
        if !history.isEmpty { combo.addItems(withObjectValues: history) }
        combo.stringValue = value

        // IDD_COPY 96 (CopyDialog.rc): 336 x 160 DLU = 504 x 260 px, resizable; OnSize
        // (CopyDialog.cpp:38-68) keeps "..." at the right, stretches the combo and the info text,
        // and keeps OK / Cancel at the bottom right (dlgfeel).
        let rc = RcDialog(96)
        let form = RcFormView()
        form.add(DialogKit.label(label), rc, 100)                                // IDT_COPY 100
        form.add(combo, rc, 101)                                                 // IDC_COPY 101
        // IDB_COPY_SET_PATH 102: PUSHBUTTON "..." right of the combo.
        let dots = form.add(DialogKit.button("...", target: self, action: #selector(browseClicked)), rc, 102)
        // The sub-folder row (macOS addition): the Extract dialog's checkbox at x 8, y 42
        // (12 x 10 DLU) and its name edit at x 22, y 40, 14 DLU high, here as wide as the combo.
        let rowShift = hasNameRow ? DLU.y(Self.nameRowDLU) : 0
        let boxRect = NSRect(x: DLU.x(8), y: DLU.y(42), width: DLU.x(12), height: DLU.y(10))
        let nameX = DLU.x(22), nameY = DLU.y(40), nameHeight = DLU.y(14)
        if let folderName {
            nameEnableBox.state = .on
            nameEnableBox.target = self
            nameEnableBox.action = #selector(toggleName)
            nameField.stringValue = folderName
            form.addSubview(nameEnableBox)
            form.addSubview(nameField)
            RcPlace.check(nameEnableBox, boxRect)
            RcPlace.edit(nameField, NSRect(x: nameX, y: nameY, width: rc.rect(101).maxX - nameX, height: nameHeight))
            form.tabStop(nameEnableBox, rc, 102, after: true)
            form.tabStop(nameField, rc, 103)
        }
        // IDT_COPY_INFO 103 (SS_NOPREFIX | SS_LEFTNOWORDWRAP): at most kCopyDialog_NumInfoLines
        // lines, never wrapped, clipped at the right edge.
        let lines = info.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix(Self.numInfoLines)
        let infoField = RcPlace.makeLabel(lines.joined(separator: "\n"))
        // The info lines arrive bidi-isolated (PanelFormat.itemsInfo); a left-to-right base
        // keeps "Files: 1" in that order in Arabic or Hebrew too (`Bidi`, requests.md).
        Bidi.makeLeftToRight(infoField)
        form.add(infoField, rc, 103)
        infoField.cell?.wraps = false
        infoField.lineBreakMode = .byClipping
        // OK_CANCEL: OK is the default button, Cancel answers Escape.
        let ok = form.add(DialogKit.button(Lang.text(401, "OK"), target: self, action: #selector(okClicked), key: "\r"), rc, 1)
        let cancel = form.add(DialogKit.button(Lang.text(402, "Cancel"), target: self,
                                               action: #selector(cancelClicked), key: "\u{1b}"), rc, 2)
        let comboRect = rc.rect(101), dotsRect = rc.rect(102)
        var infoRect = rc.rect(103)
        infoRect.origin.y += rowShift
        if hasNameRow { RcPlace.label(infoField, infoRect) }
        let hasNameRow = self.hasNameRow
        form.onResize = { [combo, nameField] size in
            let mx = RcResize.mx
            let y = RcResize.bottomRightButtons([(cancel, rc.rect(2).size), (ok, rc.rect(1).size)], in: size)
            RcPlace.button(dots, NSRect(x: size.width - mx - dotsRect.width, y: dotsRect.minY,
                                        width: dotsRect.width, height: dotsRect.height))
            RcResize.setWidth(combo, size.width - mx - mx - dotsRect.width - mx, rect: comboRect)
            if hasNameRow {
                RcPlace.edit(nameField, NSRect(x: nameX, y: nameY, width: max(0, size.width - mx - dotsRect.width - mx - nameX),
                                               height: nameHeight))
            }
            RcPlace.label(infoField, NSRect(x: mx, y: infoRect.minY, width: size.width - 2 * mx,
                                            height: max(0, y - 2 - infoRect.minY)))
            infoField.cell?.wraps = false
            infoField.lineBreakMode = .byClipping
        }
        RcPlace.install(form, in: window, size: NSSize(width: rc.size.width, height: rc.size.height + rowShift),
                        parent: parent)
        window.initialFirstResponder = combo
    }

    /// Runs modally on the main thread; the whole value is selected first so typing replaces it.
    func run() -> (path: String, folderName: String?)? {
        window.makeKeyAndOrderFront(nil)
        combo.selectText(nil)
        DialogKit.runModal(for: window)
        window.orderOut(nil)
        return result
    }

    /// OnButtonSetPath (CopyDialog.cpp:84-97): MyBrowseForFolder(IDS_SET_FOLDER 6007, current
    /// text); the answer is a dir prefix and replaces the text.
    @objc private func browseClicked() {
        // IDS_SET_FOLDER has no built-in English string on Windows (01b §4.5); every call site
        // (Copy, Split, Combine, Link) uses the same fallback, the line of the English template
        // `Lang/en.ttt`.
        let title = Lang.text(6007, "Select destination folder.")
        guard let path = BrowseDialog.forFolder(title: title, initialPath: combo.stringValue, parent: window) else {
            return
        }
        combo.stringValue = path
    }

    /// OnButtonClicked IDX_EXTRACT_NAME_ENABLE (ExtractDialog.cpp:263-264): show / hide the edit.
    @objc private func toggleName() {
        nameField.isHidden = nameEnableBox.state != .on
    }

    @objc private func okClicked() {
        // OnOK: _path.GetText(Value), untrimmed; the name as ExtractDialog's OnOK reads it (Trim).
        var name: String?
        if hasNameRow, nameEnableBox.state == .on {
            let trimmed = nameField.stringValue.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { name = trimmed }
        }
        result = (combo.stringValue, name)
        NSApp.stopModal()
    }

    @objc private func cancelClicked() {
        result = nil
        NSApp.stopModal()
    }
}
