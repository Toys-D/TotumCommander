import AppKit
import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Полоса заголовков колонок отделена чертой и от списка снизу, и от вкладок сверху.
///
/// Сверху черты не было: вкладки от заголовков отделял только перепад цвета — у полосы
/// вкладок цвет интерфейса, у заголовков цвет панели. Стоило выбрать оба цвета одинаковыми
/// (так было в выдвижной панели), граница пропадала, и вкладки сливались с заголовками.
@MainActor
final class SortBarLinesTests: XCTestCase {

    func test_чертаСверхуИСнизу_приЛюбомЦветеФона() throws {
        let id = UUID().uuidString
        let vm = PanelViewModel(service: CoreBridgeService(), initialPath: NSHomeDirectory(),
                                pathDefaultsKey: "panel.path.sortbar.look.\(id)",
                                viewModeDefaultsKey: "panel.mode.sortbar.look.\(id)",
                                showHiddenFiles: false)
        let cases: [(String, NSAppearance.Name, String)] = [
            ("заголовки-тёмная", .darkAqua, "#242527FF"),
            ("заголовки-светлая", .aqua, "#E7E7E7FF"),
        ]
        for (name, appearanceName, hex) in cases {
            let background = PanelAppearanceSettings.swiftUIColor(from: hex, fallback: .black)
            let bar = SortBarView(viewModel: vm, backgroundColor: background).frame(width: 520)
            let host = NSHostingView(rootView: bar)
            host.appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
            }

            // Левый край: значковый отступ перед «Именем» — ни надписей, ни делителей.
            let x = 4
            func pixel(_ y: Int) throws -> NSColor {
                try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            }
            func differs(_ a: NSColor, _ b: NSColor) -> Bool {
                abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
                    + abs(a.blueComponent - b.blueComponent) > 6.0 / 255
            }
            let middle = try pixel(rep.pixelsHigh / 2)
            XCTAssertTrue(differs(try pixel(rep.pixelsHigh - 1), middle), "\(name): черта снизу")
            XCTAssertTrue(differs(try pixel(0), middle), "\(name): черта сверху, под вкладками")
        }
    }
}
