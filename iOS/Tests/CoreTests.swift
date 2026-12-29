import XCTest
@testable import DICE

final class CoreTests: XCTestCase {
    private let all: Set<Int> = [0, 1, 2, 3, 4]

    private func table(_ rules: Rules = .kuzma) -> Game {
        Game(rules: rules, names: ["Алёна", "Виктор"])
    }

    private func hand(_ values: [Int], reroll: Set<Int> = [4]) throws -> Game {
        var game = table()
        try game.roll(indices: all, values: values)
        try game.roll(indices: reroll, values: values)
        try game.roll(indices: reroll, values: values)
        return game
    }

    func testAllUpperFacesAndCountsFromFirstRoll() throws {
        for category in Category.allCases {
            guard let face = category.face else { continue }
            for count in 0...5 {
                var game = table()
                let values = Array(repeating: face, count: count) + Array(repeating: face % 6 + 1, count: 5 - count)
                try game.roll(indices: all, values: values)
                let expected = count == 0 ? nil : Score(base: (count - 3) * face)
                XCTAssertEqual(game.option(category), expected)
                if count == 0 { XCTAssertThrowsError(try game.record(category)) }
            }
        }
    }

    func testAllNineCombinationsAndBonuses() throws {
        let examples: [(DICE.Category, [Int], Int, Int)] = [
            (.pair, [6, 6, 1, 3, 5], 12, 0),
            (.twoPairs, [2, 2, 3, 3, 5], 10, 0),
            (.set, [1, 1, 1, 3, 5], 3, 0),
            (.smallStraight, [2, 3, 4, 5, 5], 14, 10),
            (.largeStraight, [2, 3, 4, 5, 6], 20, 20),
            (.fullHouse, [6, 6, 1, 1, 6], 20, 30),
            (.fourKind, [1, 1, 1, 1, 5], 4, 40),
            (.poker, [6, 6, 6, 6, 6], 30, 50),
            (.chance, [1, 2, 4, 5, 6], 18, 0)
        ]
        for (category, values, base, bonus) in examples {
            var game = try hand(values, reroll: all)
            XCTAssertEqual(game.combo, category.title)
            XCTAssertEqual(game.option(category), Score(base: base))
            try game.record(category)
            XCTAssertEqual(game.scores[0][category.rawValue], base)
            XCTAssertEqual(game.total(0), base + bonus)
        }
    }

    func testDoubleOnlyForContributingUnchangedDiceBeforeBonus() throws {
        var game = try hand([4, 4, 4, 4, 6])
        XCTAssertEqual(game.option(.fourKind), Score(base: 16, doubled: true))
        XCTAssertEqual(game.option(.fours), Score(base: 4))
        XCTAssertEqual(game.option(.chance), Score(base: 22))
        try game.record(.fourKind)
        XCTAssertEqual(game.scores[0]["fourKind"], 32)
        XCTAssertEqual(game.total(0), 72)
        let sameFaceAgain = try hand([4, 4, 4, 4, 6], reroll: [0])
        XCTAssertEqual(sameFaceAgain.option(.fourKind), Score(base: 16))
        XCTAssertEqual(sameFaceAgain.option(.set), Score(base: 12, doubled: true))
    }

    func testCandidateSelectionMatchesJSIncludingTieAndIndexOrder() throws {
        let lowerButDoubled = try hand([4, 4, 6, 6, 2], reroll: [2])
        XCTAssertEqual(lowerButDoubled.option(.pair), Score(base: 8, doubled: true))
        let tied = try hand([3, 3, 6, 6, 2], reroll: [2])
        XCTAssertEqual(tied.option(.pair), Score(base: 12))
        let earliestPair = try hand([4, 4, 4, 5, 5], reroll: [0])
        XCTAssertEqual(earliestPair.option(.twoPairs), Score(base: 18))
        XCTAssertEqual(earliestPair.option(.fullHouse), Score(base: 22))
        let straight = try hand([1, 2, 3, 4, 5])
        XCTAssertEqual(straight.option(.smallStraight), Score(base: 10, doubled: true))
        let duplicate = try hand([3, 4, 5, 6, 3], reroll: [0])
        XCTAssertEqual(duplicate.option(.smallStraight), Score(base: 18, doubled: true))
    }

    func testZeroIsRecordedWithoutBonusAndCannotBeWrittenTwice() throws {
        var game = try hand([2, 2, 2, 2, 2])
        XCTAssertEqual(game.option(.fullHouse), Score(base: 0))
        XCTAssertEqual(game.option(.twoPairs), Score(base: 0))
        try game.record(.fullHouse)
        XCTAssertEqual(game.scores[0]["fullHouse"], 0)
        XCTAssertEqual(game.total(0), 0)
        try game.roll(indices: all, values: [1, 2, 3, 4, 5])
        try game.record(.ones)
        for _ in 1...3 { try game.roll(indices: all, values: [1, 1, 1, 2, 2]) }
        let before = game
        XCTAssertNil(game.option(.fullHouse))
        XCTAssertThrowsError(try game.record(.fullHouse))
        XCTAssertEqual(game, before)
    }

    func testKuzmaAndKoroThresholds() {
        var game = table()
        game.scores[0] = ["ones": 2, "fours": -4, "pair": 6]
        XCTAssertEqual(game.upper(0), -20)
        XCTAssertEqual(game.total(0), -14)
        game.rules = .koro
        XCTAssertEqual(game.upper(0), -52)
        XCTAssertEqual(game.total(0), -46)
        game.scores[0]["twos"] = 2
        XCTAssertEqual(game.upper(0), 0)
        XCTAssertEqual(game.total(0), 6)
        game.scores[0]["sixes"] = 6
        XCTAssertEqual(game.total(0), 12)
        game.rules = .kuzma
        XCTAssertEqual(game.total(0), 66)
    }

    func testMalformedRollsAndFourthRollAreAtomic() throws {
        var game = table()
        let values = [1, 2, 3, 4, 5]
        XCTAssertThrowsError(try game.record(.ones))
        XCTAssertThrowsError(try game.roll(indices: [0], values: values))
        XCTAssertThrowsError(try game.roll(indices: all, values: [1]))
        XCTAssertThrowsError(try game.roll(indices: all, values: [0, 2, 3, 4, 5]))
        XCTAssertThrowsError(try game.roll(indices: all, values: [1, 2, 7, 4, 5]))
        XCTAssertEqual(game, table())
        try game.roll(indices: all, values: values)
        let initial = game
        XCTAssertThrowsError(try game.roll(indices: [5], values: values))
        XCTAssertThrowsError(try game.roll(indices: [], values: values))
        XCTAssertThrowsError(try game.roll(indices: [1], values: [6, 2, 3, 4, 5]))
        XCTAssertEqual(game, initial)
        for index in 0...1 {
            for category in Category.allCases where category.face == nil {
                XCTAssertNil(game.option(category))
                XCTAssertThrowsError(try game.record(category))
            }
            try game.roll(indices: [index], values: values)
        }
        XCTAssertEqual(game.first, [false, false, true, true, true])
        XCTAssertEqual(game.rolls, 3)
        let last = game
        XCTAssertThrowsError(try game.roll(indices: all, values: values))
        XCTAssertThrowsError(try game.reopen())
        XCTAssertEqual(game, last)
    }

    func testThreeRollsWithNoWritableCategory() throws {
        var game = try hand([1, 1, 2, 3, 4])
        for category in Category.allCases where category != .sixes {
            game.scores[0][category.rawValue] = 0
        }
        XCTAssertTrue(game.blocked)
        try game.reopen()
        XCTAssertFalse(game.blocked)
        XCTAssertEqual(game.current, 0)
        XCTAssertEqual(game.rolls, 0)
        XCTAssertEqual(game.scores[0].count, 14)
        try game.roll(indices: all, values: [6, 6, 6, 6, 6])
        try game.record(.sixes)
        XCTAssertEqual(game.current, 1)
        try game.roll(indices: all, values: [1, 2, 3, 4, 5])
        try game.record(.ones)
        XCTAssertEqual(game.current, 1)
    }

    func testTwoThroughSixPlayersFullMatchesAndTies() throws {
        for count in 2...6 {
            var game = Game(rules: .koro, names: Array(repeating: "", count: count))
            for category in Category.allCases {
                for player in 0..<count {
                    XCTAssertFalse(game.finished)
                    XCTAssertTrue(game.winners.isEmpty)
                    XCTAssertEqual(game.current, player)
                    XCTAssertEqual(game.rolls, 0)
                    XCTAssertEqual(game.first, Array(repeating: false, count: 5))
                    let values = Array(repeating: category.face ?? 4, count: 5)
                    for _ in 0..<(category.face == nil ? 3 : 1) {
                        try game.roll(indices: all, values: values)
                    }
                    try game.record(category)
                }
            }
            XCTAssertTrue(game.finished)
            XCTAssertEqual(game.winners, Array(0..<count))
            XCTAssertThrowsError(try game.roll(indices: all, values: [1, 2, 3, 4, 5]))
            game.scores[1]["chance"] = 30
            XCTAssertEqual(game.winners, [1])
        }
    }

    func testSaveRestoreAndRejectMalformedSnapshot() throws {
        let game = try hand([1, 2, 3, 4, 5], reroll: [2, 4])
        func roundTrip(_ value: Game) throws -> Game {
            try JSONDecoder().decode(Game.self, from: JSONEncoder().encode(value))
        }
        XCTAssertEqual(try roundTrip(game), game)
        var broken = game
        broken.current = -1
        XCTAssertThrowsError(try roundTrip(broken))
        broken = game
        broken.dice = []
        XCTAssertThrowsError(try roundTrip(broken))
        broken = game
        broken.scores[0]["pair"] = Int.max
        XCTAssertThrowsError(try roundTrip(broken))
    }
}
