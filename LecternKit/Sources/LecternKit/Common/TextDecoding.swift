import Foundation

/// Text loaded from a file, normalised to UTF-8 for the parsers.
public struct LoadedText: Sendable {
    public var bytes: [UInt8]
    /// IANA name of the encoding the file used, e.g. "UTF-8", "UTF-16LE", "windows-1251".
    public var encodingName: String
    /// The encoding was detected rather than declared.
    public var isAutomatic: Bool
    /// The file was a binary property list, converted to XML text.
    public var wasBinaryPlist: Bool = false
    /// The file was not valid in its encoding; invalid bytes were replaced.
    public var hadInvalidBytes: Bool = false

    public var string: String { String(decoding: bytes, as: UTF8.self) }
}

public enum TextDecoding {

    /// Decodes a text file: BOMs, the XML declaration's encoding (when `xml` is true), binary plists, else UTF-8.
    public static func load(_ data: Data, xml: Bool = false) -> LoadedText {
        let b = [UInt8](data)
        if xml, b.count >= 8, b.starts(with: Array("bplist0".utf8)) {
            if let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
               let x = try? PropertyListSerialization.data(fromPropertyList: obj, format: .xml, options: 0) {
                var t = LoadedText(bytes: [UInt8](x), encodingName: "UTF-8", isAutomatic: true)
                t.wasBinaryPlist = true
                return t
            }
        }
        if b.starts(with: [0xEF, 0xBB, 0xBF]) {
            return LoadedText(bytes: b, encodingName: "UTF-8", isAutomatic: true)
        }
        if b.starts(with: [0xFF, 0xFE]) || b.starts(with: [0xFE, 0xFF]) {
            let le = b[0] == 0xFF
            let s = String(data: data, encoding: le ? .utf16LittleEndian : .utf16BigEndian)
                ?? String(data: data, encoding: .utf16) ?? ""
            var text = s
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            return LoadedText(bytes: Array(text.utf8), encodingName: le ? "UTF-16LE" : "UTF-16BE", isAutomatic: true)
        }
        if xml, let declared = declaredEncoding(b), declared.lowercased() != "utf-8", declared.lowercased() != "utf8" {
            let cf = CFStringConvertIANACharSetNameToEncoding(declared as CFString)
            if cf != kCFStringEncodingInvalidId {
                let ns = CFStringConvertEncodingToNSStringEncoding(cf)
                if let s = String(data: data, encoding: String.Encoding(rawValue: ns)) {
                    return LoadedText(bytes: Array(s.utf8), encodingName: declared, isAutomatic: false)
                }
            }
        }
        let valid = String(validatingUTF8Bytes: b) != nil
        var t = LoadedText(bytes: valid ? b : Array(String(decoding: b, as: UTF8.self).utf8), encodingName: "UTF-8", isAutomatic: !(xml && declaredEncoding(b) != nil))
        t.hadInvalidBytes = !valid
        return t
    }

    /// `encoding="…"` from an XML declaration at the start of the bytes.
    static func declaredEncoding(_ b: [UInt8]) -> String? {
        guard b.count > 5 else { return nil }
        let head = String(decoding: b.prefix(200), as: UTF8.self)
        guard head.hasPrefix("<?xml"), let end = head.range(of: "?>") else { return nil }
        let decl = String(head[head.index(head.startIndex, offsetBy: 5)..<end.lowerBound])
        return XMLSourceParser.pseudoAttributes(decl).first { $0.0 == "encoding" }?.1
    }
}

extension String {
    init?(validatingUTF8Bytes b: [UInt8]) {
        guard let s = String(bytes: b, encoding: .utf8) else { return nil }
        self = s
    }
}
