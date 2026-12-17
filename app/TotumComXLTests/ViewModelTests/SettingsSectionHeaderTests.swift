import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Шапка страницы настроек: название раздела и кнопки «Определить по умолчанию» и
/// «Сбросить раздел».
///
/// В узком окне длинная подпись переносилась на вторую строку, и кнопка становилась выше
/// соседней. Подписи и название не переносятся никогда, а самое узкое окно настроек
/// вмещает шапку любого раздела на обоих языках.
@MainActor
final class SettingsSectionHeaderTests: XCTestCase {

    private func strings(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(AppResources.bundle.path(forResource: language, ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    /// Шапка раздела с обеими кнопками — как у автора, это самый широкий случай.
    private func header(_ section: SettingsSection, _ language: String) throws -> SettingsSectionHeader {
        let table = try strings(language)
        func text(_ key: String) -> String { table.localizedString(forKey: key, value: nil, table: nil) }
        return SettingsSectionHeader(title: text(section.shownTitleKey),
                                     defineTitle: text("settings.defaults.define"),
                                     resetTitle: text("settings.defaults.reset"))
    }

    private func size(_ header: SettingsSectionHeader, width: CGFloat) -> NSSize {
        NSHostingController(rootView: header).sizeThatFits(in: NSSize(width: width, height: 400))
    }

    /// Сколько достаётся странице при самом узком окне: окно минус список разделов и черта.
    private var narrowestPage: CGFloat {
        SettingsWindowSizeGuard.minimum.width - SettingsSidebar.width - 1
    }

    /// Как бы тесно ни было, шапка остаётся в одну строку: высота та же, что на просторе, —
    /// значит, ни подписи кнопок, ни название не перенеслись, и кнопки одного роста.
    func test_подписиИНазваниеНеПереносятся() throws {
        for language in ["ru", "en"] {
            for section in SettingsSection.allCases {
                let header = try header(section, language)
                let roomy = size(header, width: 2000)
                let tight = size(header, width: 320)
                XCTAssertEqual(tight.height, roomy.height, accuracy: 0.5,
                               "\(language) «\(header.title)»: в тесноте шапка стала выше")
            }
        }
    }

    /// Самое узкое окно настроек вмещает шапку любого раздела целиком.
    func test_шапкаУмещаетсяВСамомУзкомОкне() throws {
        for language in ["ru", "en"] {
            for section in SettingsSection.allCases {
                let header = try header(section, language)
                let fitted = size(header, width: narrowestPage)
                XCTAssertLessThanOrEqual(fitted.width, narrowestPage + 0.5,
                                         "\(language) «\(header.title)»: шапке нужно \(Int(fitted.width))")
                XCTAssertEqual(fitted.height, size(header, width: 2000).height, accuracy: 0.5,
                               "\(language) «\(header.title)»: в самом узком окне шапка в две строки")
            }
        }
    }
}
