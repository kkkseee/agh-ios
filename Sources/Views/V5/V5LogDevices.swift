import SwiftUI

// MARK: - v5.0.1: выбор устройства в общей ленте журнала
//
// В 5.0.0 «Все устройства ▾» было пунктом `Menu`, чья подпись — мелкий текст
// в строке счётчика. На экране это читалось как подпись, а не кнопка, и
// открыть список устройств пальцем было почти невозможно. Здесь полноценный
// лист: крупная кнопка-пилюля в ленте, поиск, количество событий и источник
// у каждого устройства. Выбор хранится в `@AppStorage` на стороне ленты.

/// Сводка по одному устройству из загруженных записей обоих источников.
struct V5DeviceStat: Identifiable, Hashable {
    let name: String
    var total: Int = 0
    var blocked: Int = 0
    var flint: Int = 0
    var nextdns: Int = 0
    /// IP, которые встречались у устройства: по ним строка второго источника
    /// (там иногда только IP) тоже попадает в фильтр.
    var ips: Set<String> = []

    var id: String { name }

    var sources: [String] {
        var out: [String] = []
        if flint > 0 { out.append("Flint 4") }
        if nextdns > 0 { out.append("NextDNS") }
        return out
    }
}

/// Значок устройства по имени — только для узнаваемости в списке.
func v5DeviceSymbol(_ name: String) -> String {
    let n = name.lowercased()
    if n.contains("iphone") || n.contains("ipad") || n.contains("айфон") || n.contains("телефон") {
        return "iphone"
    }
    if n.contains("mac") || n.contains("book") || n.contains("windows") || n.contains("ноут")
        || n.contains("pc") || n.contains("laptop") || n.contains("desktop") {
        return "laptopcomputer"
    }
    if n.contains("tv") || n.contains("телевизор") || n.contains("приставка") {
        return "appletv"
    }
    if n.contains("watch") || n.contains("часы") {
        return "applewatch"
    }
    return "desktopcomputer"
}

struct V5LogDevicePickerSheet: View {
    /// Имя выбранного устройства; пустая строка — «Все устройства».
    @Binding var deviceRaw: String
    let stats: [V5DeviceStat]
    let totalEvents: Int

    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var selected: String? {
        deviceRaw.isEmpty ? nil : deviceRaw
    }

    private var filtered: [V5DeviceStat] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return stats }
        return stats.filter { stat in
            if stat.name.lowercased().contains(q) { return true }
            return stat.ips.contains(where: { ip in ip.contains(q) })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        pick("")
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Все устройства")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("\(totalEvents) событий · Flint 4 + NextDNS")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if selected == nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section {
                    if filtered.isEmpty {
                        Text(stats.isEmpty
                             ? "Журналы ещё не загрузились — устройств пока нет."
                             : "Среди устройств нет совпадений с «\(query)».")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { stat in
                        Button {
                            pick(stat.name)
                        } label: {
                            row(stat)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("Устройства")
                        Spacer()
                        Text("\(stats.count)")
                            .monospacedDigit()
                    }
                } footer: {
                    Text("Устройства собраны из загруженных записей Flint 4 и NextDNS. Выбор сохраняется и остаётся после перезапуска; «Все устройства» сбрасывает фильтр.")
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Устройство или IP")
            .navigationTitle("Устройство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ stat: V5DeviceStat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: v5DeviceSymbol(stat.name))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(stat.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    ForEach(stat.sources, id: \.self) { source in
                        Text(source)
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(source == "NextDNS" ? Color.blue : accent)
                            .background((source == "NextDNS" ? Color.blue : accent).opacity(0.14),
                                        in: Capsule())
                    }
                    Text("\(stat.total) событий")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if stat.blocked > 0 {
                        Text("· \(stat.blocked) блок")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.red.opacity(0.85))
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if selected == stat.name {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(accent)
            }
        }
        .contentShape(Rectangle())
    }

    private func pick(_ name: String) {
        Haptics.select()
        deviceRaw = name
        dismiss()
    }
}
