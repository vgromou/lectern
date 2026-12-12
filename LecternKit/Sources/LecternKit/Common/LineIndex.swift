import Foundation

/// Maps UTF-8 byte offsets of a text to 1-based lines and UTF-16 columns.
///
/// Parsers in LecternKit work on UTF-8 bytes; the UI works with UTF-16 (`NSString`).
/// Columns are counted in UTF-16 code units, the same way the mockups (JavaScript) count them.
public struct LineIndex: Sendable {
    /// Byte offset of the first byte of every line.
    public let lineStarts: [Int]
    public let byteCount: Int

    public init(bytes: [UInt8]) {
        var starts = [0]
        starts.reserveCapacity(bytes.count / 32 + 1)
        // memchr keeps this fast on files of hundreds of megabytes, also in unoptimized builds.
        bytes.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            var p = UnsafeRawPointer(base)
            let end = p + buf.count
            while p < end, let hit = memchr(p, 0x0A, end - p) {
                let next = UnsafeRawPointer(hit) + 1
                starts.append(next - UnsafeRawPointer(base))
                p = next
            }
        }
        lineStarts = starts
        byteCount = bytes.count
    }

    public init(_ text: String) {
        self.init(bytes: Array(text.utf8))
    }

    public var lineCount: Int { lineStarts.count }

    /// 1-based line that contains `offset`.
    public func line(ofByte offset: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) >> 1
            if lineStarts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo + 1
    }

    /// Byte range of a 1-based line, without the trailing newline.
    public func byteRange(ofLine line: Int) -> Range<Int> {
        let i = max(0, min(line - 1, lineStarts.count - 1))
        let start = lineStarts[i]
        let end = i + 1 < lineStarts.count ? lineStarts[i + 1] - 1 : byteCount
        return start..<max(start, end)
    }

    /// 1-based line and 1-based UTF-16 column of a byte offset.
    public func location(ofByte offset: Int, in bytes: [UInt8]) -> (line: Int, column: Int) {
        let line = line(ofByte: offset)
        let start = lineStarts[line - 1]
        return (line, LineIndex.utf16Length(bytes, start, min(offset, bytes.count)) + 1)
    }

    /// Number of UTF-16 code units encoded by `bytes[from..<to]`.
    public static func utf16Length(_ bytes: [UInt8], _ from: Int, _ to: Int) -> Int {
        guard from < to else { return 0 }
        var n = 0
        var i = from
        while i < to {
            let b = bytes[i]
            if b < 0x80 { n += 1; i += 1 }
            else if b < 0xE0 { n += 1; i += 2 }
            else if b < 0xF0 { n += 1; i += 3 }
            else { n += 2; i += 4 }
        }
        return n
    }

    /// UTF-16 offset from the start of the text for a byte offset.
    public static func utf16Offset(_ bytes: [UInt8], byte: Int) -> Int {
        utf16Length(bytes, 0, min(byte, bytes.count))
    }
}

extension Array where Element == UInt8 {
    /// Decodes a byte range as UTF-8, replacing invalid sequences.
    @inlinable
    public func string(_ range: Range<Int>) -> String {
        let r = Swift.max(0, range.lowerBound)..<Swift.min(count, range.upperBound)
        guard !r.isEmpty else { return "" }
        return self[r].withUnsafeBufferPointer { String(decoding: $0, as: UTF8.self) }
    }
}

extension UnsafeBufferPointer where Element == UInt8 {
    /// Decodes a byte range as UTF-8, replacing invalid sequences.
    @inlinable
    func string(_ range: Range<Int>) -> String {
        let r = Swift.max(0, range.lowerBound)..<Swift.min(count, range.upperBound)
        guard !r.isEmpty else { return "" }
        return String(decoding: UnsafeBufferPointer(rebasing: self[r]), as: UTF8.self)
    }
}
