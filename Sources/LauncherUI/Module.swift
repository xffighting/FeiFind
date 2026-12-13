import AppKit
import Carbon.HIToolbox
import FinderCore

enum FileAction: CaseIterable {
    case open, reveal, preview, copyFile, copyPath, favorite, share, drag
}

enum Shortcut: Equatable {
    case move(Int), file(FileAction), dismiss

    static func match(_ code: UInt16, _ flags: NSEvent.ModifierFlags,
                      composing: Bool = false, hasSelection: Bool = false) -> Shortcut? {
        guard !composing else { return nil }
        let modifiers = flags.intersection([.command, .option, .control, .shift])
        switch (Int(code), modifiers) {
        case (kVK_UpArrow, []): return .move(-1)
        case (kVK_DownArrow, []): return .move(1)
        case (kVK_Escape, []): return .dismiss
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): return .file(.open)
        case (kVK_Return, .command), (kVK_ANSI_KeypadEnter, .command): return .file(.reveal)
        case (kVK_ANSI_Y, .command): return .file(.preview)
        case (kVK_ANSI_C, .command) where !hasSelection: return .file(.copyFile)
        case (kVK_ANSI_C, [.command, .option]): return .file(.copyPath)
        default: return nil
        }
    }
}

struct Filters: Equatable {
    enum Period: Int, CaseIterable { case all = 0, today = 1, week = 7, month = 30 }
    var kind: Kind?
    var folder: String?
    var period: Period = .all

    func query(text: String, now: Date = Date(), calendar: Calendar = .current) -> Query {
        let since = period == .all ? nil : calendar.date(
            byAdding: .day, value: 1 - period.rawValue, to: calendar.startOfDay(for: now))
        return Query(text: text, kind: kind, folder: folder, since: since)
    }
}
