import Foundation

/// The body of `GET /export`: one CSV table for each kind of record, each after a line such as
/// `=== NOTES ===`, in the form Go's `encoding/csv` writes. Opening the file only finds the
/// sections; `rows(of:columns:)` makes strings, and only of the section asked for.
struct ExportFile {
    private let bytes: [UInt8]
    /// Each section's header and rows, by its name.
    private let sections: [String: Range<Int>]

    /// Nil when the body doesn't start with a section, such as a proxy's sign-in page.
    init?(_ data: Data) {
        let bytes = [UInt8](data)
        var sections: [String: Range<Int>] = [:]
        var open: (name: String, start: Int)?
        var lineStart = 0
        // A quote inside a field is doubled, so an even number of them leaves this as it was. A line
        // that starts in a quoted field is text, whatever it says.
        var quoted = false
        for (index, byte) in bytes.enumerated() {
            if byte == quote { quoted.toggle() }
            guard byte == newline, !quoted else { continue }
            if let name = Self.sectionName(bytes[lineStart..<index]) {
                if let open { sections[open.name] = open.start..<lineStart }
                open = (name, index + 1)
            } else if open == nil {
                return nil
            }
            lineStart = index + 1
        }
        guard let open else { return nil }
        sections[open.name] = open.start..<bytes.count
        self.bytes = bytes
        self.sections = sections
    }

    /// The values of `columns`, in their order, for each row of the section. Meerkat adds columns in
    /// any place, so they are found by the names in the section's header.
    func rows(of section: String, columns: [String]) throws(MeerkatError) -> [[String]] {
        let context = "export.\(section)"
        guard let range = sections[section], var records = Self.records(bytes[range]), !records.isEmpty else {
            throw .unexpectedResponse(context: context)
        }
        let header = records.removeFirst()
        var places: [Int] = []
        for column in columns {
            guard let place = header.firstIndex(of: column) else {
                throw .unexpectedResponse(context: "\(context).\(column)")
            }
            places.append(place)
        }
        guard records.allSatisfy({ $0.count == header.count }) else { throw .unexpectedResponse(context: context) }
        return records.map { record in places.map { record[$0] } }
    }

    private static func sectionName(_ line: ArraySlice<UInt8>) -> String? {
        guard line.count > 8, line.starts(with: "=== ".utf8), line.suffix(4).elementsEqual(" ===".utf8) else { return nil }
        return String(decoding: line.dropFirst(4).dropLast(4), as: UTF8.self)
    }

    /// Nil when the text ends inside a quoted field. Go leaves a blank line before the next section.
    private static func records(_ text: ArraySlice<UInt8>) -> [[String]]? {
        var records: [[String]] = []
        var record: [String] = []
        var field: [UInt8] = []
        var quoted = false
        var index = text.startIndex
        func endField() {
            record.append(String(decoding: field, as: UTF8.self))
            field = []
        }
        while index < text.endIndex {
            let byte = text[index]
            index += 1
            switch byte {
            case quote where quoted && index < text.endIndex && text[index] == quote:
                field.append(quote)
                index += 1
            case quote:
                quoted.toggle()
            case comma where !quoted:
                endField()
            case newline where !quoted:
                if record.isEmpty && field.isEmpty { continue }
                endField()
                records.append(record)
                record = []
            default:
                field.append(byte)
            }
        }
        return quoted || !record.isEmpty || !field.isEmpty ? nil : records
    }
}

private let quote = UInt8(ascii: "\"")
private let comma = UInt8(ascii: ",")
private let newline = UInt8(ascii: "\n")
