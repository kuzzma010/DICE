import Foundation

@main
enum Parity {
    static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        var offset = 0
        func int8() -> Int {
            defer { offset += 1 }
            return Int(Int8(bitPattern: data[offset]))
        }
        func int16() -> Int {
            defer { offset += 2 }
            return Int(data[offset]) | (Int(Int8(bitPattern: data[offset + 1])) << 8)
        }
        var game = Game(rules: .kuzma, names: ["A", "B"])
        game.rolls = 3
        let combinations = Category.allCases.filter { $0.face == nil }
        for hand in 0..<7776 {
            var code = hand
            for i in 0..<5 {
                game.dice[i] = code % 6 + 1
                code /= 6
            }
            for mask in 0..<32 {
                game.first = (0..<5).map { mask & (1 << $0) != 0 }
                game.scores[0] = [:]
                let comboID = int8()
                precondition(game.combo == combinations[comboID].title, "Combo \(game)")
                for category in Category.allCases {
                    let base = int8(), final = int8(), flag = int8()
                    let actual = game.option(category)
                    if flag == 2 {
                        precondition(actual == nil, "Unexpected option \(category) \(game)")
                    } else {
                        precondition(actual?.base == base && actual?.final == final && actual?.doubled == (flag == 1),
                                     "Mismatch for \(category) \(game), JS: \(base), \(final), flag \(flag)")
                        game.scores[0][category.rawValue] = final
                    }
                }
                for rules in [Rules.kuzma, .koro] {
                    game.rules = rules
                    let upper = int16(), total = int16()
                    precondition(game.upper(0) == upper && game.total(0) == total,
                                 "Totals \(game), JS: \(upper), \(total)")
                }
            }
        }
        precondition(offset == data.count)
        print("PASS 7776 hands × 32 first-roll masks × 15 categories = 3732480 score checks, 248832 combo labels and 497664 upper/grand total pairs.")
    }
}
