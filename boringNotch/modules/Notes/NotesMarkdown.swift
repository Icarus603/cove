//
//  NotesMarkdown.swift
//  boringNotch
//
//  The Notes window's editor: a plain text view that shows Markdown as it is typed. The text stays exactly what was typed (the
//  marks are only dimmed, never hidden or rewritten), so the file is always the note. Headings, bold, italic, strike-through,
//  code, quotes, lists, checklists and links are styled here; a click on a checklist box ticks it, and Return in a list carries
//  the list on.
//

import AppKit
import SwiftUI

// MARK: - Styling

enum MarkdownStyle {
    static let baseSize: CGFloat = 14

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        // The patterns are fixed in this file; one that did not compile would be a bug to see at the first run.
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let heading = regex(#"^(#{1,6})[ \t]+"#)
    private static let quote = regex(#"^[ \t]*(>+)[ \t]?"#)
    private static let listMarker = regex(#"^[ \t]*([-*+]|\d{1,9}[.)])[ \t]+"#)
    static let checklist = regex(#"^([ \t]*)([-*+])[ \t]+(\[[ xX]\])[ \t]"#)
    private static let rule = regex(#"^[ \t]*([-*_])([ \t]*\1){2,}[ \t]*$"#)
    private static let code = regex(#"(`+)(.+?)\1"#)
    private static let bold = regex(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = regex(#"(?<![\*\w])(\*|_)(?![\s\*_])(.+?)(?<![\s\*_])\1(?![\*\w])"#)
    private static let strike = regex(#"(~~)(?=\S)(.+?)(?<=\S)~~"#)
    private static let image = regex(#"!\[([^\]]*)\]\(([^)\s]+)\)"#)
    private static let link = regex(#"(?<!!)\[([^\]]+)\]\(([^)\s]+)\)"#)
    private static let bareURL = regex(#"https?://[^\s<>)\]]+"#)

    static var accent: NSColor { NSColor.effectiveAccent }

    static func font(_ size: CGFloat = baseSize, bold: Bool = false, italic: Bool = false, mono: Bool = false) -> NSFont {
        var font = mono ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: bold ? .semibold : .regular)
                        : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    /// The paragraph look every line starts from.
    static var paragraph: NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.28
        style.paragraphSpacing = 3
        return style
    }

    /// The line ranges that are inside a fenced code block (the fences included).
    static func codeBlocks(in text: NSString) -> [NSRange] {
        var blocks: [NSRange] = []
        var start: Int?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]) { _, lineRange, enclosing, _ in
            let line = text.substring(with: lineRange).trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("```") || line.hasPrefix("~~~") else { return }
            if let from = start {
                blocks.append(NSRange(location: from, length: NSMaxRange(enclosing) - from))
                start = nil
            } else {
                start = enclosing.location
            }
        }
        if let from = start { blocks.append(NSRange(location: from, length: text.length - from)) }   // not closed: to the end
        return blocks
    }

    /// Styles the lines that `edited` touches (the whole text when nil). A text with a code fence in it is styled whole, because
    /// one fence typed or deleted changes the lines on both sides of it; `fencesBefore` says whether it had one before this edit,
    /// for the fence that has just been deleted. Returns whether the text has a fence now.
    @discardableResult
    static func apply(to storage: NSTextStorage, edited: NSRange? = nil, fencesBefore: Bool = false) -> Bool {
        let text = storage.string as NSString
        guard text.length > 0 else { return false }
        let blocks = codeBlocks(in: text)
        var range = NSRange(location: 0, length: text.length)
        if let edited, !fencesBefore, blocks.isEmpty {
            let start = min(edited.location, text.length)
            range = text.lineRange(for: NSRange(location: start, length: min(edited.length, text.length - start)))
        }
        storage.beginEditing()
        defer { storage.endEditing() }
        let dim = NSColor.tertiaryLabelColor
        storage.setAttributes([.font: font(), .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph], range: range)

        text.enumerateSubstrings(in: range, options: [.byLines, .substringNotRequired]) { _, lineRange, _, _ in
            if blocks.contains(where: { NSLocationInRange(lineRange.location, $0) }) {
                storage.addAttributes([.font: font(mono: true), .backgroundColor: NSColor.labelColor.withAlphaComponent(0.06)], range: lineRange)
                return
            }
            styleLine(storage, text: text, line: lineRange, dim: dim)
        }
        return !blocks.isEmpty
    }

    private static func styleLine(_ storage: NSTextStorage, text: NSString, line: NSRange, dim: NSColor) {
        guard line.length > 0 else { return }
        var body = line   // the part of the line that is not a leading mark, for the inline styles

        if let m = heading.firstMatch(in: text as String, options: [], range: line) {
            let level = m.range(at: 1).length
            let size = baseSize * [1.7, 1.45, 1.25, 1.12, 1.05, 1.0][level - 1]
            storage.addAttributes([.font: font(size, bold: true)], range: line)
            storage.addAttribute(.foregroundColor, value: dim, range: m.range)
            body = NSRange(location: NSMaxRange(m.range), length: NSMaxRange(line) - NSMaxRange(m.range))
        } else if rule.firstMatch(in: text as String, options: [], range: line) != nil {
            storage.addAttribute(.foregroundColor, value: dim, range: line)
            return
        } else if let m = quote.firstMatch(in: text as String, options: [], range: line) {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: line)
            storage.addAttribute(.foregroundColor, value: dim, range: m.range)
            body = NSRange(location: NSMaxRange(m.range), length: NSMaxRange(line) - NSMaxRange(m.range))
        } else if let m = checklist.firstMatch(in: text as String, options: [], range: line) {
            let box = m.range(at: 3)
            let done = text.substring(with: box).lowercased() == "[x]"
            storage.addAttributes([.foregroundColor: accent, .font: font(bold: true, mono: true)], range: NSRange(location: m.range(at: 2).location, length: NSMaxRange(box) - m.range(at: 2).location))
            let restStart = NSMaxRange(m.range)
            body = NSRange(location: restStart, length: NSMaxRange(line) - restStart)
            if done, body.length > 0 {
                storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: NSColor.secondaryLabelColor], range: body)
            }
        } else if let m = listMarker.firstMatch(in: text as String, options: [], range: line) {
            storage.addAttributes([.foregroundColor: accent, .font: font(bold: true)], range: m.range(at: 1))
            body = NSRange(location: NSMaxRange(m.range), length: NSMaxRange(line) - NSMaxRange(m.range))
        }
        guard body.length > 0 else { return }
        styleInline(storage, text: text, in: body, dim: dim)
    }

    private static func traits(_ storage: NSTextStorage, in range: NSRange, bold: Bool = false, italic: Bool = false) {
        storage.enumerateAttribute(.font, in: range, options: []) { value, sub, _ in
            var font = (value as? NSFont) ?? MarkdownStyle.font()
            if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
            if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
            storage.addAttribute(.font, value: font, range: sub)
        }
    }

    private static func styleInline(_ storage: NSTextStorage, text: NSString, in range: NSRange, dim: NSColor) {
        let string = text as String
        // Code first: what is inside backticks is left as it is, whatever marks it has.
        var literal: [NSRange] = []
        for m in code.matches(in: string, options: [], range: range) {
            literal.append(m.range)
            storage.addAttributes([.font: font(mono: true), .backgroundColor: NSColor.labelColor.withAlphaComponent(0.08)], range: m.range)
            storage.addAttribute(.foregroundColor, value: dim, range: m.range(at: 1))
        }
        func free(_ r: NSRange) -> Bool { !literal.contains { NSIntersectionRange($0, r).length > 0 } }

        for m in bold.matches(in: string, options: [], range: range) where free(m.range) {
            traits(storage, in: m.range, bold: true)
            storage.addAttribute(.foregroundColor, value: dim, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: dim, range: NSRange(location: NSMaxRange(m.range) - m.range(at: 1).length, length: m.range(at: 1).length))
        }
        for m in italic.matches(in: string, options: [], range: range) where free(m.range) {
            traits(storage, in: m.range, italic: true)
            storage.addAttribute(.foregroundColor, value: dim, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: dim, range: NSRange(location: NSMaxRange(m.range) - 1, length: 1))
        }
        for m in strike.matches(in: string, options: [], range: range) where free(m.range) {
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: m.range(at: 2))
            storage.addAttribute(.foregroundColor, value: dim, range: m.range(at: 1))
            storage.addAttribute(.foregroundColor, value: dim, range: NSRange(location: NSMaxRange(m.range) - 2, length: 2))
        }
        var linked: [NSRange] = []
        for m in image.matches(in: string, options: [], range: range) where free(m.range) {
            linked.append(m.range)
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: m.range)
        }
        for m in link.matches(in: string, options: [], range: range) where free(m.range) {
            linked.append(m.range)
            let label = m.range(at: 1)
            if let url = URL(string: text.substring(with: m.range(at: 2))) {
                storage.addAttributes([.link: url, .foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue], range: label)
            }
            // [ ] ( )  and the address are marks.
            storage.addAttribute(.foregroundColor, value: dim, range: NSRange(location: label.location - 1, length: 1))
            let tail = NSRange(location: NSMaxRange(label), length: NSMaxRange(m.range) - NSMaxRange(label))
            storage.addAttribute(.foregroundColor, value: dim, range: tail)
        }
        for m in bareURL.matches(in: string, options: [], range: range) where free(m.range) && !linked.contains(where: { NSIntersectionRange($0, m.range).length > 0 }) {
            if let url = URL(string: text.substring(with: m.range)) {
                storage.addAttributes([.link: url, .foregroundColor: accent, .underlineStyle: NSUnderlineStyle.single.rawValue], range: m.range)
            }
        }
    }
}

// MARK: - The text view

final class MarkdownTextView: NSTextView {
    /// The widest the column of text gets: in a wide window it stays a comfortable measure, in the middle, instead of running
    /// from edge to edge.
    static let columnWidth: CGFloat = 720

    override func layout() {
        super.layout()
        let inset = max(30, (bounds.width - Self.columnWidth) / 2)
        if abs(textContainerInset.width - inset) > 0.5 { textContainerInset = NSSize(width: inset, height: textContainerInset.height) }
    }

    // A click on a checklist's box ticks it. The box is found from where the click lands, so the rest of the line is still text.
    override func mouseDown(with event: NSEvent) {
        let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        guard isEditable, let change = Self.checkboxToggle(in: string, clickedAt: index) else { return super.mouseDown(with: event) }
        if shouldChangeText(in: change.range, replacementString: change.replacement) {
            replaceCharacters(in: change.range, with: change.replacement)
            didChangeText()
        }
    }

    /// What a click at character `index` changes, if it lands on a checklist's box: the one character between the brackets.
    static func checkboxToggle(in string: String, clickedAt index: Int) -> (range: NSRange, replacement: String)? {
        let text = string as NSString
        guard text.length > 0, index >= 0, index <= text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: min(index, text.length - 1), length: 0))
        guard let m = MarkdownStyle.checklist.firstMatch(in: string, options: [], range: line) else { return nil }
        let box = m.range(at: 3)
        // The marker, the box and the space after it; a click on the text beyond is a click in the text.
        let hit = NSRange(location: m.range(at: 2).location, length: NSMaxRange(box) - m.range(at: 2).location + 1)
        guard NSLocationInRange(index, hit) else { return nil }
        let done = text.substring(with: box).lowercased() == "[x]"
        return (NSRange(location: box.location + 1, length: 1), done ? " " : "x")
    }

    // Return in a list: the next line begins with the next marker; Return on an empty item ends the list.
    override func insertNewline(_ sender: Any?) {
        let text = string as NSString
        let selection = selectedRange()
        guard selection.length == 0, text.length > 0 else { return super.insertNewline(sender) }
        var line = text.lineRange(for: NSRange(location: min(selection.location, text.length), length: 0))
        if line.length > 0, text.character(at: NSMaxRange(line) - 1) == 10 { line.length -= 1 }
        guard let item = Self.listItem(in: text.substring(with: line)), selection.location - line.location >= item.markerLength else {
            return super.insertNewline(sender)
        }
        if item.next.isEmpty {
            // An item with nothing in it: the marker goes, and the list is over.
            if shouldChangeText(in: line, replacementString: "") {
                replaceCharacters(in: line, with: "")
                didChangeText()
            }
            return
        }
        // Return in the middle of an item splits it; the marker goes at the start of what follows.
        insertText("\n" + item.next, replacementRange: selection)
    }

    private static let bullet = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+]|(\d{1,9})([.)]))[ \t]+"#)

    /// For a line that is a list item: how long its marker is, and the marker the next line starts with ("" when the item is
    /// empty, so the list ends there). Nil for any other line.
    static func listItem(in line: String) -> (markerLength: Int, next: String)? {
        let s = line as NSString
        let all = NSRange(location: 0, length: s.length)
        if let m = MarkdownStyle.checklist.firstMatch(in: line, options: [], range: all) {
            let empty = s.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces).isEmpty
            return (NSMaxRange(m.range), empty ? "" : s.substring(with: m.range(at: 1)) + s.substring(with: m.range(at: 2)) + " [ ] ")
        }
        guard let m = bullet.firstMatch(in: line, options: [], range: all) else { return nil }
        if s.substring(from: NSMaxRange(m.range)).trimmingCharacters(in: .whitespaces).isEmpty { return (NSMaxRange(m.range), "") }
        let indent = s.substring(with: m.range(at: 1))
        if m.range(at: 3).location != NSNotFound, let n = Int(s.substring(with: m.range(at: 3))) {
            return (NSMaxRange(m.range), indent + "\(n + 1)" + s.substring(with: m.range(at: 4)) + " ")
        }
        return (NSMaxRange(m.range), indent + s.substring(with: m.range(at: 2)) + " ")
    }
}

// MARK: - SwiftUI

/// The editor for one note. Switching to another note loads it into the same view; the text typed goes back through `onChange`.
struct MarkdownEditor: NSViewRepresentable {
    let noteID: UUID
    let text: String
    var editable = true
    let onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        // The classic text system, put together by hand: with the default one the text of a note put into a view that has not yet been
        // sized stays blank until something makes the view lay itself out again (a scroll, a click), which is what a reader sees as the
        // note being missing when the window opens.
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        // The width a note is first laid out at, before the window has given the view its own: close to the real one, so what is shown
        // at once is what stays.
        let container = NSTextContainer(size: NSSize(width: max(scroll.contentSize.width, MarkdownTextView.columnWidth), height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        let view = MarkdownTextView(frame: NSRect(origin: .zero, size: scroll.contentSize), textContainer: container)
        view.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainerInset = NSSize(width: 30, height: 22)
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.font = MarkdownStyle.font()
        view.defaultParagraphStyle = MarkdownStyle.paragraph
        view.typingAttributes = [.font: MarkdownStyle.font(), .foregroundColor: NSColor.labelColor, .paragraphStyle: MarkdownStyle.paragraph]
        view.insertionPointColor = NSColor.effectiveAccent
        view.linkTextAttributes = [.foregroundColor: NSColor.effectiveAccent, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        view.delegate = context.coordinator
        scroll.documentView = view
        context.coordinator.view = view
        // The note goes in now, laid out and styled, so the first frame of the window already has it.
        context.coordinator.noteID = noteID
        context.coordinator.onChange = onChange
        view.isEditable = editable
        context.coordinator.load(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = context.coordinator.view else { return }
        let coordinator = context.coordinator
        coordinator.onChange = onChange
        view.isEditable = editable
        if coordinator.noteID != noteID {
            coordinator.noteID = noteID
            coordinator.load(text)
            view.undoManager?.removeAllActions()
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.scrollToBeginningOfDocument(nil)
        } else if view.string != text, !coordinator.isTyping {
            // The text changed from outside (the file was edited elsewhere): shown as it is now, keeping the cursor where it was.
            let selection = view.selectedRange()
            coordinator.load(text)
            view.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
        weak var view: MarkdownTextView?
        var noteID: UUID?
        var onChange: (String) -> Void = { _ in }
        /// True while a change made by typing is on its way back through the store.
        var isTyping = false

        /// Whether the text had a code fence when it was last styled.
        private var hadFences = false

        /// What was changed since the styling last ran: a paste of several lines changes more than the line the cursor ends on.
        private var changedRange: NSRange?

        func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
            guard editedMask.contains(.editedCharacters) else { return }
            changedRange = changedRange.map { NSUnionRange($0, editedRange) } ?? editedRange
        }

        func load(_ text: String) {
            guard let view, let storage = view.textStorage else { return }
            storage.delegate = self
            view.string = text
            hadFences = MarkdownStyle.apply(to: storage)
            changedRange = nil
            // Shown at once: laid out and drawn now, not whenever the view next happens to be.
            if let container = view.textContainer { view.layoutManager?.ensureLayout(for: container) }
            view.needsDisplay = true
        }

        func textDidChange(_ notification: Notification) {
            guard let view, let storage = view.textStorage else { return }
            hadFences = MarkdownStyle.apply(to: storage, edited: changedRange, fencesBefore: hadFences)
            changedRange = nil
            view.typingAttributes = [.font: MarkdownStyle.font(), .foregroundColor: NSColor.labelColor, .paragraphStyle: MarkdownStyle.paragraph]
            isTyping = true
            onChange(view.string)
            DispatchQueue.main.async { [weak self] in self?.isTyping = false }
        }
    }
}
