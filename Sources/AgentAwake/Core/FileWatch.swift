import CoreServices
import Foundation

/// Watches folders (recursively, file-level) with FSEvents and calls `handler` on the main actor, coalesced by
/// `latency`. Appends to existing files are seen, which a folder `DispatchSource` would miss.
@MainActor
final class FileWatch {
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private var paths: [URL] = []
    private let latency: CFTimeInterval
    private let handler: @MainActor () -> Void

    init(paths: [URL], latency: CFTimeInterval = 0.3, handler: @escaping @MainActor () -> Void) {
        self.latency = latency
        self.handler = handler
        refreshPaths(paths)
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    /// Restarts the stream when the set of folders changed (e.g. `~/.codex/sessions` appeared).
    func refreshPaths(_ new: [URL]) {
        guard new.map(\.path) != paths.map(\.path) else { return }
        stop()
        paths = new
        guard !new.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watch = Unmanaged<FileWatch>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watch.handler() }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(nil, callback, &context, new.map(\.path) as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
