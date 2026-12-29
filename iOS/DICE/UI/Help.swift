import SwiftUI

struct SettingsScreen: View {
    @AppStorage("sound") var sound = true
    @AppStorage("haptics") var haptics = true
    @AppStorage("quality") var quality = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Настройки").heading()
                Toggle("Звуки столкновений", isOn: $sound).panel().accessibilityIdentifier("sound")
                Toggle("Вибрация", isOn: $haptics).panel().accessibilityIdentifier("haptics")
                Toggle("Высокое качество 3D", isOn: $quality).panel().accessibilityIdentifier("quality")
                Text("Сглаживание и частота кадров влияют на расход заряда. Вибрация работает на устройствах с поддержкой Core Haptics.")
                    .foregroundStyle(Color.muted).font(.subheadline)
            }.frame(maxWidth: 520).padding(24).frame(maxWidth: .infinity)
        }
    }
}

struct Guide: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Правила игры").heading()
                section("Ход", "От 2 до 6 игроков. Бросьте пять костей. Чтобы перебросить одну или несколько, коснитесь их. Всего доступно три броска. Выберите свободную строку и подтвердите запись.")
                section("Грани 1–6", "Доступны с первого броска, если выпала нужная грань. Из количества таких костей вычтите 3 и умножьте на номинал. Две четвёрки дают −4, три дают 0, четыре дают +4.")
                section("Kuzma", "Сумма строк 1–6 умножается на 10.")
                section("Koro", "Строки 1–6 складываются без множителя. Если их сумма отрицательна, вычитается ещё 50 очков.")
                section("Комбинации", "Доступны после третьего броска. Считается сумма участвующих костей. Если комбинации нет, можно записать ноль. Для пары, сета, каре и покера нужны 2, 3, 4 и 5 одинаковых костей. Две пары требуют разных номиналов. Мусор — сумма всех пяти.")
                section("Удвоение", "Если все кости комбинации остались с первого броска, их сумма удваивается. Переброшенная кость теряет право на удвоение, даже если снова выпало то же число. Грани 1–6 не удваиваются.")
                section("Бонусы", "К ненулевой записи в итогах прибавляется бонус один раз, после удвоения.")
                VStack(spacing: 12) {
                    bonus("Малый стрит · 4 подряд", 10)
                    bonus("Большой стрит · 5 подряд", 20)
                    bonus("Фулл-хаус · сет и пара", 30)
                    bonus("Каре", 40)
                    bonus("Покер", 50)
                }.panel()
                section("Завершение", "Заполните 15 строк у каждого игрока. Побеждает тот, у кого больше очков. При равенстве победителей несколько. Если после трёх бросков нет ни одной допустимой записи, откройте броски заново для того же игрока.")
                section("За одним столом", "Чтобы сменить бросающего, коснитесь имени над костями. Для игры обычными костями можно вручную вести таблицу между ходами. Нажмите ячейку для ввода или имя для переименования.")
            }.frame(maxWidth: 550).padding(24).frame(maxWidth: .infinity)
        }
    }

    func bonus(_ text: String, _ value: Int) -> some View {
        HStack { Text(text); Spacer(); Text("+\(value)").foregroundStyle(Color.brass) }
    }

    func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).heading(23)
            Text(text).foregroundStyle(Color.muted).lineSpacing(4)
        }
    }
}
