import SwiftUI

/// Нижний отступ под мини-плеер.
///
/// Плашка плеера висит поверх всех экранов через `safeAreaInset` в `ContentView`,
/// но внутри `TabView` и собственных `ScrollView`/`List` она всё равно накрывала
/// последнюю строку при докручивании до конца (видно на скриншотах 02.12).
/// Модификатор добавляет прокручиваемому содержимому ровно столько места, сколько
/// занимает плашка, — и ровно ноль, когда плеер пуст.
struct MiniPlayerInsetModifier: ViewModifier {
    @ObservedObject private var player = MediaPlayer.shared
    var extra: CGFloat = 0

    func body(content: Content) -> some View {
        content.contentMargins(.bottom, player.current == nil ? extra : 86 + extra, for: .scrollContent)
    }
}

extension View {
    /// Отступ снизу под играющий мини-плеер (86 pt + запас экрана).
    func miniPlayerInset(extra: CGFloat = 0) -> some View {
        modifier(MiniPlayerInsetModifier(extra: extra))
    }
}
