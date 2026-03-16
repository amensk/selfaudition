import Foundation

enum ScriptParserError: LocalizedError {
    case unsupportedFileType
    case unreadableFile
    case invalidFormat(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFileType:
            return "Unsupported file type. Use CSV or plain text."
        case .unreadableFile:
            return "Could not read the selected file."
        case .invalidFormat(let details):
            return "Could not parse script: \(details)"
        }
    }
}

struct ScriptParser {
    func parse(url: URL) throws -> RehearsalScript {
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw ScriptParserError.unreadableFile
        }

        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent

        if ext == "csv" {
            let lines = try parseCSV(text)
            return RehearsalScript(title: title, lines: lines.sorted(by: { $0.order < $1.order }))
        }

        if ["txt", "text", "md", "rtf"].contains(ext) || ext.isEmpty {
            let lines = parseDialogueText(text)
            guard !lines.isEmpty else {
                throw ScriptParserError.invalidFormat("No dialogue lines were found.")
            }
            return RehearsalScript(title: title, lines: lines)
        }

        throw ScriptParserError.unsupportedFileType
    }

    private func parseCSV(_ text: String) throws -> [ScriptLine] {
        let rows = parseCSVRows(text)
        guard !rows.isEmpty else {
            throw ScriptParserError.invalidFormat("CSV is empty.")
        }

        let firstRow = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let hasHeader = firstRow.contains("character") && (firstRow.contains("text") || firstRow.contains("line"))
        let headers = hasHeader ? firstRow : []
        let dataRows = hasHeader ? Array(rows.dropFirst()) : rows

        if dataRows.isEmpty {
            throw ScriptParserError.invalidFormat("CSV has no dialogue rows.")
        }

        var lines: [ScriptLine] = []

        for (rowIndex, rawRow) in dataRows.enumerated() {
            let row = rawRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if row.allSatisfy({ $0.isEmpty }) {
                continue
            }

            var character = ""
            var dialogueText = ""
            var scene = ""
            var cueRaw = "auto"
            var order = rowIndex + 1
            var preDelayRaw: String?
            var postDelayRaw: String?

            if hasHeader {
                var valuesByHeader: [String: String] = [:]
                for (index, header) in headers.enumerated() {
                    if index < row.count {
                        valuesByHeader[header] = row[index]
                    }
                }

                character = normalizeCharacter(valuesByHeader["character"] ?? "")
                dialogueText = valuesByHeader["text"] ?? valuesByHeader["line"] ?? ""
                order = Int(valuesByHeader["order"] ?? "") ?? (rowIndex + 1)
                scene = valuesByHeader["scene"] ?? ""
                cueRaw = valuesByHeader["cue"]?.lowercased() ?? "auto"
                preDelayRaw = valuesByHeader["pre_delay_ms"] ?? valuesByHeader["pre_delay"]
                postDelayRaw = valuesByHeader["post_delay_ms"] ?? valuesByHeader["post_delay"]
            } else {
                if row.count >= 3, Int(row[0]) != nil {
                    order = Int(row[0]) ?? (rowIndex + 1)
                    character = normalizeCharacter(value(at: 1, in: row))
                    dialogueText = value(at: 2, in: row)
                    cueRaw = value(at: 3, in: row).lowercased()
                    preDelayRaw = value(at: 4, in: row)
                    postDelayRaw = value(at: 5, in: row)
                } else {
                    character = normalizeCharacter(value(at: 0, in: row))
                    dialogueText = value(at: 1, in: row)
                    cueRaw = value(at: 2, in: row).lowercased()
                    preDelayRaw = value(at: 3, in: row)
                    postDelayRaw = value(at: 4, in: row)
                }
            }

            guard !character.isEmpty, !dialogueText.isEmpty else {
                let rowNumber = hasHeader ? rowIndex + 2 : rowIndex + 1
                throw ScriptParserError.invalidFormat("Row \(rowNumber) is missing character or text.")
            }

            let cue: CueMode = cueRaw == CueMode.manual.rawValue ? .manual : .auto

            let preDelay = millisecondsToSeconds(preDelayRaw) ?? 0
            let postDelay = millisecondsToSeconds(postDelayRaw) ?? 0

            lines.append(
                ScriptLine(
                    order: order,
                    scene: scene,
                    character: character,
                    text: dialogueText,
                    cue: cue,
                    preDelay: preDelay,
                    postDelay: postDelay
                )
            )
        }

        if lines.isEmpty {
            throw ScriptParserError.invalidFormat("No valid dialogue rows found.")
        }

        return lines
    }

    private func value(at index: Int, in row: [String]) -> String {
        guard index < row.count else { return "" }
        return row[index]
    }

    private func parseDialogueText(_ text: String) -> [ScriptLine] {
        let lines = text.components(separatedBy: .newlines)
        var parsed: [ScriptLine] = []
        var order = 1
        var pendingCharacter: String?
        var pendingDialogue: [String] = []

        func flushPending() {
            guard let character = pendingCharacter, !pendingDialogue.isEmpty else { return }
            parsed.append(
                ScriptLine(
                    order: order,
                    scene: "",
                    character: character,
                    text: pendingDialogue.joined(separator: " "),
                    cue: .auto,
                    preDelay: 0,
                    postDelay: 0
                )
            )
            order += 1
            pendingCharacter = nil
            pendingDialogue = []
        }

        for raw in lines {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmed.isEmpty {
                flushPending()
                continue
            }

            if let colonRange = trimmed.range(of: ":") {
                let possibleCharacter = String(trimmed[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                let possibleText = String(trimmed[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if isLikelyCharacterName(possibleCharacter), !possibleText.isEmpty {
                    flushPending()
                    parsed.append(
                        ScriptLine(
                            order: order,
                            scene: "",
                            character: normalizeCharacter(possibleCharacter),
                            text: possibleText,
                            cue: .auto,
                            preDelay: 0,
                            postDelay: 0
                        )
                    )
                    order += 1
                    continue
                }
            }

            if isValidCharacterCue(trimmed) {
                flushPending()
                pendingCharacter = normalizeCharacter(trimmed)
                continue
            }

            if pendingCharacter != nil {
                pendingDialogue.append(trimmed)
            }
        }

        flushPending()
        return parsed
    }

    private func isValidCharacterCue(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let cleaned = text.replacingOccurrences(of: "\\(.*?\\)", with: "", options: .regularExpression)
        let tokenCount = cleaned.split(whereSeparator: { $0.isWhitespace }).count
        if tokenCount == 0 || tokenCount > 4 { return false }

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .'-()")
        return text.uppercased() == text && text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func sanitizeCharacter(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\(.*?\\)", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizeCharacter(_ raw: String) -> String {
        sanitizeCharacter(raw).uppercased()
    }

    private func isLikelyCharacterName(_ raw: String) -> Bool {
        let sanitized = sanitizeCharacter(raw)
        guard !sanitized.isEmpty else { return false }
        let tokenCount = sanitized.split(whereSeparator: { $0.isWhitespace }).count
        if tokenCount == 0 || tokenCount > 4 { return false }

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .'-")
        return sanitized.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func millisecondsToSeconds(_ raw: String?) -> TimeInterval? {
        guard let raw, !raw.isEmpty else { return nil }
        if let ms = Double(raw) {
            return ms / 1000
        }
        return nil
    }

    private func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isInQuotes = false

        let characters = Array(text)
        var index = 0

        while index < characters.count {
            let current = characters[index]

            if current == "\"" {
                if isInQuotes, index + 1 < characters.count, characters[index + 1] == "\"" {
                    field.append("\"")
                    index += 2
                    continue
                }

                isInQuotes.toggle()
                index += 1
                continue
            }

            if current == "," && !isInQuotes {
                row.append(field)
                field = ""
                index += 1
                continue
            }

            if (current == "\n" || current == "\r") && !isInQuotes {
                if current == "\r", index + 1 < characters.count, characters[index + 1] == "\n" {
                    index += 1
                }
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                index += 1
                continue
            }

            field.append(current)
            index += 1
        }

        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }

        return rows
    }
}
