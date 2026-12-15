import Darwin
import Foundation

public enum FileScanner {
    /// Lexical only: an event for a deleted file must still reach the index.
    public static func allows(_ path: String, in scope: Scope) -> Bool {
        Policy(scope).allows(clean(path))
    }

    public static func scan(
        _ scope: Scope, under paths: [String]? = nil,
        progress: ((Int) -> Void)? = nil, cancelled: () -> Bool = { false }
    ) -> ScanResult {
        let policy = Policy(scope)
        var result = ScanResult()
        func record(_ error: Error, at path: String) {
            // A delete or rename racing a scan is normal, but a missing configured
            // root on a full scan is a coverage problem.
            if let code = (error as? POSIXError)?.code, code == .ENOENT || code == .ENOTDIR {
                if paths != nil || !policy.roots.contains(path) { return }
            }
            result.issues.append(path)
        }

        func visit(_ path: String, name: String, parent: Int32, appsOnly: Bool, isRoot: Bool = false) {
            do {
                guard let info = try metadata(parent, name) else { return }
                let kind = kindOf(name, info)
                if (!isRoot || kind != .folder) && (!appsOnly || kind == .app) {
                    result.entries.append(Entry(path: path, kind: kind, modified: modificationDate(info),
                                                device: info.st_dev, inode: info.st_ino))
                    if result.entries.count.isMultiple(of: 512) { progress?(result.entries.count) }
                }
                guard kind == .folder, !cancelled() else { return }
                let fd = try openDirectory(parent, name, info)
                guard let stream = fdopendir(fd) else {
                    let error = posixError()
                    close(fd)
                    throw error
                }
                defer { closedir(stream) } // fdopendir takes ownership of fd.
                while !cancelled() {
                    errno = 0
                    guard let item = readdir(stream) else {
                        if errno != 0 { throw posixError() }
                        break
                    }
                    guard let child = fileName(item), !Policy.skips(child) else { continue }
                    let childPath = path + "/" + child
                    guard !policy.excluded(childPath) else { continue }
                    visit(childPath, name: child, parent: fd, appsOnly: appsOnly || policy.appRoots.contains(childPath))
                }
            } catch { record(error, at: path) }
        }

        // Visit shallower starts first. Old and new case spellings can resolve to the
        // same directory entry, so test for overlap after looking up the actual name.
        var starts = Set<String>()
        for raw in paths ?? policy.roots {
            if cancelled() { return result }
            let path = clean(raw)
            if policy.allows(path) { starts.insert(path) }
        }
        var visited = Set<String>()
        for parts in starts.map(components).sorted(by: { $0.count < $1.count }) {
            if cancelled() { break }
            do {
                guard let item = try policy.locate(parts, resolveNames: paths != nil) else { continue }
                defer { close(item.parent) }
                guard visited.insert(item.path).inserted else { continue }
                var ancestor = ""
                if visited.count > 1 && components(item.path).dropLast().contains(where: {
                    ancestor += "/" + $0
                    return visited.contains(ancestor)
                }) { continue }
                let isRoot = !policy.roots.contains { $0 != item.path && within(item.path, $0) }
                visit(item.path, name: item.name, parent: item.parent, appsOnly: policy.appsOnly(item.path), isRoot: isRoot)
            } catch { record(error, at: "/" + parts.joined(separator: "/")) }
        }
        if result.entries.isEmpty || !result.entries.count.isMultiple(of: 512) { progress?(result.entries.count) }
        return result
    }

    /// An existing, accessible event path in its on-disk spelling. Deleted paths still pass `allows`.
    static func currentPath(_ path: String, in scope: Scope) -> String? {
        let policy = Policy(scope), path = clean(path)
        guard policy.allows(path), let item = try? policy.locate(components(path), resolveNames: true) else { return nil }
        defer { close(item.parent) }
        guard (try? metadata(item.parent, item.name)) != nil else { return nil }
        return item.path
    }

    public static func valid(_ entry: Entry, in scope: Scope) -> Bool {
        validate(entry, in: scope, forPicker: false)
    }

    /// Preselection requires the same regular file and modification time, with no aliases or extra links.
    public static func validForPicker(_ entry: Entry, in scope: Scope) -> Bool {
        entry.kind == .file && validate(entry, in: scope, forPicker: true)
    }

    private static func validate(_ entry: Entry, in scope: Scope, forPicker: Bool) -> Bool {
        let policy = Policy(scope)
        guard policy.allows(entry.path), !policy.appsOnly(entry.path) || entry.kind == .app,
              let item = try? policy.locate(components(entry.path), resolveNames: true) else { return false }
        defer { close(item.parent) }
        guard item.path == entry.path, let info = try? metadata(item.parent, item.name),
              entry.device == info.st_dev, entry.inode == info.st_ino,
              entry.kind == kindOf(item.name, info) else { return false }
        guard forPicker else { return true }
        // Some packages are indexed as .file even though they are directories.
        return info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && entry.modified == modificationDate(info)
            && isNonAlias(item.parent, item.name)
    }

    private static func modificationDate(_ info: stat) -> Date {
        let stamp = info.st_mtimespec
        return Date(timeIntervalSince1970: Double(stamp.tv_sec) + Double(stamp.tv_nsec) / 1e9)
    }

    // Finder aliases are regular files. Check kIsAlias in the big-endian Finder
    // flags at offset 8 without opening the file or resolving its target.
    private static func isNonAlias(_ parent: Int32, _ name: String) -> Bool {
        var attrs = attrlist()
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_FNDRINFO)
        let header = MemoryLayout<UInt32>.size
        return withUnsafeTemporaryAllocation(byteCount: header + 32, alignment: 4) { bytes in
            guard getattrlistat(parent, name, &attrs, bytes.baseAddress, bytes.count, UInt(FSOPT_NOFOLLOW)) == 0,
                  Int(bytes.load(as: UInt32.self)) == bytes.count else { return false }
            return bytes[header + 8] & 0x80 == 0
        }
    }

    private static func clean(_ raw: String) -> String {
        var path = raw
        while path.utf8.last == 47 && path != "/" { path.removeLast() }
        return path
    }

    private static func components(_ path: String) -> [String] {
        // Split on the slash scalar even if the next filename begins with a combining mark.
        path.unicodeScalars.split(separator: "/").map(String.init)
    }

    private static func within(_ path: String, _ base: String) -> Bool {
        guard path.hasPrefix(base) else { return false }
        // A leading combining mark in the child can join the slash's grapheme.
        return path == base || path.dropFirst(base.count).utf8.first == 47
    }

    private struct Policy {
        private static let userLibrary = NSHomeDirectory() + "/Library"
        private static let skipped: Set<String> = [
            "node_modules", "__pycache__", "deriveddata", "caches", "cache", "pods", "carthage",
            "__macosx", "icon\r", "thumbs.db", "desktop.ini"
        ]
        let roots: [String]
        let appRoots: [String]
        let exclusions: [String]

        init(_ scope: Scope) {
            appRoots = scope.applications ? Scope.appRoots : []
            roots = scope.roots.map(clean).filter { $0.utf8.first == 47 && $0 != "/" } + appRoots
            let libraries = [Self.userLibrary] + roots.map { $0 + "/Library" }
            exclusions = (scope.exclusions + libraries).map { clean($0).lowercased() }.filter { !$0.isEmpty }
        }

        static func skips(_ name: String) -> Bool {
            name.utf8.first == 46 || skipped.contains(name.lowercased())
        }

        func appsOnly(_ path: String) -> Bool { appRoots.contains { within(path, $0) } }

        func excluded(_ path: String) -> Bool {
            let folded = path.lowercased()
            return exclusions.contains { $0 == "/" || within(folded, $0) }
        }

        func allows(_ path: String) -> Bool {
            guard path.utf8.first == 47, !path.utf8.contains(0), !path.contains("//"),
                  roots.contains(where: { within(path, $0) }), !excluded(path) else { return false }
            let names = components(path)
            return !names.contains(where: Self.skips) && !names.dropLast().contains(where: isPackage)
        }

        // Start at /, not at the supplied root: even an ancestor *above* a root may
        // be a symlink. Do not enumerate any siblings on the way to an event path.
        func locate(_ parts: [String], resolveNames: Bool) throws -> (parent: Int32, name: String, path: String)? {
            guard let leaf = parts.last else { return nil }
            var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard fd >= 0 else { throw posixError() }
            var prefix = ""
            var inScope = false
            defer { if fd >= 0 { close(fd) } }
            for part in parts.dropLast() {
                let name = try resolveNames && inScope ? diskName(fd, part) : part
                prefix += "/" + name
                inScope = inScope || roots.contains(prefix)
                guard let info = try metadata(fd, name, checkHidden: inScope), isDirectory(info) else { return nil }
                let next = try openDirectory(fd, name, info)
                close(fd)
                fd = next
            }
            let name = try resolveNames && inScope ? diskName(fd, leaf) : leaf
            let path = prefix + "/" + name
            guard !resolveNames || allows(path) else { return nil }
            let parent = fd
            fd = -1 // Transfer ownership to the caller.
            return (parent, name, path)
        }
    }

    private static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "pkg", "kext", "xpc", "prefpane", "qlgenerator",
        "photoslibrary", "photolibrary", "musiclibrary", "imovielibrary", "fcpbundle", "rtfd", "pages",
        "numbers", "key", "band", "logicx", "playground", "xcodeproj", "xcworkspace", "xcarchive", "sparsebundle"
    ]

    private static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    private static func kindOf(_ name: String, _ info: stat) -> Kind {
        guard isDirectory(info) else { return .file }
        if name.lowercased().hasSuffix(".app") { return .app }
        return isPackage(name) ? .file : .folder
    }

    private static func isDirectory(_ info: stat) -> Bool { info.st_mode & S_IFMT == S_IFDIR }

    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    /// Only single dirent names are passed to *at calls. Never open regular files or
    /// descend into dataless placeholders, which could materialize cloud content.
    private static func metadata(_ parent: Int32, _ name: String, checkHidden: Bool = true) throws -> stat? {
        var info = stat()
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        guard info.st_mode & S_IFMT == S_IFREG || isDirectory(info),
              info.st_flags & UInt32(SF_DATALESS) == 0,
              !checkHidden || info.st_flags & UInt32(UF_HIDDEN) == 0 else { return nil }
        let mode = isDirectory(info) ? R_OK | X_OK : R_OK
        guard faccessat(parent, name, mode, AT_SYMLINK_NOFOLLOW) == 0 else { throw posixError() }
        return info
    }

    private static func openDirectory(_ parent: Int32, _ name: String, _ expected: stat) throws -> Int32 {
        let fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw posixError() }
        var current = stat()
        guard fstat(fd, &current) == 0, current.st_dev == expected.st_dev, current.st_ino == expected.st_ino else {
            close(fd)
            throw POSIXError(.ESTALE)
        }
        return fd
    }

    // fstatat accepts stale case variants on APFS. Ask for this directory entry's
    // name, not the inode's path: another hard link is a separate search result.
    private static func diskName(_ parent: Int32, _ name: String) throws -> String {
        var attrs = attrlist()
        attrs.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrs.commonattr = attrgroup_t(ATTR_CMN_NAME)
        let header = MemoryLayout<UInt32>.size, reference = MemoryLayout<attrreference_t>.size
        return try withUnsafeTemporaryAllocation(byteCount: header + reference + Int(PATH_MAX), alignment: 4) { bytes in
            guard getattrlistat(parent, name, &attrs, bytes.baseAddress, bytes.count, UInt(FSOPT_NOFOLLOW)) == 0
            else { throw posixError() }
            let size = Int(bytes.load(as: UInt32.self))
            guard size >= header + reference, size <= bytes.count else { throw POSIXError(.EIO) }
            let ref = bytes.load(fromByteOffset: header, as: attrreference_t.self)
            let start = header + Int(ref.attr_dataoffset), end = start + Int(ref.attr_length)
            guard start >= header + reference, end > start + 1, end <= size, bytes[end - 1] == 0,
                  let actual = String(bytes: bytes[start..<(end - 1)], encoding: .utf8),
                  !actual.utf8.contains(0), !actual.utf8.contains(47), actual != ".", actual != ".."
            else { throw POSIXError(.EIO) }
            return actual
        }
    }

    private static func fileName(_ item: UnsafeMutablePointer<dirent>) -> String? {
        let length = Int(item.pointee.d_namlen)
        return withUnsafeBytes(of: &item.pointee.d_name) { bytes in
            String(bytes: bytes.prefix(length), encoding: .utf8)
        }
    }
}
