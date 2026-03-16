import Foundation

enum LineMatcher {
    static func score(expected: String, transcript: String) -> Double {
        let expectedTokens = tokenize(expected)
        let transcriptTokens = tokenize(transcript)

        guard !expectedTokens.isEmpty, !transcriptTokens.isEmpty else {
            return 0
        }

        let expectedJoined = expectedTokens.joined(separator: " ")
        let transcriptJoined = transcriptTokens.joined(separator: " ")

        if transcriptJoined.contains(expectedJoined) {
            return 1
        }

        var best = normalizedSimilarity(lhs: expectedTokens, rhs: transcriptTokens)

        if transcriptTokens.count >= expectedTokens.count {
            let windowSize = expectedTokens.count
            for index in 0...(transcriptTokens.count - windowSize) {
                let window = Array(transcriptTokens[index..<(index + windowSize)])
                best = max(best, normalizedSimilarity(lhs: expectedTokens, rhs: window))
            }
        }

        return best
    }

    private static func tokenize(_ text: String) -> [String] {
        text
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9\\s]", with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }

    private static func normalizedSimilarity(lhs: [String], rhs: [String]) -> Double {
        let distance = editDistance(lhs, rhs)
        let base = max(lhs.count, rhs.count)

        guard base > 0 else {
            return 0
        }

        return max(0, 1 - Double(distance) / Double(base))
    }

    private static func editDistance(_ lhs: [String], _ rhs: [String]) -> Int {
        if lhs.isEmpty { return rhs.count }
        if rhs.isEmpty { return lhs.count }

        var previous = Array(0...rhs.count)
        var current = Array(repeating: 0, count: rhs.count + 1)

        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let substitution = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(
                    previous[j] + 1,
                    current[j - 1] + 1,
                    previous[j - 1] + substitution
                )
            }
            swap(&previous, &current)
        }

        return previous[rhs.count]
    }
}
