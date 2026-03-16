import Foundation

struct RehearsalScript {
    let title: String
    let lines: [ScriptLine]

    var characters: [String] {
        var seen = Set<String>()
        var ordered: [String] = []

        for line in lines {
            if !seen.contains(line.character) {
                seen.insert(line.character)
                ordered.append(line.character)
            }
        }

        return ordered
    }
}
