import Foundation

// Browser clients only describe the action. The same Game.swift used by
// SwiftUI owns every roll, legal move, score, bonus and turn transition.
private struct Intent: Decodable {
    let game: Game?
    let action: String
    let rules: Rules?
    let names: [String]?
    let indices: Set<Int>?
    let category: Category?
    let player: Int?
}

private struct Row: Encodable {
    let id: Category
    let title: String
    let bonus: Int
    let value: Int?
    let doubled: Bool
}

private struct State: Encodable {
    let game: Game
    let rows: [Row]
    let totals: [Int]
    let upper: [Int]
    let combo: String
    let blocked: Bool
    let winners: [Int]
}

@main
enum Preview {
    static func main() {
        do {
            let intent = try JSONDecoder().decode(Intent.self, from: FileHandle.standardInput.readDataToEndOfFile())
            var game: Game
            if intent.action == "start", let names = intent.names, (2...6).contains(names.count), let rules = intent.rules {
                game = Game(rules: rules, names: names)
            } else if let saved = intent.game, saved.names.count > 1 {
                game = saved
                switch intent.action {
                case "roll":
                    let indices = game.rolls == 0 ? Set(0..<5) : intent.indices ?? []
                    let dice = game.dice.enumerated().map { indices.contains($0.offset) ? Int.random(in: 1...6) : $0.element }
                    try game.roll(indices: indices, values: dice)
                case "record":
                    guard let category = intent.category else { return }
                    try game.record(category)
                case "select":
                    guard let seat = intent.player, game.names.indices.contains(seat), game.scores[seat].count < 15 else { return }
                    game.current = seat
                case "reopen": try game.reopen()
                case "resume": break
                default: return
                }
            } else { return }
            let rows = Category.allCases.map { c in
                let score = game.option(c)
                return Row(id: c, title: c.title, bonus: c.bonus, value: score?.final, doubled: score?.doubled ?? false)
            }
            let view = State(game: game, rows: rows, totals: game.names.indices.map(game.total),
                             upper: game.names.indices.map(game.upper), combo: game.combo,
                             blocked: game.blocked, winners: game.winners)
            FileHandle.standardOutput.write(try JSONEncoder().encode(view))
        } catch { exit(1) }
    }
}
