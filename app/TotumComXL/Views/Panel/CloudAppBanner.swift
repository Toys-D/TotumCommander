import AppKit
import SwiftUI

/// Полоска над списком, когда панель стоит в облаке, а его программа не работает: «запускаю»,
/// «не запущен — Запустить» или «не установлен — Установить». Вид — как у плашки быстрого
/// фильтра: та же скруглённая карточка с рамкой и тенью, плавающая над списком.
struct CloudAppBanner: View {
    let status: CloudAppBannerStatus
    var onAction: () -> Void = {}
    var onClose: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            switch status {
            case .hidden:
                EmptyView()
            case .launching(let provider):
                ProgressView()
                    .controlSize(.small)
                message(L("cloud.app.launching", provider.title))
            case .stopped(let provider):
                symbol("icloud.slash")
                message(L("cloud.app.stopped", provider.title))
                Button(L("cloud.app.start", provider.title), action: onAction)
                    .buttonStyle(FCXLToolbarButtonStyle())
                    .contentShape(Rectangle())
                closeButton
            case .notInstalled(let provider):
                symbol("exclamationmark.icloud")
                message(L("cloud.app.notInstalled", provider.title))
                Button(L("cloud.app.install", provider.title), action: onAction)
                    .buttonStyle(FCXLToolbarButtonStyle())
                    .contentShape(Rectangle())
                closeButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(edge.opacity(0.85), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 7, y: 3)
        .focusEffectDisabled()
    }

    /// Будим — цвет акцента; беда — оранжевый, как у предупреждений.
    private var edge: Color {
        if case .launching = status { return PanelAppearanceSettings.accentColor }
        return .orange
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15))
            .foregroundStyle(.orange)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 380, alignment: .leading)
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("cloud.app.close"))
    }
}
