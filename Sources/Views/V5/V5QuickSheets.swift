import SwiftUI

// MARK: - v5.1: две карточки «Дома» как отдельные шторки
//
// Быстрые плитки умеют открывать «Режим отъезда» и «Авто-доктор» одним тапом —
// ровно как в v4.2.4, где они были плитками «Обзора». Карточки те же самые,
// просто показаны листом, а не строкой в ленте «Дома».

struct V5TravelCardSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { .teal }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    TravelModeCard()
                    Text("Режим отъезда держит дом закрытым, пока вас нет: новые устройства попадают в карантин, разрешённые — пускаются по MAC, а ПК можно погасить отдельно. Та же карточка стоит на «Доме».")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Режим отъезда")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .task {
                if tools.travel == nil { await tools.loadTravel() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct V5DoctorCardSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { .green }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ProxyDoctorCard()
                    Text("Авто-доктор раз в 5 минут проверяет туннель Cloudflare и группы OpenClash: если вход с улицы перестал отвечать, он поднимает туннель сам. История 24 часов и число рестартов — в этой карточке.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Авто-доктор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .task {
                if tools.doctor == nil { await tools.loadDoctor() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
