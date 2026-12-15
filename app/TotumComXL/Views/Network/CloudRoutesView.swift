import AppKit
import SwiftUI

/// Как подключить облако — два пути рядом, у каждого сказано, что он даёт. Шаг окна «Новое
/// подключение»: открывается по плитке облака и по «Добавить ещё аккаунт…» на кнопке облака.
struct CloudRoutesView: View {

    let provider: CloudProvider
    let appRoute: CloudAccountAdding.AppRoute
    /// У облака уже есть аккаунт на полосе: речь о втором, и нужна подсказка, где в программе
    /// поставщика его добавить.
    let connected: Bool
    /// Идёт вход в браузере — второй раз нажимать нечего.
    let disabled: Bool
    let onApp: () -> Void
    let onBrowser: () -> Void

    private var appText: String {
        switch appRoute {
        case .unavailable:
            return CloudAccountAdding.appHint(provider)
        case .open, .install:
            return connected
                ? L("cloud.account.viaApp.text") + " " + CloudAccountAdding.appHint(provider)
                : L("cloud.account.viaApp.first")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            route(logo: provider.logo, symbol: "macwindow",
                  title: L("cloud.account.viaApp", provider.title), text: appText,
                  button: appRoute == .install ? L("cloud.app.install", provider.title)
                                               : L("cloud.account.openApp", provider.title),
                  enabled: appRoute != .unavailable, action: onApp)
            route(logo: nil, symbol: "network",
                  title: L("cloud.account.viaBrowser"),
                  text: L("cloud.account.viaBrowser.text", provider.title),
                  button: L("cloud.account.signIn"), enabled: true, action: onBrowser)
        }
    }

    private func route(logo: NSImage?, symbol: String, title: String, text: String,
                       button: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let logo {
                    Image(nsImage: logo).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Путь недоступен — кнопке нечего делать, остаётся одно объяснение.
                if enabled {
                    Button(button, action: action)
                        .buttonStyle(FCXLToolbarButtonStyle())
                        .disabled(disabled)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.10)))
        .opacity(enabled ? 1 : 0.6)
    }
}
