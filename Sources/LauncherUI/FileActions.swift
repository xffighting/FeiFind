import AppKit
import FinderCore

/// The menu captures an Entry, not a row number. Revalidate it here even if
/// an index refresh reordered the table while the menu was tracking.
@MainActor
final class FileActions {
    enum Outcome: Equatable { case handled, dismiss, copied, failed, stale, drag(URL) }

    var validate: ((Entry) -> Bool)?
    var favorite: ((Entry) -> Void)?
    var didOpen: ((Entry) -> Void)?
    var preview: ((URL) -> Void)?
    var share: ((URL) -> Void)?
    var open: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var reveal: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
    var pasteboard: () -> NSPasteboard = { .general }

    func perform(_ action: FileAction, on entry: Entry) -> Outcome {
        guard validate?(entry) == true else { return .stale }
        switch action {
        case .open:
            guard open(entry.url) else { return .failed }
            didOpen?(entry)
            return .dismiss
        case .reveal:
            reveal(entry.url)
            return .dismiss
        case .copyFile, .copyPath:
            let board = pasteboard()
            board.clearContents()
            let copied = action == .copyFile
                ? board.writeObjects([entry.url as NSURL])
                : board.setString(entry.path, forType: .string)
            return copied ? .copied : .failed
        case .preview:
            guard let preview else { return .failed }
            preview(entry.url)
        case .share:
            guard let share else { return .failed }
            share(entry.url)
        case .favorite:
            guard let favorite else { return .failed }
            favorite(entry)
        case .drag:
            return .drag(entry.url)
        }
        return .handled
    }
}
