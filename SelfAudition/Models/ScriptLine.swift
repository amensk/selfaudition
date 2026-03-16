import Foundation

enum CueMode: String {
    case auto
    case manual
}

struct ScriptLine: Identifiable, Hashable {
    let id = UUID()
    let order: Int
    let scene: String
    let character: String
    let text: String
    let cue: CueMode
    let preDelay: TimeInterval
    let postDelay: TimeInterval
}
