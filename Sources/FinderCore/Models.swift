import Foundation

public enum Kind: String, Codable, CaseIterable, Sendable { case file, folder, app }

public struct Entry: Codable, Equatable, Sendable {
    public let path: String
    public let kind: Kind
    public let modified: Date
    public let device: Int32
    public let inode: UInt64
    public var name: String { (path as NSString).lastPathComponent }
    public var url: URL { URL(fileURLWithPath: path, isDirectory: kind != .file) }
    public init(path: String, kind: Kind = .file, modified: Date = Date(), device: Int32 = 0, inode: UInt64 = 0) {
        self.path = path; self.kind = kind; self.modified = modified; self.device = device; self.inode = inode
    }
}

public struct Scope: Equatable, Codable, Sendable {
    public var roots: [String]
    public var exclusions: [String]
    public var applications: Bool
    public static let appRoots = ["/Applications", "/System/Applications"]
    public init(roots: [String] = [NSHomeDirectory()], exclusions: [String] = [], applications: Bool = true) {
        self.roots = roots; self.exclusions = exclusions; self.applications = applications
    }
}

public struct ScanResult: Sendable {
    public var entries: [Entry]
    public var issues: [String]
    public init(entries: [Entry] = [], issues: [String] = []) {
        self.entries = entries; self.issues = issues
    }
}

public struct Query: Equatable, Sendable {
    public var text: String
    public var kind: Kind?
    public var folder: String?
    public var since: Date?
    public init(text: String = "", kind: Kind? = nil, folder: String? = nil, since: Date? = nil) {
        self.text = text; self.kind = kind; self.folder = folder; self.since = since
    }
}
