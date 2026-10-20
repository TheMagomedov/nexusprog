import Foundation

/// UIKit selections use UTF-16 offsets. Edits still remove complete graphemes,
/// including family emoji, flags and combining marks.
enum ComposerTextEditing {
    struct Result: Equatable {
        let text: String
        let selection: NSRange
    }

    static func replace(_ text: String, selection: NSRange?, with insertion: String) -> Result {
        let range = validRange(selection, in: text)
        let value = (text as NSString).replacingCharacters(in: range, with: insertion)
        return Result(text: value, selection: NSRange(
            location: range.location + insertion.utf16.count, length: 0
        ))
    }

    static func deleteBackward(_ text: String, selection: NSRange?) -> Result {
        let range = validRange(selection, in: text)
        if range.length > 0 { return replace(text, selection: range, with: "") }
        guard range.location > 0 else { return Result(text: text, selection: range) }
        let character = (text as NSString).rangeOfComposedCharacterSequence(at: range.location - 1)
        return replace(text, selection: character, with: "")
    }

    static func validRange(_ selection: NSRange?, in text: String) -> NSRange {
        let end = text.utf16.count
        guard let selection, selection.location != NSNotFound,
              selection.location >= 0, selection.length >= 0,
              selection.location <= end, selection.length <= end - selection.location,
              Range(selection, in: text) != nil
        else { return NSRange(location: end, length: 0) }
        return selection
    }
}
