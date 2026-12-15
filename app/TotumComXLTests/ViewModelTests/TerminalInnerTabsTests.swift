import AppKit
import XCTest
@testable import TotumComXLApp

/// Вкладки внутри терминала, как в Терминале, — у каждой части свои: «+» на полоске части и ⌘T
/// открывают вкладку в этой части (а не вкладку панели), показана одна, ⌥1…⌥9 — по номеру.
@MainActor
final class TerminalInnerTabsTests: XCTestCase {

    private var folder = ""
    private var window: NSWindow!
    private var split: TerminalSplitView!
    private var emptied = 0

    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "вкладки-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // Оболочки тестов — с настройками и историей во временной папке, не в настоящих.
        setenv("ZDOTDIR", folder, 1)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
                          styleMask: .borderless, backing: .buffered, defer: false)
        split = TerminalSplitView(directory: folder)
        split.frame = NSRect(x: 0, y: 0, width: 800, height: 500)
        split.onEmpty = { [weak self] in self?.emptied += 1 }
        window.contentView?.addSubview(split)
        split.start()
        split.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        split?.terminateAll()
        unsetenv("ZDOTDIR")
        try? FileManager.default.removeItem(atPath: folder)
        super.tearDown()
    }

    private func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    func test_плюс_новаяВкладкаВЭтойЧасти() throws {
        let part = split.activePane
        let first = try XCTUnwrap(split.pane(part))
        let header = try XCTUnwrap(split.header(part))
        let strip = try XCTUnwrap(split.tabStrip(part))
        XCTAssertTrue(strip.isHidden, "одна вкладка — полосы вкладок нет")

        header.controls.buttons[0].performClick(nil)   // «+»
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(split.tabCount(part), 2)
        XCTAssertEqual(split.selectedTab(part), 1, "показана новая")
        XCTAssertEqual(split.paneCount, 1, "часть та же")
        let second = try XCTUnwrap(split.pane(part))
        XCTAssertFalse(second === first)
        XCTAssertFalse(second.isHidden)
        XCTAssertTrue(first.isHidden, "первая оболочка спрятана и работает")
        XCTAssertFalse(strip.isHidden, "две вкладки — полоса видна")
        XCTAssertEqual(strip.chips.count, 2)
        XCTAssertEqual(header.frame.minY, strip.frame.maxY, accuracy: 0.5, "полоса вкладок — над полоской с поиском")
        XCTAssertEqual(emptied, 0)
    }

    /// Разделили — у каждой части свои вкладки.
    func test_уКаждойЧастиСвоиВкладки() throws {
        let left = split.activePane
        split.newTab()
        let right = try XCTUnwrap(split.split(.sideBySide))
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(split.tabCount(left), 2)
        XCTAssertEqual(split.tabCount(right), 1, "у новой части — своя единственная")
        XCTAssertTrue(try XCTUnwrap(split.tabStrip(right)).isHidden)
        XCTAssertFalse(try XCTUnwrap(split.tabStrip(left)).isHidden)

        split.newTab()   // в активной — правой
        split.newTab()
        XCTAssertEqual(split.tabCount(right), 3)
        XCTAssertEqual(split.tabCount(left), 2, "левой не коснулось")
        let leftStrip = try XCTUnwrap(split.tabStrip(left)), rightStrip = try XCTUnwrap(split.tabStrip(right))
        XCTAssertLessThan(leftStrip.frame.maxX, rightStrip.frame.minX + 1, "полосы — каждая над своей частью")
    }

    func test_выборВкладки_клавиатураВНей() throws {
        let part = split.activePane
        let first = try XCTUnwrap(split.pane(part))
        split.newTab()
        spin()
        split.selectTab(0)
        split.layoutSubtreeIfNeeded()
        XCTAssertTrue(split.pane(part) === first)
        XCTAssertFalse(first.isHidden)
        XCTAssertTrue(split.holdsKeyboard(part), "клавиатура — в показанной вкладке")
        XCTAssertTrue(try XCTUnwrap(split.tabStrip(part)).chips[0].isSelected)
    }

    /// ⌥1…⌥9 — вкладка по номеру (по коду клавиши: 18 — «1», 20 — «3»); пока вкладка одна,
    /// ⌥ с цифрой уходит оболочке.
    func test_option_цифра() {
        let part = split.activePane
        XCTAssertFalse(split.perform(keyCode: 18, modifiers: [.option]), "одна вкладка — оболочке")
        split.newTab()
        split.newTab()
        XCTAssertTrue(split.perform(keyCode: 18, modifiers: [.option]))
        XCTAssertEqual(split.selectedTab(part), 0)
        XCTAssertTrue(split.perform(keyCode: 20, modifiers: [.option]))
        XCTAssertEqual(split.selectedTab(part), 2)
        XCTAssertTrue(split.perform(keyCode: 25, modifiers: [.option]), "⌥9 при трёх — съедена, но некуда")
        XCTAssertEqual(split.selectedTab(part), 2)
        XCTAssertFalse(split.perform(keyCode: 0, modifiers: [.option]), "⌥ с буквой — оболочке")
    }

    func test_клавиши_cmdT_иСоседниеВкладки() {
        let part = split.activePane
        XCTAssertTrue(split.perform(keyCode: 17, modifiers: [.command]))            // ⌘T
        XCTAssertTrue(split.perform(keyCode: 17, modifiers: [.command]))
        XCTAssertEqual(split.tabCount(part), 3)
        XCTAssertEqual(split.selectedTab(part), 2)
        XCTAssertTrue(split.perform(keyCode: 30, modifiers: [.command, .shift]))    // ⇧⌘]
        XCTAssertEqual(split.selectedTab(part), 0, "по кругу")
        XCTAssertTrue(split.perform(keyCode: 33, modifiers: [.command, .shift]))    // ⇧⌘[
        XCTAssertEqual(split.selectedTab(part), 2)
    }

    /// ⌘W закрывает показанную вкладку; последняя — вместе с частью, последняя часть — терминал.
    func test_cmdW_закрываетВкладкуПотомЧасть() throws {
        let part = split.activePane
        let first = try XCTUnwrap(split.pane(part))
        split.newTab()
        XCTAssertTrue(split.perform(keyCode: 13, modifiers: [.command]))
        split.layoutSubtreeIfNeeded()
        XCTAssertEqual(split.tabCount(part), 1)
        XCTAssertTrue(split.pane(part) === first)
        XCTAssertFalse(first.isHidden)
        XCTAssertTrue(try XCTUnwrap(split.tabStrip(part)).isHidden, "снова одна — полосы нет")
        XCTAssertEqual(emptied, 0)

        XCTAssertTrue(split.perform(keyCode: 13, modifiers: [.command]))
        XCTAssertEqual(emptied, 1, "последняя вкладка последней части — закрывается вкладка панели")
    }

    /// Крестик на вкладке закрывает её; показывается соседняя справа.
    func test_крестикНаВкладке() throws {
        let part = split.activePane
        split.newTab()
        let third = try XCTUnwrap(split.newTab())
        split.selectTab(1)
        split.layoutSubtreeIfNeeded()
        try XCTUnwrap(split.tabStrip(part)).chips[1].closeButton.performClick(nil)
        XCTAssertEqual(split.tabCount(part), 2)
        XCTAssertEqual(split.selectedTab(part), 1, "на её место встала соседняя справа")
        XCTAssertTrue(split.pane(part) === third)
        XCTAssertEqual(emptied, 0)
    }

    func test_имяВкладки_поПапке() {
        XCTAssertEqual(TerminalTabStrip.title(forDirectory: "/Users/test", home: "/Users/test"), "~")
        XCTAssertEqual(TerminalTabStrip.title(forDirectory: "/Users/test/Проекты/", home: "/Users/test"), "Проекты")
        XCTAssertEqual(TerminalTabStrip.title(forDirectory: "/", home: "/Users/test"), "/")
    }

    func test_вкладкиДелятШиринуНоНеШире() {
        let wide = TerminalTabStrip.chipFrames(count: 2, in: CGRect(x: 0, y: 0, width: 1000, height: 24),
                                               height: 20, maxWidth: 140)
        XCTAssertEqual(wide[0].width, 140, "широкая полоса — вкладки не шире заданного")
        XCTAssertEqual(wide[0].height, 20)
        XCTAssertEqual(wide[0].maxY, 24, "прижаты к низу")
        let narrow = TerminalTabStrip.chipFrames(count: 4, in: CGRect(x: 0, y: 0, width: 300, height: 24),
                                                 height: 20, maxWidth: 140)
        XCTAssertLessThan(narrow[3].maxX, 300, "узкая — все помещаются")
        XCTAssertGreaterThan(narrow[1].minX, narrow[0].maxX, "и не налезают")
    }

    func test_клавишиЦифр() {
        XCTAssertEqual((0...127).compactMap { TerminalKeys.tabNumber(keyCode: UInt16($0)) }.sorted(), Array(1...9))
        XCTAssertEqual(TerminalKeys.tabNumber(keyCode: 23), 5)
        XCTAssertEqual(TerminalKeys.tabNumber(keyCode: 29), nil, "⌥0 — не вкладка")
    }

    /// Настройки вида: цвет и размер вкладок читаются из своих ключей, вне пределов — на краю.
    func test_видИзНастроек() throws {
        let suite = "test.terminal.look.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var look = TerminalLook.read(defaults)
        XCTAssertEqual(look.tabHeight, CGFloat(TerminalLook.defaultTabHeight))
        XCTAssertEqual(look.background, TerminalPalette.background, "не выбран — по умолчанию")
        XCTAssertNil(look.tabColor, "вкладки — цвета акцента")

        defaults.set("#102030", forKey: TerminalLook.backgroundKey)
        defaults.set(400.0, forKey: TerminalLook.tabWidthKey)
        defaults.set(24.0, forKey: TerminalLook.tabHeightKey)
        look = TerminalLook.read(defaults)
        let bg = try XCTUnwrap(look.background.usingColorSpace(.sRGB))
        XCTAssertEqual(bg.redComponent, 0x10 / 255, accuracy: 0.01)
        XCTAssertEqual(look.tabWidth, CGFloat(TerminalLook.tabWidthRange.upperBound), "больше предела — на краю")
        XCTAssertEqual(look.tabHeight, 24)
        XCTAssertEqual(look.tabStripHeight, 28)
    }

    /// Выделение красит только фон под буквами, сами буквы остаются своего цвета. Стандартный
    /// светло-голубой macOS под светлыми буквами терминала их прятал. Цвет выделения берётся из
    /// цветов терминала: заметно отличается от фона, а буквы на нём читаются — и на тёмном фоне,
    /// и на светлом. Свой цвет из настроек — главнее.
    func test_выделениеЧитается() throws {
        let suite = "test.terminal.selection.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        func luminance(_ color: NSColor) throws -> CGFloat {
            let c = try XCTUnwrap(color.usingColorSpace(.sRGB))
            func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
        }
        func contrast(_ a: NSColor, _ b: NSColor) throws -> CGFloat {
            let (la, lb) = (try luminance(a), try luminance(b))
            return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
        }

        // Тёмный терминал по умолчанию и светлый, выбранный в настройках.
        for (name, bg, fg) in [("тёмный", "", ""), ("светлый", "#FFFFFF", "#202020")] {
            defaults.set(bg, forKey: TerminalLook.backgroundKey)
            defaults.set(fg, forKey: TerminalLook.foregroundKey)
            let look = TerminalLook.read(defaults)
            XCTAssertGreaterThanOrEqual(try contrast(look.foreground, look.selection), 4.5,
                                        "буквы на выделении читаются (\(name))")
            XCTAssertGreaterThanOrEqual(try contrast(look.background, look.selection), 1.5,
                                        "выделение видно на фоне (\(name))")
        }

        defaults.set("#335577", forKey: TerminalLook.selectionKey)
        let chosen = try XCTUnwrap(TerminalLook.read(defaults).selection.usingColorSpace(.sRGB))
        XCTAssertEqual(chosen.blueComponent, 0x77 / 255, accuracy: 0.01, "свой цвет из настроек")
    }

    /// Терминал на экране получает этот цвет выделения, а не стандартный голубой macOS.
    func test_выделениеДоходитДоТерминала() throws {
        let pane = try XCTUnwrap(split.pane(split.activePane))
        let shown = try XCTUnwrap(pane.terminalView?.selectedTextBackgroundColor.usingColorSpace(.sRGB))
        let wanted = try XCTUnwrap(TerminalLook.current.selection.usingColorSpace(.sRGB))
        XCTAssertEqual(shown.redComponent, wanted.redComponent, accuracy: 0.01)
        XCTAssertEqual(shown.greenComponent, wanted.greenComponent, accuracy: 0.01)
        XCTAssertEqual(shown.blueComponent, wanted.blueComponent, accuracy: 0.01)
    }

    /// Как выглядит: левая часть и правая — по две вкладки. Картинки — в FCXL_LOOK_DIR, в обеих
    /// темах (терминал один для обеих). Выбранная вкладка заметно отличается.
    func test_вид_вкладкиВЧастях() throws {
        let left = split.activePane
        split.newTab()
        split.selectTab(1)
        let right = try XCTUnwrap(split.split(.sideBySide))
        split.newTab()
        spin(0.6)
        for (name, appearance) in [("вкладки-терминала-светлая", NSAppearance.Name.aqua),
                                   ("вкладки-терминала-тёмная", .darkAqua)] {
            window.appearance = NSAppearance(named: appearance)
            split.layoutSubtreeIfNeeded()
            let rect = NSRect(x: 0, y: 0, width: 800, height: 120)
            let rep = try XCTUnwrap(split.bitmapImageRepForCachingDisplay(in: rect))
            split.cacheDisplay(in: rect, to: rep)
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
            }
            let scale = CGFloat(rep.pixelsWide) / rect.width
            let strip = try XCTUnwrap(split.tabStrip(left))
            func color(at chip: Int) throws -> NSColor {
                let frame = split.convert(strip.chips[chip].frame, from: strip)
                let pixel = try XCTUnwrap(rep.colorAt(x: Int((frame.minX + 8) * scale), y: Int((frame.minY + 5) * scale)))
                return try XCTUnwrap(pixel.usingColorSpace(.sRGB))
            }
            let selected = try color(at: 1), other = try color(at: 0)
            let difference = abs(selected.redComponent - other.redComponent)
                + abs(selected.greenComponent - other.greenComponent)
                + abs(selected.blueComponent - other.blueComponent)
            XCTAssertGreaterThan(difference, 0.15, "выбранная вкладка видна (\(name))")
            XCTAssertFalse(try XCTUnwrap(split.tabStrip(right)).isHidden)
        }
    }

    /// Своё имя вкладки: двойной щелчок по ней — поле, Enter — имя на вкладке. Пустое имя
    /// возвращает имя по папке, Esc — оставляет как было.
    func test_переименованиеВкладки() throws {
        let part = split.activePane
        split.newTab()
        split.layoutSubtreeIfNeeded()
        let strip = try XCTUnwrap(split.tabStrip(part))
        let folderTitle = split.tabTitles(part)[0]

        let chip = strip.chips[0]
        chip.beginRename()
        let field = try XCTUnwrap(chip.editor)
        XCTAssertEqual(field.stringValue, folderTitle, "в поле — нынешнее имя")
        field.stringValue = "Сервер\nлоги"
        XCTAssertTrue(chip.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertNil(chip.editor)
        XCTAssertEqual(split.tabTitles(part)[0], "Сервер логи", "в одну строку")
        XCTAssertEqual(strip.chips[0].title, "Сервер логи")
        XCTAssertTrue(split.holdsKeyboard(part), "после имени — клавиатура снова у оболочки")

        strip.chips[0].beginRename()
        let again = try XCTUnwrap(strip.chips[0].editor)
        again.stringValue = "что-то другое"
        XCTAssertTrue(strip.chips[0].control(again, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(split.tabTitles(part)[0], "Сервер логи", "Esc — без изменений")

        split.renameTab(0, in: part, to: "  ")
        XCTAssertEqual(split.tabTitles(part)[0], folderTitle, "пустое — снова по папке")
    }

    /// Переименовывали вторую вкладку, а первая закрылась (`exit` в ней): введённое имя не
    /// достаётся бывшей третьей, на чьё место встала плашка, — переименование отменяется.
    func test_закрытиеВкладкиВоВремяПереименования_неОтдаётИмяДругой() throws {
        let part = split.activePane
        split.newTab()
        split.newTab()
        split.layoutSubtreeIfNeeded()
        let strip = try XCTUnwrap(split.tabStrip(part))
        let thirdTitle = split.tabTitles(part)[2]
        strip.chips[1].beginRename()
        let field = try XCTUnwrap(strip.chips[1].editor)
        field.stringValue = "Имя для второй"

        split.closeTab(0, in: part)

        XCTAssertTrue(strip.chips.allSatisfy { $0.editor == nil }, "переименование отменено")
        XCTAssertFalse(split.tabTitles(part).contains("Имя для второй"))
        XCTAssertEqual(split.tabTitles(part).last, thirdTitle, "третья вкладка — со своим именем")
    }

    /// Меню правого щелчка по вкладке: переименовать, вернуть имя по папке (если своё), закрыть.
    func test_менюВкладки() throws {
        let part = split.activePane
        split.newTab()
        split.layoutSubtreeIfNeeded()
        let chip = try XCTUnwrap(split.tabStrip(part)).chips[1]
        var titles = chip.makeMenu().items.map(\.title).filter { !$0.isEmpty }
        XCTAssertEqual(titles, [L("tabs.rename"), L("terminal.closeTab")], "имени своего нет — и «по папке» нет")

        split.renameTab(1, in: part, to: "Сборка")
        titles = try XCTUnwrap(split.tabStrip(part)).chips[1].makeMenu().items.map(\.title).filter { !$0.isEmpty }
        XCTAssertEqual(titles, [L("tabs.rename"), L("terminal.tabFolderName"), L("terminal.closeTab")])
        let reset = try XCTUnwrap(try XCTUnwrap(split.tabStrip(part)).chips[1].makeMenu().items
            .first { $0.title == L("terminal.tabFolderName") } as? ShortcutMenuItem)
        reset.run()
        XCTAssertNotEqual(split.tabTitles(part)[1], "Сборка")
    }

    /// Широко — все вкладки, без кнопки. Узко (не влезает и слово) — сколько влезает, выбранная
    /// среди них, справа кнопка со списком всех.
    func test_раскладкаПолосы_лишниеВСписок() {
        let wide = TerminalTabStrip.plan(minWidths: [80, 80, 80], selected: 2,
                                         in: CGRect(x: 0, y: 0, width: 600, height: 24), height: 20, maxWidth: 140)
        XCTAssertEqual(wide.visible, 0..<3)
        XCTAssertNil(wide.overflowButton)

        let narrow = TerminalTabStrip.plan(minWidths: Array(repeating: 90, count: 6), selected: 5,
                                           in: CGRect(x: 0, y: 0, width: 300, height: 24), height: 20, maxWidth: 140)
        XCTAssertNotNil(narrow.overflowButton)
        XCTAssertTrue(narrow.visible.contains(5), "выбранная видна")
        XCTAssertLessThan(narrow.visible.count, 6)
        XCTAssertGreaterThanOrEqual(narrow.frames.first?.width ?? 0, 90, "в каждой видно хотя бы слово")
        let button = narrow.overflowButton ?? .zero
        XCTAssertLessThanOrEqual(narrow.frames.last?.maxX ?? 0, button.minX, "кнопка не налезает на вкладки")
        XCTAssertLessThanOrEqual(button.maxX, 300)

        let first = TerminalTabStrip.plan(minWidths: Array(repeating: 90, count: 6), selected: 0,
                                          in: CGRect(x: 0, y: 0, width: 300, height: 24), height: 20, maxWidth: 140)
        XCTAssertEqual(first.visible.lowerBound, 0, "выбрана первая — показываются с начала")
    }

    /// Узкая часть, шесть вкладок: часть спрятана, кнопка видна, в её меню — все вкладки и
    /// «Новая вкладка»; выбрали из меню — вкладка показана и видна на полосе.
    func test_узкаяЧасть_кнопкаСоВсемиВкладками() throws {
        let part = split.activePane
        for _ in 0..<5 { split.newTab() }
        split.frame.size.width = 320
        split.layoutSubtreeIfNeeded()
        let strip = try XCTUnwrap(split.tabStrip(part))
        strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(strip.isOverflowing)
        if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] {
            let rect = NSRect(x: 0, y: 0, width: 320, height: 70)
            let rep = try XCTUnwrap(split.bitmapImageRepForCachingDisplay(in: rect))
            split.cacheDisplay(in: rect, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/вкладки-терминала-узко.png"))
        }
        XCTAssertFalse(strip.chips[5].isHidden, "выбранная — последняя — на полосе")
        XCTAssertTrue(strip.chips.contains { $0.isHidden }, "лишние спрятаны")
        for chip in strip.chips where !chip.isHidden {
            XCTAssertGreaterThanOrEqual(chip.frame.width,
                                        TerminalTabStrip.needed(chip.minimumWidth, maxWidth: strip.maxChipWidth) - 0.5,
                                        "хотя бы слово видно")
        }

        let menu = strip.makeOverflowMenu()
        let items = menu.items.compactMap { $0 as? ShortcutMenuItem }
        XCTAssertEqual(items.count, 7, "шесть вкладок и «Новая вкладка»")
        XCTAssertEqual(items[5].state, .on, "выбранная отмечена")
        XCTAssertEqual(items[0].shortcutHint, "⌥1")
        items[0].run()
        split.layoutSubtreeIfNeeded()
        strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(split.selectedTab(part), 0)
        XCTAssertFalse(strip.chips[0].isHidden, "выбранная из меню — на полосе")

        split.frame.size.width = 1400
        split.layoutSubtreeIfNeeded()
        strip.layoutSubtreeIfNeeded()
        XCTAssertFalse(strip.isOverflowing, "окно шире — все на полосе, кнопки нет")
        XCTAssertFalse(strip.chips.contains { $0.isHidden })
    }
}
