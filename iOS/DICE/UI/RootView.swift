import SwiftUI

struct RootView: View {
    @State private var model: TableModel
    @Environment(\.scenePhase) private var phase

    init(preview: Bool = false) {
        let testing = ProcessInfo.processInfo.arguments.contains("-ui-testing")
        let store = preview || testing ? UserDefaults(suiteName: preview ? "Canvas" : "DiceUITests")! : .standard
        if testing && ProcessInfo.processInfo.arguments.contains("-clear") {
            store.removePersistentDomain(forName: "DiceUITests")
        }
        let service = testing || preview ? SupabaseRooms(config: [:]) : SupabaseRooms()
        #if DEBUG
        if testing && ProcessInfo.processInfo.arguments.contains("-last-turn") {
            var final = Game(rules: .kuzma, names: ["Аня", "Борис"])
            for index in 0...1 {
                for category in Category.allCases { final.scores[index][category.rawValue] = 0 }
            }
            final.scores[0]["ones"] = nil
            try? final.roll(indices: Set(0..<5), values: [1,1,1,1,3])
            store.set(try? JSONEncoder().encode(final), forKey: "offline")
        }
        #endif
        _model = State(initialValue: TableModel(defaults: store, service: service, simplified: preview))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            Home(model: model)
                .navigationDestination(for: Page.self) { page in
                    Group {
                        switch page {
                        case .table: TableScreen(model: model)
                        case .guide: Guide()
                        case .preferences: SettingsScreen()
                        default: Setup(model: model, page: page)
                        }
                    }.background(Felt()).toolbarBackground(.hidden, for: .navigationBar)
                }
        }
        .tint(.brass).foregroundStyle(Color.cream).preferredColorScheme(.dark)
        .onOpenURL { model.openInvite($0) }
        .alert("DICE", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("Понятно") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .task(id: phase == .active && model.room != nil && model.path.last == .table) {
            while phase == .active && model.room != nil && model.path.last == .table && !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(model.disconnected ? 4 : 1.6))
            }
        }
    }
}

private struct Home: View {
    let model: TableModel
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 660
            ScrollView {
                VStack(spacing: 0) {
                    HStack {
                        Button { model.path.append(.guide) } label: {
                            Image(systemName: "book.pages").frame(width: 46, height: 46).glassCircle()
                        }.accessibilityLabel("Правила игры").accessibilityIdentifier("guide")
                        Spacer()
                        Button { model.path.append(.preferences) } label: {
                            Image(systemName: "gearshape").frame(width: 46, height: 46).glassCircle()
                        }.accessibilityLabel("Настройки").accessibilityIdentifier("settings")
                    }.font(.title3).foregroundStyle(Color.cream)
                    Spacer(minLength: 8)
                    Text("DICE").tracking(7).heading(compact ? 67 : 84)
                        .shadow(color: .black.opacity(0.24), radius: 4, y: 5).padding(.leading, 7)
                    Text("ПОКЕР НА КОСТЯХ").caption()
                    Spacer(minLength: 14)
                    if model.simplified {
                        Image(systemName: "dice").font(.system(size: 110, weight: .thin)).foregroundStyle(Color.brass)
                            .frame(height: 180)
                    } else {
                        Medallion().frame(width: min(geo.size.width * 0.75, max(166, min(360, geo.size.height * 0.392))))
                    }
                    Spacer(minLength: 24)
                    VStack(spacing: 12) {
                        if let saved = model.offline {
                            Button { model.begin(saved) } label: {
                                Label(saved.finished ? "Итоги партии" : "Продолжить", systemImage: "play.fill")
                            }.buttonStyle(ActionStyle()).accessibilityIdentifier("resume")
                        }
                        Button { model.path.append(.ruleset) } label: {
                            Label("Новая игра", systemImage: "plus")
                        }.buttonStyle(ActionStyle(primary: model.offline == nil)).accessibilityIdentifier("new")
                        if let room = model.lastRoom {
                            Button("Вернуться в комнату") { model.resume(room) }.buttonStyle(ActionStyle(primary: false))
                        }
                        Button { model.inviteCode = ""; model.path.append(.join) } label: {
                            Label("Войти по коду", systemImage: "person.2").font(.headline).frame(minHeight: 44)
                        }.foregroundStyle(Color.cream).accessibilityIdentifier("join")
                    }.frame(maxWidth: 390)
                    Spacer(minLength: 8)
                    Emblem().padding(.vertical, 12)
                }.frame(maxWidth: 620).padding(.horizontal, 24).padding(.top, 8)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }.background(Felt()).toolbar(.hidden, for: .navigationBar)
    }
}

private struct Setup: View {
    let model: TableModel
    let page: Page
    @State private var count = 2
    @State private var names = Array(repeating: "", count: 6)
    @State private var overwrite = false
    @FocusState var field: Int?
    var title: String {
        switch page {
        case .ruleset: "Версия правил"
        case .mode: "Режим игры"
        case .players: "За столом"
        case .create: "Новая комната"
        default: "Войти в комнату"
        }
    }

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(page == .join || page == .ruleset ? "DICE" : model.variant.rawValue.uppercased()).caption()
                Text(title).heading().padding(.bottom, 12)
                if page == .ruleset {
                    row("Kuzma", "Сумма за грани 1–6 умножается на 10.", "multiply.circle", "kuzma") {
                        model.variant = .kuzma
                        model.path.append(.mode)
                    }
                    row("Koro", "Сумма за грани 1–6 без множителя. За отрицательную сумму штраф 50 очков.", "minus.circle", "koro") {
                        model.variant = .koro
                        model.path.append(.mode)
                    }
                } else if page == .mode {
                    row("Офлайн", "По очереди на одном устройстве.", "person.2", "offline") { model.path.append(.players) }
                    row("Онлайн", "Приватная комната для игры по ссылке или коду.", "network", "online") { model.path.append(.create) }
                } else {
                    if page != .join {
                        Text("ИГРОКИ").caption()
                        HStack(spacing: 10) {
                            ForEach(2...6, id: \.self) { n in
                                Button { count = n } label: {
                                    Text("\(n)").font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
                                        .foregroundStyle(count == n ? Color.ink : Color.cream)
                                        .background(count == n ? Color.brass : .white.opacity(0.09), in: Capsule())
                                }.accessibilityIdentifier("count\(n)")
                            }
                        }
                    } else {
                        TextField("Код комнаты", text: $model.inviteCode)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled().panel().accessibilityIdentifier("code")
                    }
                    Text(page == .players ? "ИМЕНА" : "ВАШЕ ИМЯ").caption()
                    VStack(spacing: 10) {
                        ForEach(0..<(page == .players ? count : 1), id: \.self) { index in
                            HStack {
                                Image(systemName: "die.face.\(index+1)").foregroundStyle(Color.brass)
                                TextField("Игрок \(index+1)", text: $names[index])
                                    .focused($field, equals: index).textContentType(.nickname)
                                    .accessibilityIdentifier("name\(index)").autocorrectionDisabled()
                                    .onSubmit { field = page == .players && index+1 < count ? index+1 : nil }
                                    .onChange(of: names[index]) { _, text in names[index] = String(text.prefix(24)) }
                            }.panel()
                        }
                    }
                    if page == .create {
                        Text("Пригласите остальных после создания комнаты. Игра начнётся, когда все займут места.").foregroundStyle(Color.muted)
                    }
                }
            }.frame(maxWidth: 520, alignment: .leading).padding(24).frame(maxWidth: .infinity)
        }.scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if [.players, .create, .join].contains(page) {
                Button {
                    field = nil
                    if page == .players {
                        if model.offline?.finished == false { overwrite = true } else { start() }
                    } else {
                        let clean = names[0].trimmingCharacters(in: .whitespacesAndNewlines)
                        model.connect(name: clean.isEmpty ? "Игрок" : clean, capacity: page == .create ? count : nil,
                                      code: page == .join ? code : nil)
                    }
                } label: {
                    if model.busy { ProgressView().tint(.ink) }
                    else { Text(page == .players ? "Начать игру" : page == .join ? "Войти" : "Создать комнату") }
                }.buttonStyle(ActionStyle()).disabled(model.busy || (page == .join && code.count != 16))
                    .accessibilityIdentifier("start").frame(maxWidth: 520).padding(22)
            }
        }
        .navigationBarBackButtonHidden(model.busy)
        .alert("Начать новую партию?", isPresented: $overwrite) {
            Button("Отмена", role: .cancel) {}
            Button("Начать заново", role: .destructive) { start() }
        } message: { Text("Текущая офлайн-партия будет заменена.") }
    }

    var code: String { model.inviteCode.uppercased().filter { !$0.isWhitespace && $0 != "-" } }
    func start() { model.begin(Game(rules: model.variant, names: Array(names.prefix(count)))) }

    func row(_ label: String, _ subtitle: String, _ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.brass).frame(width: 30)
                VStack(alignment: .leading, spacing: 8) {
                    Text(label).heading(27)
                    Text(subtitle).font(.subheadline).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").foregroundStyle(Color.brass)
            }.padding(.vertical, 10).panel().contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(id)
    }
}

#Preview("Интерактивная партия") { RootView(preview: true) }
#Preview("SceneKit") { RootView() }
