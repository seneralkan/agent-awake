import Foundation

/// Reads append-only `.jsonl` files incrementally: each call returns only the complete lines written since the last
/// call. A file that was replaced (trimmed by the hook script) or shrank is read again from the start.
final class EventLogReader {
    private var offsets: [String: (inode: Int, offset: UInt64)] = [:]

    /// New complete lines of `file` since the last call (a trailing half-written line waits for the next call).
    func newLines(in file: URL) -> [Substring] {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            offsets[file.path] = nil
            return []
        }
        defer { try? handle.close() }
        let inode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int) ?? 0
        let size = (try? handle.seekToEnd()) ?? 0
        var offset = offsets[file.path].flatMap { $0.inode == inode ? $0.offset : nil } ?? 0
        if size < offset { offset = 0 }
        guard size > offset else { return [] }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = data[data.startIndex...lastNewline]
        offsets[file.path] = (inode, offset + UInt64(complete.count))
        return String(decoding: complete, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
    }

    /// Forgets the read position (the file was deleted).
    func forget(_ file: URL) { offsets[file.path] = nil }
}
