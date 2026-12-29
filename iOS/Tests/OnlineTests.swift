import XCTest
@testable import DICE

final class OnlineTests: XCTestCase {
    private actor Stub: RoomService {
        var room: Room?
        func set(_ value: Room?) { room = value }
        func call(_ action: String, _ payload: RoomInput) throws -> Room {
            guard let room else { throw URLError(.notConnectedToInternet) }
            return room
        }
    }

    @MainActor func testRecoveryAndOutOfOrderRead() async throws {
        let stub = Stub()
        let suite = "room-" + UUID().uuidString
        let storage = UserDefaults(suiteName: suite)!
        defer { storage.removePersistentDomain(forName: suite) }
        let model = TableModel(defaults: storage, service: stub, simplified: true)
        var game = Game(rules: .koro, names: ["A", "B"])
        let start = Room(code: "1234567812345678", seat: 1, revision: 1, capacity: 2, game: game)
        model.resume(start)
        await model.refresh()
        XCTAssertTrue(model.disconnected)
        XCTAssertFalse(model.canRoll)
        try game.roll(indices: Set(0..<5), values: [1,1,2,3,4])
        try game.record(.ones)
        let updated = Room(code: start.code, seat: 1, revision: 3, capacity: 2, game: game)
        await stub.set(updated)
        await model.refresh()
        XCTAssertFalse(model.disconnected)
        XCTAssertTrue(model.canRoll)
        XCTAssertEqual(model.game, game)
        await stub.set(start)
        await model.refresh()
        XCTAssertEqual(model.room, updated)
        XCTAssertEqual(TableModel(defaults: storage).lastRoom, updated)
    }

    @MainActor func testInviteAndLatePhysicsCallback() throws {
        let store = UserDefaults(suiteName: "physics-test")!
        defer { store.removePersistentDomain(forName: "physics-test") }
        let model = TableModel(defaults: store)
        model.begin(Game(rules: .kuzma, names: ["A", "B"]))
        model.roll()
        let id = try XCTUnwrap(model.request?.id)
        model.finish(id, values: [1,1,3,3,6])
        model.finish(id, values: [4,4,5,5,6])
        XCTAssertEqual(model.game.rolls, 1)
        XCTAssertEqual(model.game.dice, [1,1,3,3,6])
        model.openInvite(URL(string: "dicepoker://join/1A23456789ABCDEF")!)
        XCTAssertEqual(model.path, [.join])
        XCTAssertEqual(model.inviteCode, "1A23456789ABCDEF")
        XCTAssertEqual(model.offline?.rolls, 1)
    }

    // Explicit opt-in. Creates one test room using two isolated Keychain entries.
    func testHostedGuestMatch() async throws {
        guard Bundle.main.url(forResource: "RunOnlineTests", withExtension: "txt", subdirectory: "Connection") != nil else {
            throw XCTSkip("Add Connection/RunOnlineTests.txt to opt in to network testing.")
        }
        let host = SupabaseRooms(account: "xctest-host")
        let peer = SupabaseRooms(account: "xctest-peer")
        let start = try await host.call("create", RoomInput(name: "QA A", rules: .koro, capacity: 2))
        XCTAssertTrue(start.waiting)
        let code = start.code
        let joined = try await peer.call("join", RoomInput(code: code, name: "QA B"))
        XCTAssertEqual(joined.seat, 1)
        XCTAssertFalse(joined.waiting)
        let input = RoomInput(code: code, revision: joined.revision, indices: Array(0..<5))
        let result = try await host.call("roll", input)
        let view = try await peer.call("read", RoomInput(code: code))
        XCTAssertEqual(result.game, view.game)
        do { _ = try await host.call("roll", input); XCTFail("Duplicate accepted") } catch is RoomError {}
        let resumed = SupabaseRooms(account: "xctest-host")
        let next = try await resumed.call("roll", RoomInput(code: code, revision: result.revision, indices: [4]))
        XCTAssertEqual(next.game.first, [true,true,true,true,false])
        let last = try await resumed.call("roll", RoomInput(code: code, revision: next.revision, indices: [3]))
        let recorded = try await resumed.call("record", RoomInput(code: code, revision: last.revision, category: .chance))
        XCTAssertEqual(recorded.game.scores[0]["chance"], last.game.dice.reduce(0,+))
        XCTAssertEqual(recorded.game.current, 1)
        let synced = try await peer.call("read", RoomInput(code: code))
        XCTAssertEqual(recorded.game, synced.game)
        let second = try await peer.call("roll", RoomInput(code: code, revision: synced.revision, indices: Array(0..<5)))
        XCTAssertEqual(second.game.rolls, 1)
    }
}
