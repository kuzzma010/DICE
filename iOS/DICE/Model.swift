import SwiftUI
import Observation

enum Page: Hashable {
    case ruleset, mode, players, create, join, table, guide, preferences
}

struct Room: Codable, Equatable {
    let code: String
    let seat: Int
    let revision: Int
    let capacity: Int
    let game: Game
    var waiting: Bool { game.names.count < capacity }
    var valid: Bool {
        (2...6).contains(capacity) && game.names.count <= capacity && game.names.indices.contains(seat)
            && revision >= 0 && code.range(of: "^[A-F0-9]{16}$", options: .regularExpression) != nil
    }
}

@MainActor @Observable
final class TableModel {
    var path = [Page]()
    var variant = Rules.kuzma
    var game = Game(rules: .kuzma, names: ["", ""])
    var selected = Set<Int>()
    var request: ThrowRequest?
    var offline: Game?
    var lastRoom: Room?
    var room: Room?
    var error: String?
    var inviteCode = ""
    var busy = false
    var disconnected = false
    var showingScores = false
    var simplified: Bool
    let defaults: UserDefaults
    let service: any RoomService
    private var pending: Room?
    private var polling = false
    private var generation = UUID()

    init(defaults: UserDefaults = .standard, service: any RoomService = SupabaseRooms(), simplified: Bool = false) {
        self.defaults = defaults
        self.service = service
        self.simplified = simplified
        if let data = defaults.data(forKey: "offline"), let saved = try? JSONDecoder().decode(Game.self, from: data),
           saved.names.count > 1 { offline = saved }
        if let data = defaults.data(forKey: "lastRoom"), let saved = try? JSONDecoder().decode(Room.self, from: data),
           saved.valid { lastRoom = saved }
    }

    var mine: Bool { room.map { !$0.waiting && $0.seat == game.current } ?? true }
    var locked: Bool { busy || request != nil || !mine || game.finished || disconnected }
    var canSelect: Bool { !locked && (1...2).contains(game.rolls) }
    var canRoll: Bool { !locked && game.rolls < 3 && (game.rolls == 0 || !selected.isEmpty) }

    func leave() {
        generation = UUID()
        request = nil
        pending = nil
        room = nil
        selected = []
        busy = false
        disconnected = false
        showingScores = false
        path = []
    }

    func begin(_ match: Game) {
        leave()
        game = match
        save()
        path = [.table]
    }

    func save() {
        if let room {
            lastRoom = room
            defaults.set(try? JSONEncoder().encode(room), forKey: "lastRoom")
        } else {
            offline = game
            defaults.set(try? JSONEncoder().encode(game), forKey: "offline")
        }
    }

    func choose(_ index: Int) {
        guard room == nil, request == nil, game.names.indices.contains(index), game.scores[index].count < 15 else { return }
        game.current = index
        save()
    }

    func edit(player: Int, category: Category, value: Int?) {
        guard room == nil, request == nil, game.rolls == 0, game.names.indices.contains(player) else { return }
        game.scores[player][category.rawValue] = value
        if game.scores[game.current].count == 15 && !game.finished {
            repeat { game.current = (game.current + 1) % game.names.count }
            while game.scores[game.current].count == 15
        }
        if game.finished { showingScores = false }
        save()
    }

    func toggle(_ index: Int) {
        guard canSelect, game.dice.indices.contains(index) else { return }
        if !selected.insert(index).inserted { selected.remove(index) }
    }

    func roll() {
        guard canRoll else { return }
        let indices = game.rolls == 0 ? Set(0..<5) : selected
        if room != nil {
            send("roll", indices: indices)
        } else if simplified {
            let values = game.dice.enumerated().map { indices.contains($0.offset) ? Int.random(in: 1...6) : $0.element }
            applyRoll(indices, values)
        } else {
            request = ThrowRequest(id: UUID(), indices: indices, target: nil)
        }
    }

    func finish(_ id: UUID, values: [Int]) {
        guard let active = request, id == active.id else { return }
        request = nil
        if let pending {
            self.pending = nil
            apply(pending)
        } else {
            applyRoll(active.indices, values)
        }
    }

    private func applyRoll(_ indices: Set<Int>, _ values: [Int]) {
        do {
            try game.roll(indices: indices, values: values)
            selected = []
            save()
        } catch { self.error = "Не удалось определить грани. Повторите бросок." }
    }

    func record(_ category: Category) {
        guard !locked, game.option(category) != nil else { return }
        if room != nil { send("record", category: category); return }
        do {
            try game.record(category)
            selected = []
            showingScores = false
            save()
        } catch { self.error = "Эта категория уже недоступна." }
    }

    func reopen() {
        guard !locked, game.blocked else { return }
        if room != nil { send("reopen"); return }
        try? game.reopen()
        save()
    }

    func openInvite(_ url: URL) {
        guard url.scheme == "dicepoker", url.host == "join", !busy, request == nil else { return }
        let code = url.lastPathComponent.uppercased()
        guard code.range(of: "^[A-F0-9]{16}$", options: .regularExpression) != nil else { return }
        leave()
        inviteCode = code
        path = [.join]
    }

    func connect(name: String, capacity: Int? = nil, code: String? = nil) {
        guard !busy else { return }
        var input = RoomInput()
        input.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(24))
        input.capacity = capacity
        input.rules = capacity != nil ? variant : nil
        input.code = code
        perform(capacity != nil ? "create" : "join", input)
    }

    func resume(_ snapshot: Room) {
        leave()
        apply(snapshot)
        disconnected = true
        path = [.table]
    }

    private func send(_ action: String, indices: Set<Int>? = nil, category: Category? = nil) {
        guard let room else { return }
        perform(action, RoomInput(code: room.code, revision: room.revision, indices: indices?.sorted(), category: category))
    }

    private func perform(_ action: String, _ input: RoomInput) {
        guard !busy else { return }
        busy = true
        let token = generation
        Task {
            do {
                let result = try await service.call(action, input)
                guard token == generation else { return }
                busy = false
                if action == "create" || action == "join" {
                    leave()
                    apply(result)
                    path = [.table]
                } else if action == "roll", !simplified, let indices = input.indices {
                    pending = result
                    request = ThrowRequest(id: UUID(), indices: Set(indices), target: result.game.dice)
                } else { apply(result) }
            } catch {
                guard token == generation else { return }
                busy = false
                disconnected = room != nil
                self.error = error.localizedDescription
            }
        }
    }

    func refresh() async {
        guard let snapshot = room, !polling, !busy, request == nil else { return }
        polling = true
        defer { polling = false }
        let token = generation
        do {
            let newer = try await service.call("read", RoomInput(code: snapshot.code))
            guard token == generation, !busy, request == nil else { return }
            disconnected = false
            if newer.revision > (room?.revision ?? -1) { apply(newer) }
        } catch {
            if token == generation && !busy && !Task.isCancelled && room == snapshot { disconnected = true }
        }
    }

    private func apply(_ snapshot: Room) {
        guard snapshot.valid else { error = "Некорректные данные комнаты."; return }
        if let room, snapshot.code != room.code || snapshot.revision < room.revision { return }
        room = snapshot
        game = snapshot.game
        disconnected = false
        selected = []
        showingScores = false
        save()
    }
}
