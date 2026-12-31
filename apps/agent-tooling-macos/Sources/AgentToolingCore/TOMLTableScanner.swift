import Foundation

/// A narrow reader for client configuration. Split headers, assignments and
/// array elements without evaluating variables, commands or embedded values.
enum TOMLTableScanner {
    /// The table path a header line names, or nil when the line is not a
    /// single-bracket table header.
    static func headerPath(_ line: String) -> [String]? {
        tableHeader(line).flatMap(keyPath)
    }

    /// Whether a line opens an array of tables (`[[name]]`).
    static func isArrayTableHeader(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("[[")
    }

    /// A dotted key as its components, quotes removed.
    static func dottedKey(_ raw: String) -> [String]? {
        keyPath(raw)
    }

    static func tablePaths(in document: String) -> [[String]] {
        statements(document).compactMap { line in
            guard let header = tableHeader(String(line)) else { return nil }
            return keyPath(header)
        }
    }

    /// Keeps multiline values together so their contents cannot become keys or
    /// table headers. This only separates statements; unsupported values stay unknown.
    static func statements(_ text: String) -> [String] {
        let characters = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        var statements: [String] = []
        var content = ""
        var quote: Character?
        var multiline = false
        var escaped = false
        var comment = false
        var depth = 0
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if comment {
                if character != "\n" {
                    index += 1
                    continue
                }
                comment = false
            }
            // Ordinary TOML strings end on the same line. A broken quote in
            // a header must not swallow the next valid server.
            if character == "\n", quote != nil, !multiline {
                quote = nil
                escaped = false
                depth = 0
            }
            if let delimiter = quote {
                content.append(character)
                if escaped {
                    escaped = false
                } else if delimiter == "\"", character == "\\" {
                    escaped = true
                } else if character == delimiter {
                    if multiline {
                        var end = index
                        while end < characters.count, characters[end] == delimiter { end += 1 }
                        if end - index >= 3 {
                            content += String(characters[(index + 1)..<end])
                            index = end - 1
                            quote = nil
                            multiline = false
                        }
                    } else {
                        quote = nil
                    }
                }
            } else if character == "#" {
                comment = true
            } else if character == "\"" || character == "'" {
                quote = character
                multiline =
                    index + 2 < characters.count
                    && characters[index + 1] == character && characters[index + 2] == character
                content.append(character)
                if multiline {
                    content.append(character)
                    content.append(character)
                    index += 2
                }
            } else {
                content.append(character)
                if character == "[" || character == "{" { depth += 1 }
                if character == "]" || character == "}" { depth -= 1 }
                if character == "\n", depth == 0 {
                    statements.append(content.trimmingCharacters(in: .whitespacesAndNewlines))
                    content = ""
                }
            }
            index += 1
        }
        if !content.isEmpty { statements.append(content.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return statements
    }

    /// Top-level fields of a single array or inline table. Statements have
    /// already removed comments. Reject incomplete and multiline strings.
    static func elements(_ value: String, inlineTable: Bool = false) -> [String]? {
        guard value.first == (inlineTable ? "{" : "["), value.last == (inlineTable ? "}" : "]") else { return nil }
        var fields: [String] = []
        var field = ""
        var quote: Character?
        var escaped = false
        var closing: [Character] = []
        for ch in value.dropFirst().dropLast() {
            if let delimiter = quote {
                if ch.isNewline { return nil }
                if escaped {
                    escaped = false
                } else if ch == "\\", delimiter == "\"" {
                    escaped = true
                } else if ch == delimiter {
                    quote = nil
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "{" || ch == "[" {
                closing.append(ch == "{" ? "}" : "]")
            } else if ch == "}" || ch == "]" {
                guard closing.popLast() == ch else { return nil }
            } else if ch == ",", closing.isEmpty {
                let part = field.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !part.isEmpty, fields.count < BoundedFileAccess.maximumDirectoryEntries else { return nil }
                fields.append(part)
                field = ""
                continue
            }
            field.append(ch)
        }
        guard quote == nil, closing.isEmpty else { return nil }
        let last = field.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty { fields.append(last) }
        return fields
    }

    private static func tableHeader(_ line: String) -> String? {
        var quote: Character?
        var escaping = false
        var content = ""
        for character in line {
            if escaping {
                content.append(character)
                escaping = false
                continue
            }
            if character == "\\", quote == "\"" {
                content.append(character)
                escaping = true
                continue
            }
            if character == "\"" || character == "'" {
                if quote == nil { quote = character } else if quote == character { quote = nil }
                content.append(character)
                continue
            }
            if character == "#", quote == nil { break }
            content.append(character)
        }
        let trimmed = content.trimmingCharacters(in: .whitespaces)
        guard quote == nil,
            trimmed.hasPrefix("["),
            !trimmed.hasPrefix("[["),
            trimmed.hasSuffix("]")
        else { return nil }
        return String(trimmed.dropFirst().dropLast())
    }

    private static func keyPath(_ rawValue: String) -> [String]? {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for character in rawValue {
            if escaping {
                current.append(character)
                escaping = false
                continue
            }
            if character == "\\", quote == "\"" {
                escaping = true
                continue
            }
            if character == "\"" || character == "'" {
                if quote == nil { quote = character } else if quote == character { quote = nil } else { current.append(character) }
                continue
            }
            if character == ".", quote == nil {
                let component = current.trimmingCharacters(in: .whitespaces)
                guard !component.isEmpty else { return nil }
                result.append(component)
                current = ""
                continue
            }
            current.append(character)
        }
        guard quote == nil, !escaping else { return nil }
        let final = current.trimmingCharacters(in: .whitespaces)
        guard !final.isEmpty else { return nil }
        result.append(final)
        return result
    }
}
