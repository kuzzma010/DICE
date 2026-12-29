import SwiftUI

struct ScoreTable: View {
    @Bindable var model: TableModel
    @Environment(\.dismiss) private var dismiss
    @State private var choice: Category?
    @State private var editing: Int?
    @State private var manual: Category?
    @State private var input = ""
    private var game: Game { model.game }
    private var scoring: Bool { model.mine && game.rolls > 0 && !game.finished }
    private var order: [Int] { [game.current] + game.names.indices.filter { $0 != game.current } }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 8) {
                HStack {
                    Text(scoring ? "Запись очков" : "Таблица очков").heading(28)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(width: 44, height: 44).glassCircle()
                    }.accessibilityLabel("Закрыть").accessibilityIdentifier("closeSheet")
                }.padding(.horizontal, 18).padding(.top, 12)
                Text(scoring ? (game.rolls == 3 ? "Выберите свободную строку для \(game.names[game.current])" :
                                    "Комбинации откроются после третьего броска") :
                        (model.room == nil ? "Коснитесь имени или ячейки для правки" : "Очки синхронизируются с комнатой"))
                    .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                let width = max(78, (geo.size.width - 178) / CGFloat(game.names.count))
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        column(nil).frame(width: 146)
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                ForEach(order, id: \.self) { i in
                                    column(i).frame(width: width)
                                        .background(i == game.current ? Color.brass.opacity(0.075) : .clear)
                                }
                            }
                        }.scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    }.padding(.horizontal, 16)
                }
                if let choice, let score = game.option(choice) {
                    VStack(spacing: 10) {
                        HStack {
                            Text(choice.title).fontWeight(.medium)
                            Spacer()
                            Text(breakdown(choice, score)).foregroundStyle(Color.brass).monospacedDigit()
                        }
                        Button("Записать") { model.record(choice) }
                            .buttonStyle(ActionStyle()).disabled(model.locked).accessibilityIdentifier("confirm")
                    }.padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
        }.background(Felt()).presentationDragIndicator(.visible)
            .interactiveDismissDisabled(model.busy)
            .alert(manual?.title ?? "Имя игрока", isPresented: Binding(get: { editing != nil }, set: { _ in })) {
                TextField(manual == nil ? "Имя" : "Очки без бонуса", text: $input).keyboardType(manual == nil ? .default : .numbersAndPunctuation)
                Button("Отмена", role: .cancel) { editing = nil }
                Button("Сохранить") { saveEdit() }.disabled(!valid)
            } message: {
                if manual != nil { Text("Очки без бонуса. Пустое поле освобождает ячейку.") }
            }
    }

    private var valid: Bool { manual == nil || input.isEmpty || (Int(input).map { (-999999999...999999999).contains($0) } ?? false) }

    private func saveEdit() {
        guard let i = editing else { return }
        if let manual {
            model.edit(player: i, category: manual, value: Int(input))
        } else {
            let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
            model.game.names[i] = name.isEmpty ? "Игрок \(i + 1)" : String(name.prefix(24))
            model.save()
        }
        editing = nil
    }

    private func breakdown(_ category: Category, _ score: Score) -> String {
        let bonus = score.final == 0 ? 0 : category.bonus
        let base = score.doubled ? "\(score.base) × 2" : String(score.base)
        let label = bonus > 0 ? "\(base) + \(bonus)" : base
        return bonus == 0 && !score.doubled ? label : "\(label) = \(score.final + bonus)"
    }

    private func column(_ player: Int?) -> some View {
        VStack(spacing: 0) {
            Group {
                if let i = player {
                    Button(game.names[i]) {
                        manual = nil
                        input = game.names[i]
                        editing = i
                    }.disabled(model.room != nil).lineLimit(2).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("rename\(i)")
                } else { Text("Категория").frame(maxWidth: .infinity, alignment: .leading) }
            }.font(.subheadline.bold()).frame(height: 48).foregroundStyle(Color.brass)
            ForEach(Category.allCases, id: \.self) { c in
                Group {
                    if let i = player { cell(i, c) }
                    else {
                        HStack(spacing: 2) {
                            Text(c.title).lineLimit(1).minimumScaleFactor(0.75)
                            Spacer()
                            if c.bonus != 0 { Text("+\(c.bonus)").font(.caption2).foregroundStyle(Color.brass) }
                        }.padding(.trailing, 8)
                    }
                }.frame(height: 44).overlay(alignment: .bottom) { Divider() }
                if c == .sixes { summary("Сумма 1–6", player, game.upper) }
            }
            summary("Итог", player, game.total)
        }.font(.system(size: 15)).monospacedDigit()
    }

    private func summary(_ title: String, _ player: Int?, _ value: (Int) -> Int) -> some View {
        Text(player.map { String(value($0)) } ?? title).bold().foregroundStyle(Color.brass)
            .frame(maxWidth: .infinity, alignment: player == nil ? .leading : .center).frame(height: 44)
            .background(.white.opacity(0.06))
    }

    private func cell(_ i: Int, _ c: Category) -> some View {
        let recorded = game.scores[i][c.rawValue]
        let option = scoring && game.current == i ? game.option(c) : nil
        let chosen = choice == c && option != nil
        return Button {
            if option != nil { choice = c }
            else if model.room == nil && game.rolls == 0 {
                manual = c
                input = recorded.map(String.init) ?? ""
                editing = i
            }
        } label: {
            HStack(spacing: 3) {
                Text(recorded.map(String.init) ?? option.map { String($0.final) } ?? "·")
                if option?.doubled == true { Text("×2").font(.caption2.bold()) }
            }.lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(chosen ? Color.ink : option != nil ? Color.brass : recorded == nil ? Color.muted.opacity(0.55) : Color.cream)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(chosen ? Color.brass : option == nil ? .clear : Color.brass.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(option == nil && (model.room != nil || game.rolls > 0))
            .accessibilityLabel("\(game.names[i]), \(c.title)").accessibilityIdentifier("cell\(i)_\(c.rawValue)")
    }
}
