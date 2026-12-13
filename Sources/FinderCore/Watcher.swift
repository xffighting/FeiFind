import Foundation
import CoreServices

/// Stream and callbacks are both confined to the main queue. The stream owns the sink.
final class Watcher {
    private class Sink {
        let receive: ([String]?) -> Void
        init(_ receive: @escaping ([String]?) -> Void) { self.receive = receive }
    }
    private var stream: FSEventStreamRef?
    func start(_ roots: [String], receive: @escaping ([String]?) -> Void) -> Bool {
        stop()
        guard !roots.isEmpty else { return false }
        let sink = Sink(receive)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(sink).toOpaque(),
            retain: { raw in _ = Unmanaged<Sink>.fromOpaque(raw!).retain(); return raw },
            release: { raw in Unmanaged<Sink>.fromOpaque(raw!).release() }, copyDescription: nil)
        let options = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes
        let created = withExtendedLifetime(sink) {
            FSEventStreamCreate(nil, { _, context, count, payload, flags, _ in
                guard let context else { return }
                let sink = Unmanaged<Sink>.fromOpaque(context).takeUnretainedValue()
                let recovery = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                    kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped)
                for i in 0..<count where flags[i] & recovery != 0 { sink.receive(nil); return }
                let paths = Unmanaged<NSArray>.fromOpaque(payload).takeUnretainedValue()
                sink.receive(paths as? [String])
            }, &context, roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.24, UInt32(options))
        }
        guard let created else { return false }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created); FSEventStreamRelease(created); return false
        }
        stream = created; return true
    }
    func stop() {
        if let stream {
            FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream)
            self.stream = nil
        }
    }
    deinit { stop() }
}
