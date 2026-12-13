import Foundation
import CryptoKit
import Darwin

/// Files contain personal paths. Never silently fall back to another directory.
public struct Storage: Sendable {
    public let directory: URL
    var config: URL { directory.appendingPathComponent("preferences.json") }
    var index: URL { directory.appendingPathComponent("index.v1") }
    public init(_ directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/FeiFind", isDirectory: true)) {
        self.directory = directory
    }

    private func prepare() throws {
        if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw CocoaError(.fileWriteUnknown) }
        let fd = open(directory.path, O_DIRECTORY | O_NOFOLLOW_ANY | O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), fchmod(fd, 0o700) == 0 else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }
    private func read(_ url: URL) throws -> Data? {
        try prepare()
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? stream.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_nlink == 1, fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileReadNoPermission) }
        return try stream.readToEnd() ?? Data()
    }
    private func write(_ data: Data, to url: URL) throws {
        try prepare()
        let temporary = directory.appendingPathComponent(".write-" + UUID().uuidString)
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let stream = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? stream.close() }
        do {
            try stream.write(contentsOf: data)
            guard rename(temporary.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            unlink(temporary.path)
            throw error
        }
    }
    public func preferences() throws -> Preferences {
        guard let data = try read(config) else { return Preferences() }
        return try JSONDecoder().decode(Preferences.self, from: data)
    }
    public func save(_ preferences: Preferences) throws {
        try write(JSONEncoder().encode(preferences), to: config)
    }
    private struct Cache: Codable {
        let scope: Scope
        let entries: [Entry]
    }
    public func cache(_ entries: [Entry], scope: Scope) throws {
        var bytes = try JSONEncoder().encode(Cache(scope: scope, entries: entries))
        bytes.append(contentsOf: SHA256.hash(data: bytes))
        try write(bytes, to: index)
    }
    public func cached(_ scope: Scope) throws -> [Entry]? {
        guard let bytes = try read(index) else { return nil }
        let length = SHA256.byteCount
        let payload = bytes.dropLast(length)
        guard bytes.suffix(length).elementsEqual(SHA256.hash(data: payload)) else { throw CocoaError(.fileReadCorruptFile) }
        let cache = try JSONDecoder().decode(Cache.self, from: payload)
        return cache.scope == scope ? cache.entries : nil
    }
}
