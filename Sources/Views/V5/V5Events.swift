//
//  V5Events.swift
//  AdGuardHomeManager
//
//  v5.2.7 (build 50): «События дома» на постоянной ленте с SSD.
//
//  Раньше лента была кольцевым журналом на 200 записей в RAM роутера
//  (/tmp/home_events.json) и показывала всё вперемешку. Теперь на SSD лежит
//  JSONL на 90 дней (/tmp/mountd/disk1_part1/agh-data/home_events.jsonl),
//  а сервер умеет фильтры: категория, период, дата, поиск и страницы по
//  before_ts. Экран повторяет стиль журнала v5: чипы в safeAreaInset,
//  карточки, группировка по дням и подробная карточка события.
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Категории и периоды

/// Категории чипов. Совпадают с группами, которые знает сервер (`kind`),
/// поэтому фильтрация идёт на роутере, а не в памяти телефона.
enum EventCategory: String, CaseIterable, Identifiable {
    case all, network, services, wifi, pc, builds, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .network: return "Сеть"
        case .services: return "Сервисы"
        case .wifi: return "Wi-Fi"
        case .pc: return "ПК"
        case .builds: return "Сборки"
        case .system: return "Система"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .network: return "network"
        case .services: return "gearshape.2"
        case .wifi: return "wifi"
        case .pc: return "desktopcomputer"
        case .builds: return "hammer"
        case .system: return "internaldrive"
        }
    }

    var tint: Color {
        switch self {
        case .all: return .orange
        case .network: return .blue
        case .services: return .teal
        case .wifi: return .green
        case .pc: return .gray
        case .builds: return .indigo
        case .system: return .purple
        }
    }

    /// Значение GET-параметра `kind` для `/cgi-bin/events`.
    var serverKind: String { rawValue }
}

enum EventPeriod: Hashable {
    case today, week, month, day(Date)

    var title: String {
        switch self {
        case .today: return "Сегодня"
        case .week: return "7 дней"
        case .month: return "30 дней"
        case .day: return "Дата"
        }
    }

    /// Ключ для `.task(id:)`: смена периода перезагружает ленту.
    var key: String {
        switch self {
        case .today: return "today"
        case .week: return "week"
        case .month: return "month"
        case .day(let date): return "day-" + EventCatalog.isoDay(date)
        }
    }
}

// MARK: - Общие мелочи ленты

enum EventCatalog {
    static let dayISO: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func isoDay(_ date: Date) -> String { dayISO.string(from: date) }

    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func fullDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy, HH:mm:ss"
        return f.string(from: date)
    }

    /// Заголовок группы: «Сегодня», «Вчера» или «12 декабря».
    static func dayTitle(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Сегодня" }
        if cal.isDateInYesterday(date) { return "Вчера" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        f.dateFormat = sameYear ? "d MMMM" : "d MMMM yyyy"
        return f.string(from: date)
    }

    static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "network": return "Сеть"
        case "wifi": return "Wi-Fi"
        case "guest": return "Гость"
        case "device": return "Устройство"
        case "services", "router_health": return "Сервис"
        case "builds": return "Сборка"
        case "pc", "pc_rescue": return "ПК"
        case "security": return "Безопасность"
        case "system": return "Система"
        case "files": return "Файлы"
        case "backup": return "Бэкап"
        case "preset": return "Пресет"
        case "vpn": return "VPN"
        case "ports": return "Порты"
        case "qos": return "Приоритет"
        case "route": return "Маршрут"
        case "street": return "С улицы"
        case "travel": return "Отъезд"
        case "doctor": return "Доктор"
        case "agent_killswitch": return "Доступ агентов"
        default: return kind
        }
    }

    /// Сервер присылает SF-символ вместе с событием; если такого символа нет
    /// в системе, показываем нейтральный кружок, а не пустое место.
    static func symbol(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "circle" }
        #if canImport(UIKit)
        return UIImage(systemName: trimmed) != nil ? trimmed : "circle"
        #else
        return trimmed
        #endif
    }

    static func levelTint(_ level: String) -> Color {
        switch level {
        case "critical": return .red
        case "warn": return .orange
        case "ok": return .green
        default: return .blue
        }
    }

    static func levelTitle(_ level: String) -> String {
        switch level {
        case "critical": return "Важно"
        case "warn": return "Внимание"
        case "ok": return "Хорошо"
        default: return "Событие"
        }
    }

    static func sourceTitle(_ source: String) -> String {
        switch source {
        case "watch_net": return "сторож сети"
        case "watch_services": return "сторож служб"
        case "watch_disk": return "сторож диска"
        case "guard": return "сторож отката"
        case "notify-build": return "сборка приложения"
        case "dhcp_notify": return "новое устройство"
        case "pc-temp": return "температура ПК"
        case "app": return "приложение"
        case "legacy": return "старая лента"
        case "safety": return "сторожа дома"
        default: return source
        }
    }
}

// MARK: - Экран «События дома»

struct EventsTimelineView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var category: EventCategory = .all
    @State private var period: EventPeriod = .week
    @State private var pickedDay = Date()
    @State private var showDayPicker = false
    @State private var search = ""
    @State private var selected: HomeEvent?
    @State private var confirmClear = false

    private var accent: Color { theme.accent ?? Color(red: 0.95, green: 0.60, blue: 0.25) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if tools.isLoadingEvents && tools.events.isEmpty {
                        loadingCard
                    } else if tools.events.isEmpty {
                        emptyCard
                    } else {
                        ForEach(groups) { group in
                            Text(group.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 12)
                                .padding(.bottom, 5)
                            ForEach(group.events) { event in
                                row(event)
                                    .padding(.bottom, 6)
                            }
                        }
                        loadMoreButton
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("События дома")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .top, spacing: 0) { filtersHeader }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await reload() }
                        } label: {
                            Label("Обновить", systemImage: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Label("Очистить ленту", systemImage: "trash")
                        }
                        .disabled(tools.events.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .refreshable { await reload() }
            .task(id: queryKey) {
                // Небольшая пауза гасит лишние запросы, пока набирают поиск.
                if !search.isEmpty {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if Task.isCancelled { return }
                }
                await reload()
            }
            .sheet(item: $selected) { event in
                EventDetailSheet(event: event)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showDayPicker) { dayPickerSheet }
            .confirmationDialog("Очистить ленту событий?",
                                isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Очистить", role: .destructive) {
                    Task {
                        await tools.clearEvents()
                        await reload()
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Удалятся все записи на SSD. Сторожа начнут ленту заново — это не отменяемо.")
            }
        }
    }

    // MARK: Запрос к роутеру

    private var queryKey: String {
        [category.rawValue, period.key, search].joined(separator: "|")
    }

    /// Период превращаем в параметры сервера: «Сегодня» — по дате (иначе
    /// в 24 часа попадёт вчерашний вечер), 7 и 30 дней — по дням.
    private var dateParam: String {
        switch period {
        case .today: return EventCatalog.isoDay(Date())
        case .week, .month: return ""
        case .day(let date): return EventCatalog.isoDay(date)
        }
    }

    private var daysParam: Int {
        switch period {
        case .today, .day: return 0
        case .week: return 7
        case .month: return 30
        }
    }

    private func reload() async {
        await tools.loadEvents(limit: 120, kind: category.serverKind, q: search,
                               days: daysParam, date: dateParam)
    }

    private func loadMore() async {
        guard let oldest = tools.events.last?.ts else { return }
        await tools.loadEvents(limit: 120, kind: category.serverKind, q: search,
                               days: daysParam, date: dateParam,
                               beforeTs: oldest, append: true)
    }

    // MARK: Шапка с фильтрами

    private var filtersHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            V5SearchField(placeholder: "Поиск: сеть, сборка, ПК, слово из текста",
                          text: $search, tint: accent)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(EventCategory.allCases) { item in
                        V5Chip(title: item.title, icon: item.icon, tint: item.tint,
                               active: category == item) {
                            category = item
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .defaultScrollAnchor(.leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    V5Chip(title: "Сегодня", tint: .blue, active: period == .today) {
                        period = .today
                    }
                    V5Chip(title: "7 дней", tint: .blue, active: period == .week) {
                        period = .week
                    }
                    V5Chip(title: "30 дней", tint: .blue, active: period == .month) {
                        period = .month
                    }
                    V5Chip(title: dayChipTitle, icon: "calendar", tint: .indigo,
                           active: isCustomDay) {
                        if case .day(let date) = period { pickedDay = date } else { pickedDay = Date() }
                        showDayPicker = true
                    }
                }
                .padding(.vertical, 1)
            }
            .defaultScrollAnchor(.leading)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
    }

    private var isCustomDay: Bool {
        if case .day = period { return true }
        return false
    }

    private var dayChipTitle: String {
        if case .day(let date) = period {
            let f = DateFormatter()
            f.dateFormat = "dd.MM"
            return f.string(from: date)
        }
        return "Дата"
    }

    private var dayPickerSheet: some View {
        NavigationStack {
            List {
                DatePicker("День событий", selection: $pickedDay,
                           in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                Section {
                    Button {
                        showDayPicker = false
                        period = .today
                    } label: {
                        Label("Сегодня", systemImage: "sun.max")
                    }
                } footer: {
                    Text("Лента хранится 90 дней. За выбранный день показываются все события этого дня.")
                        .font(.caption2)
                }
            }
            .navigationTitle("Дата событий")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { showDayPicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Показать") {
                        showDayPicker = false
                        period = .day(pickedDay)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: Список

    private struct DayGroup: Identifiable {
        let id: String
        let title: String
        let events: [HomeEvent]
    }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        var order: [Date] = []
        var map: [Date: [HomeEvent]] = [:]
        for event in tools.events {
            let day = cal.startOfDay(for: event.date)
            if map[day] == nil { order.append(day) }
            map[day, default: []].append(event)
        }
        return order.map { day in
            DayGroup(id: EventCatalog.isoDay(day),
                     title: EventCatalog.dayTitle(day),
                     events: map[day] ?? [])
        }
    }

    private func row(_ event: HomeEvent) -> some View {
        Button {
            Haptics.tap()
            selected = event
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: EventCatalog.symbol(event.icon))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(EventCatalog.levelTint(event.eventLevel))
                    .frame(width: 30, height: 30)
                    .background(EventCatalog.levelTint(event.eventLevel).opacity(0.14),
                                in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(event.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Text(EventCatalog.time(event.date))
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    if !event.detail.isEmpty {
                        Text(event.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    HStack(spacing: 5) {
                        tag(EventCatalog.kindTitle(event.kind), tint: EventCatalog.levelTint(event.eventLevel).opacity(0.85))
                        if event.eventLevel == "critical" || event.eventLevel == "warn" {
                            tag(EventCatalog.levelTitle(event.eventLevel),
                                tint: EventCatalog.levelTint(event.eventLevel))
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.quaternary)
                    }
                }
            }
            .padding(11)
            .glassCard(corner: 14, padding: 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tag(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: Capsule())
    }

    private var loadMoreButton: some View {
        Group {
            if tools.eventsHasMore {
                Button {
                    Haptics.tap()
                    Task { await loadMore() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tools.eventsLoadingMore ? "hourglass" : "arrow.down.circle")
                            .font(.system(size: 12, weight: .semibold))
                        Text(tools.eventsLoadingMore ? "Загружаю…" : "Загрузить глубже")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                        Text("\(tools.events.count) событий")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(tools.eventsLoadingMore)
            } else if !tools.events.isEmpty {
                Text("\(tools.events.count) событий · всё, что есть за этот период")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 10)
            }
        }
    }

    private var loadingCard: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("Читаю ленту с роутера…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.tertiary)
            Text(search.isEmpty ? "За этот период событий нет" : "По запросу ничего не нашлось")
                .font(.system(size: 12.5, weight: .semibold))
            Text("Здесь появляются сторожа дома, сеть и Wi-Fi, сборки приложения, ПК и системные записи. Лента хранится 90 дней на SSD.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 28)
        .glassCard(corner: 16, padding: 0)
        .padding(.top, 20)
    }
}

// MARK: - Подробная карточка события

struct EventDetailSheet: View {
    let event: HomeEvent
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var accent: Color { theme.accent ?? Color(red: 0.95, green: 0.60, blue: 0.25) }

    private var copyText: String {
        var parts = ["\(EventCatalog.fullDate(event.date)) · \(event.title)"]
        if !event.detail.isEmpty { parts.append(event.detail) }
        parts.append("Категория: \(EventCatalog.kindTitle(event.kind))")
        if let source = event.source, !source.isEmpty {
            parts.append("Источник: \(EventCatalog.sourceTitle(source))")
        }
        return parts.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    infoCard
                    detailCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Событие")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = copyText
                        copied = true
                        Haptics.success()
                        Task {
                            try? await Task.sleep(nanoseconds: 1_600_000_000)
                            copied = false
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: EventCatalog.symbol(event.icon))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(EventCatalog.levelTint(event.eventLevel))
                .frame(width: 46, height: 46)
                .background(EventCatalog.levelTint(event.eventLevel).opacity(0.15),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(event.title)
                    .font(.system(size: 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Text(EventCatalog.kindTitle(event.kind))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(EventCatalog.levelTint(event.eventLevel))
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(EventCatalog.levelTint(event.eventLevel).opacity(0.13), in: Capsule())
                    Text(EventCatalog.levelTitle(event.eventLevel))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 18, tint: EventCatalog.levelTint(event.eventLevel), padding: 0)
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            infoRow("Время", EventCatalog.fullDate(event.date), icon: "clock")
            divider
            infoRow("Категория", EventCatalog.kindTitle(event.kind), icon: "tag")
            divider
            infoRow("Источник", EventCatalog.sourceTitle(event.source ?? "—"), icon: "antenna.radiowaves.left.and.right")
        }
        .glassCard(corner: 16, padding: 0)
    }

    private var detailCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Что произошло")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(event.detail.isEmpty ? "Подробностей нет — только заголовок события." : event.detail)
                .font(.system(size: 12.5))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 16, padding: 0)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .frame(height: 0.5)
            .padding(.leading, 42)
    }

    private func infoRow(_ title: String, _ value: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 22)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}
