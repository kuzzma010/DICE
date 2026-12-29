import Foundation

enum Rules: String, Codable, CaseIterable {
    case kuzma, koro
}

// These identifiers are shared with script.js and the server.
enum Category: String, Codable, CaseIterable {
    case ones, twos, threes, fours, fives, sixes
    case pair, twoPairs, set, smallStraight, largeStraight, fullHouse, fourKind, poker, chance

    var title: String {
        switch self {
        case .ones: return "Единицы"
        case .twos: return "Двойки"
        case .threes: return "Тройки"
        case .fours: return "Четвёрки"
        case .fives: return "Пятёрки"
        case .sixes: return "Шестёрки"
        case .pair: return "Пара"
        case .twoPairs: return "Две пары"
        case .set: return "Сет"
        case .smallStraight: return "Малый стрит"
        case .largeStraight: return "Большой стрит"
        case .fullHouse: return "Фулл-хаус"
        case .fourKind: return "Каре"
        case .poker: return "Покер"
        case .chance: return "Мусор"
        }
    }

    var face: Int? {
        switch self {
        case .ones: return 1
        case .twos: return 2
        case .threes: return 3
        case .fours: return 4
        case .fives: return 5
        case .sixes: return 6
        default: return nil
        }
    }

    var bonus: Int {
        switch self {
        case .smallStraight: return 10
        case .largeStraight: return 20
        case .fullHouse: return 30
        case .fourKind: return 40
        case .poker: return 50
        default: return 0
        }
    }
}

struct Score: Equatable {
    let base: Int
    let final: Int
    let doubled: Bool

    init(base: Int, doubled: Bool = false) {
        self.base = base
        self.doubled = doubled
        final = doubled ? base * 2 : base
    }
}

struct Game: Codable, Equatable {
    enum InvalidAction: Error {
        case invalidRoll, unavailableCategory, legalMoveAvailable, finished
    }

    var rules: Rules
    var names: [String]
    // An absent key is a free square. Zero is a recorded score.
    var scores: [[String: Int]]
    var current = 0
    var dice = Array(repeating: 0, count: 5)
    var first = Array(repeating: false, count: 5)
    var rolls = 0

    init(rules: Rules, names: [String]) {
        precondition((2...6).contains(names.count))
        self.rules = rules
        self.names = names.enumerated().map { index, name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Игрок \(index + 1)" : String(trimmed.prefix(24))
        }
        scores = Array(repeating: [:], count: names.count)
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        rules = try box.decode(Rules.self, forKey: .rules)
        names = try box.decode([String].self, forKey: .names)
        scores = try box.decode([[String: Int]].self, forKey: .scores)
        current = try box.decode(Int.self, forKey: .current)
        dice = try box.decode([Int].self, forKey: .dice)
        first = try box.decode([Bool].self, forKey: .first)
        rolls = try box.decode(Int.self, forKey: .rolls)

        guard (1...6).contains(names.count), names.count > 1 || (rolls == 0 && scores == [[:]]), names.indices.contains(current),
              scores.count == names.count, dice.count == 5, first.count == 5,
              (0...3).contains(rolls),
              dice.allSatisfy({ rolls == 0 ? $0 == 0 : (1...6).contains($0) }),
              rolls != 0 || !first.contains(true),
              rolls != 1 || !first.contains(false),
              scores.allSatisfy({ row in
                  row.allSatisfy {
                      Category(rawValue: $0.key) != nil && (-999_999_999...999_999_999).contains($0.value)
                  }
              }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Некорректное состояние партии"))
        }
    }

    func upper(_ player: Int) -> Int {
        let sum = Category.allCases.filter { $0.face != nil }.reduce(0) {
            $0 + scores[player][$1.rawValue, default: 0]
        }
        switch rules {
        case .kuzma: return sum * 10
        case .koro: return sum < 0 ? sum - 50 : sum
        }
    }

    func total(_ player: Int) -> Int {
        Category.allCases.reduce(upper(player)) { sum, category in
            guard category.face == nil, let value = scores[player][category.rawValue],
                  value != 0 else { return sum }
            return sum + value + category.bonus
        }
    }

    private func complete(_ player: Int) -> Bool {
        scores[player].count == Category.allCases.count
    }

    var finished: Bool { names.indices.allSatisfy(complete) }

    var winners: [Int] {
        guard finished, let high = names.indices.map(total).max() else { return [] }
        return names.indices.filter { total($0) == high }
    }

    var combo: String {
        guard rolls > 0 else { return "—" }
        let hand = Hand(dice: dice, first: first)
        // The JS display prefers a small straight over a pair using the duplicate.
        let priority: [Category] = [.poker, .fourKind, .fullHouse, .largeStraight,
                                    .smallStraight, .set, .twoPairs, .pair]
        return (priority.first { hand.score($0).base > 0 } ?? .chance).title
    }

    func option(_ category: Category) -> Score? {
        guard rolls > 0, scores[current][category.rawValue] == nil else { return nil }
        if let face = category.face {
            let count = dice.filter { $0 == face }.count
            return count > 0 ? Score(base: (count - 3) * face) : nil
        }
        guard rolls == 3 else { return nil }
        return Hand(dice: dice, first: first).score(category)
    }

    mutating func roll(indices: Set<Int>, values: [Int]) throws {
        guard !finished else { throw InvalidAction.finished }
        guard names.count >= 2, rolls < 3, !indices.isEmpty, indices.isSubset(of: dice.indices),
              rolls > 0 || indices.count == dice.count,
              values.count == dice.count, values.allSatisfy({ (1...6).contains($0) }),
              dice.indices.allSatisfy({ indices.contains($0) || values[$0] == dice[$0] })
        else { throw InvalidAction.invalidRoll }

        for index in indices { first[index] = rolls == 0 }
        dice = values
        rolls += 1
    }

    mutating func record(_ category: Category) throws {
        guard let score = option(category) else { throw InvalidAction.unavailableCategory }
        scores[current][category.rawValue] = score.final
        clearDice()
        for _ in names.indices {
            current = (current + 1) % names.count
            if !complete(current) { break }
        }
    }

    // script.js allows closing and reopening the dice panel. Limit this to
    // otherwise unplayable hands (only missing upper faces left to record).
    var blocked: Bool {
        rolls == 3 && !finished && Category.allCases.allSatisfy { option($0) == nil }
    }

    mutating func reopen() throws {
        guard blocked else { throw InvalidAction.legalMoveAvailable }
        clearDice()
    }

    private mutating func clearDice() {
        dice = Array(repeating: 0, count: 5)
        first = Array(repeating: false, count: 5)
        rolls = 0
    }
}

private struct Hand {
    let dice: [Int]
    let first: [Bool]
    let groups: [Int: [Int]]

    init(dice: [Int], first: [Bool]) {
        self.dice = dice
        self.first = first
        groups = Dictionary(grouping: dice.indices) { dice[$0] }
    }

    func score(_ category: Category) -> Score {
        var best = Score(base: 0)

        func consider(_ indices: [Int]) {
            let base = indices.reduce(0) { $0 + dice[$1] }
            let candidate = Score(base: base, doubled: indices.allSatisfy { first[$0] })
            if (candidate.final, candidate.base) > (best.final, best.base) {
                best = candidate
            }
        }

        switch category {
        case .pair, .set, .fourKind, .poker:
            let size = category == .pair ? 2 : category == .set ? 3 : category == .fourKind ? 4 : 5
            for group in groups.values where group.count >= size {
                let original = group.filter { first[$0] }
                consider(Array((original.count >= size ? original : group).prefix(size)))
            }
        case .twoPairs:
            // JS picks the earliest two indices of each face even if a later
            // occurrence would enable a double. Five dice allow at most two pairs.
            let pairs = groups.values.filter { $0.count >= 2 }
            if pairs.count == 2 { consider(pairs.flatMap { $0.prefix(2) }) }
        case .smallStraight, .largeStraight:
            let size = category == .smallStraight ? 4 : 5
            for low in 1...(7 - size) {
                let indices = (low..<(low + size)).compactMap { face -> Int? in
                    guard let group = groups[face] else { return nil }
                    return group.first(where: { first[$0] }) ?? group.first
                }
                if indices.count == size { consider(indices) }
            }
        case .fullHouse:
            if groups.count == 2 && groups.values.contains(where: { $0.count == 3 }) {
                consider(Array(dice.indices))
            }
        case .chance:
            consider(Array(dice.indices))
        default:
            break
        }
        return best
    }
}
