import SwiftUI

struct TableScreen: View {
    @Bindable var model: TableModel
    @AppStorage("sound") private var sound = true
    @AppStorage("haptics") private var haptics = true
    @AppStorage("quality") private var quality = true
    @State private var reset = false
    private var game: Game { model.game }
    private var active: Int { game.current }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 14) {
                    header
                    if model.disconnected {
                        Button("Нет связи · Повторить") { Task { await model.refresh() } }.buttonStyle(.bordered)
                    }
                    if let room = model.room, room.waiting {
                        lobby(room)
                    } else if game.finished {
                        results
                    } else {
                        Spacer(minLength: 0)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.room == nil ? "СЕЙЧАС ХОДИТ" : (model.mine ? "ВАШ ХОД" : "СЕЙЧАС ХОДИТ")).caption()
                                if model.room == nil {
                                    Menu {
                                        ForEach(game.names.indices, id: \.self) { index in
                                            Button(game.names[index]) { model.choose(index) }
                                                .disabled(game.scores[index].count == 15)
                                        }
                                    } label: {
                                        HStack(spacing: 7) {
                                            Text(game.names[active]).heading(32).lineLimit(1).minimumScaleFactor(0.65)
                                            Image(systemName: "chevron.down").font(.caption.bold())
                                        }
                                    }.disabled(model.request != nil).accessibilityIdentifier("player")
                                } else {
                                    Text(game.names[active]).heading(32)
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Text("ОЧКИ").caption()
                                Text("\(game.total(active))").heading(32).monospacedDigit()
                            }
                        }.padding(.horizontal, 6)
                        Spacer(minLength: 0)
                        board.frame(maxWidth: min(540, max(290, geo.size.height * 0.54)))
                        status
                        Spacer(minLength: 0)
                        actions
                    }
                }.frame(maxWidth: 580).padding(.horizontal, 20).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }.toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $model.showingScores) { ScoreTable(model: model) }
        .alert("Начать заново?", isPresented: $reset) {
            Button("Отмена", role: .cancel) {}
            Button("Сбросить", role: .destructive) { model.begin(Game(rules: game.rules, names: game.names)) }
        } message: { Text("Очки всех игроков будут сброшены.") }
    }

    private var header: some View {
        HStack {
            Button { model.leave() } label: {
                Image(systemName: "house").frame(width: 44, height: 44).glassCircle()
            }.accessibilityLabel("Главное меню").accessibilityIdentifier("home")
            Spacer()
            VStack(spacing: 1) {
                Text("DICE").tracking(3).heading(22)
                Text(game.rules.rawValue.uppercased()).caption()
            }
            Spacer()
            Menu {
                Button("Таблица", systemImage: "tablecells") { model.showingScores = true }
                Button("Правила", systemImage: "book.pages") { model.path.append(.guide) }
                Button("Настройки", systemImage: "gearshape") { model.path.append(.preferences) }
                if model.room == nil {
                    Button("Сбросить очки", systemImage: "arrow.counterclockwise", role: .destructive) { reset = true }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).glassCircle()
            }.accessibilityLabel("Меню партии").accessibilityIdentifier("more")
        }.foregroundStyle(Color.cream).disabled(model.busy || model.request != nil)
    }

    private var board: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 44).fill(.black.opacity(0.065))
            RoundedRectangle(cornerRadius: 44).strokeBorder(Color.brass.opacity(0.54), lineWidth: 1)
            RoundedRectangle(cornerRadius: 40).strokeBorder(Color.brass.opacity(0.34),
                style: StrokeStyle(lineWidth: 1, dash: [3, 4])).padding(6)
            if model.simplified {
                VStack(spacing: 18) {
                    HStack(spacing: 22) { ForEach(0..<3) { dieButton($0, large: true) } }
                    HStack(spacing: 22) { ForEach(3..<5) { dieButton($0, large: true) } }
                }
            } else {
                DiceScene(values: game.dice, selected: model.selected, request: model.request,
                          sound: sound, haptics: haptics, highQuality: quality, onTap: model.toggle, onFinish: model.finish)
                    .padding(10)
            }
        }.aspectRatio(1.32, contentMode: .fit)
    }

    private func dieButton(_ index: Int, large: Bool) -> some View {
        let value = game.rolls == 0 ? [4,1,6,2,5][index] : game.dice[index]
        let selected = model.selected.contains(index)
        return Button { model.toggle(index) } label: {
            Image(systemName: "die.face.\(value).fill")
                .resizable().aspectRatio(contentMode: .fit).frame(width: large ? 52 : 28, height: large ? 52 : 28)
                .foregroundStyle(selected ? Color.brass : Color.cream)
                .frame(width: large ? 60 : 46, height: large ? 60 : 46)
                .background(selected ? Color.brass.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.brass : .clear))
        }.buttonStyle(.plain).disabled(!model.canSelect)
            .accessibilityLabel("Кость \(index + 1), \(value)").accessibilityIdentifier(large ? "face\(index)" : "die\(index)")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var status: some View {
        VStack(spacing: 8) {
            if game.rolls > 0 && model.request == nil {
                HStack(spacing: 8) { ForEach(0..<5) { dieButton($0, large: false) } }
                Text("\(game.combo)   ·   Сумма \(game.dice.reduce(0,+))").font(.headline).accessibilityIdentifier("analysis")
            } else {
                Emblem().padding(.vertical, 10)
                Text(model.request == nil ? "Бросьте пять костей" : "Кости в игре…").heading(24)
            }
            Text(hint).font(.subheadline).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                .frame(minHeight: 36)
        }
    }

    private var hint: String {
        if !model.mine { return "Ожидайте свой ход" }
        if model.request != nil { return " " }
        if game.rolls == 0 { return "Заполнено категорий — \(game.scores[active].count) из 15" }
        if game.blocked { return "Нет подходящей грани для свободных строк." }
        if game.rolls == 3 { return "Выберите строку в таблице." }
        return model.selected.isEmpty ? "Коснитесь костей для переброса." : "Выбрано для переброса — \(model.selected.count)"
    }

    private var actions: some View {
        VStack(spacing: 12) {
            HStack(spacing: 7) {
                Text("Бросок \(game.rolls) из 3").font(.subheadline.weight(.medium)).accessibilityIdentifier("rollCount")
                Spacer()
                ForEach(0..<3) { i in
                    Capsule().fill(i < game.rolls ? Color.brass : .white.opacity(0.17)).frame(width: 24, height: 5)
                }
            }.padding(.horizontal, 6)
            if model.mine && game.rolls < 3 {
                Button { model.roll() } label: {
                    Label(game.rolls == 0 ? "Бросить кости" : "Перебросить", systemImage: "dice")
                }.buttonStyle(ActionStyle()).disabled(!model.canRoll).accessibilityIdentifier("roll")
            } else if model.mine && game.blocked {
                Button("Открыть броски заново") { model.reopen() }.buttonStyle(ActionStyle()).disabled(model.locked)
            }
            Button { model.showingScores = true } label: {
                Label(game.rolls > 0 && model.mine && !game.blocked ? "Записать результат" : "Таблица очков", systemImage: "tablecells")
            }.buttonStyle(ActionStyle(primary: game.rolls == 3 && model.mine && !game.blocked))
                .disabled(model.busy || model.request != nil).accessibilityIdentifier("scores")
        }
    }

    private func lobby(_ room: Room) -> some View {
        VStack(spacing: 22) {
            Spacer()
            Text("Ждём игроков").heading()
            Text("\(game.names.count) из \(room.capacity) за столом").foregroundStyle(Color.muted)
            ForEach(game.names.indices, id: \.self) { i in
                Label(game.names[i], systemImage: i == room.seat ? "person.crop.circle.fill" : "person.crop.circle")
            }
            Spacer()
            Text("КОД КОМНАТЫ").caption()
            Text(room.code).font(.title3.monospaced()).textSelection(.enabled)
            ShareLink(item: "DICE · Код \(room.code)\ndicepoker://join/\(room.code)") {
                Label("Пригласить", systemImage: "square.and.arrow.up")
            }.buttonStyle(ActionStyle())
            Button("Скопировать код") { UIPasteboard.general.string = room.code }.buttonStyle(.bordered)
            Spacer()
        }
    }

    private var results: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "trophy").font(.system(size: 54, weight: .light)).foregroundStyle(Color.brass)
            Text(game.winners.count > 1 ? "НИЧЬЯ" : "ПОБЕДИТЕЛЬ").caption()
            Text(game.winners.map { game.names[$0] }.joined(separator: ", ")).heading().multilineTextAlignment(.center)
            ForEach(game.names.indices.sorted { game.total($0) > game.total($1) }, id: \.self) { i in
                HStack {
                    Text(game.names[i])
                    Spacer()
                    Text("\(game.total(i))").bold()
                }.foregroundStyle(game.winners.contains(i) ? Color.brass : .cream).panel()
            }
            Spacer()
            Button("Таблица очков") { model.showingScores = true }.buttonStyle(ActionStyle(primary: false))
            Button("Новая игра") { model.leave(); model.path = [.ruleset] }.buttonStyle(ActionStyle()).accessibilityIdentifier("another")
        }
    }
}
