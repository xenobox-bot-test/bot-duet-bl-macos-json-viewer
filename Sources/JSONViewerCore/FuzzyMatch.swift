public struct FuzzyMatch: Equatable, Sendable {
    private static let afterMatch = 8
    private static let atWordStart = 6
    private static let inName = 4

    public let score: Int
    public let offsets: Set<Int>

    public init?(_ query: String, in path: String) {
        let wanted = query.lowercased().filter { !$0.isWhitespace }
        let characters = Array(path)
        let nameStart = characters.lastIndex(of: "/").map { $0 + 1 } ?? 0
        var offsets: Set<Int> = []
        var score = 0
        var position = characters.count
        for character in wanted.reversed() {
            repeat {
                position -= 1
                guard position >= 0 else { return nil }
            } while characters[position].lowercased() != String(character)
            score += 1
            if offsets.contains(position + 1) { score += FuzzyMatch.afterMatch }
            if FuzzyMatch.startsWord(at: position, of: characters) { score += FuzzyMatch.atWordStart }
            if position >= nameStart { score += FuzzyMatch.inName }
            offsets.insert(position)
        }
        self.score = score
        self.offsets = offsets
    }

    private static func startsWord(at position: Int, of characters: [Character]) -> Bool {
        guard position > 0 else { return true }
        let previous = characters[position - 1]
        guard previous.isLetter || previous.isNumber else { return true }
        return previous.isLowercase && characters[position].isUppercase
    }
}
