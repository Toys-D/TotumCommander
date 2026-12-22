import AppKit
import SwiftUI
import XCTest

@testable import TotumComXLApp

/// Редактор правил папок: список слева живёт в прокрутке только когда есть что прокручивать.
/// С системной настройкой «полосы прокрутки: всегда» пустая прокрутка рисовала полосу во всю
/// высоту над пустым списком.
@MainActor
final class FolderRulesEditorTests: XCTestCase {

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        view.subviews.flatMap { sub -> [NSScrollView] in
            ((sub as? NSScrollView).map { [$0] } ?? []) + scrollViews(in: sub)
        }
    }

    private func hosted(rules: [FolderRule]) -> NSHostingView<FolderRulesEditorView> {
        let host = NSHostingView(rootView: FolderRulesEditorView(session: FCXLDialogSession<[FolderRule]>(),
                                                                 rules: rules))
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 560)
        host.layoutSubtreeIfNeeded()
        return host
    }

    func test_пустойСписокБезПрокрутки() {
        XCTAssertTrue(scrollViews(in: hosted(rules: [])).isEmpty,
                      "над пустым списком нечего прокручивать — и нечему рисовать полосу")
    }

    /// Высота содержимого правой прокрутки — того, что редактор нарисовал для правила.
    private func ruleHeight(_ rule: FolderRule) -> CGFloat {
        let host = hosted(rules: [rule])
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let heights = scrollViews(in: host).map { scroll -> CGFloat in
            let document = scroll.documentView
            return max(document?.frame.height ?? 0, document?.subviews.map(\.frame.height).max() ?? 0)
        }
        return heights.max() ?? 0
    }

    /// Каждая развилка и «иначе» рисуются: правило с двумя развилками и своим «иначе» выше,
    /// чем с одной развилкой без него.
    func test_редакторСРазвилкамиИИначеСтроится() {
        let jpg = RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf, text: ".jpg")])
        var trash = RuleAction(); trash.kind = .trash
        let one = FolderRule(name: "Загрузки", folder: "/tmp", branches: [jpg])
        var two = one
        two.branches.append(RuleBranch(matchAll: false, conditions: [
            RuleCondition(field: .size, test: .isBigger, number: 5)]))
        var withOtherwise = two
        withOtherwise.otherwise = trash
        XCTAssertGreaterThan(ruleHeight(two), ruleHeight(one) + 60, "вторая развилка нарисована")
        XCTAssertGreaterThan(ruleHeight(withOtherwise), ruleHeight(two), "у «иначе» появились свои поля")
    }

    func test_сПравиламиСписокПрокручивается() {
        var rule = FolderRule(name: "Фото")
        rule.branches = [RuleBranch(conditions: [RuleCondition()])]
        XCTAssertFalse(scrollViews(in: hosted(rules: [rule])).isEmpty, "список правил — в прокрутке")
    }
}

/// Как выглядят редактор с развилками и автоматикой, журнал и выключатель в «Основных» — в
/// обеих темах. Рисуется в картинку (это и проверка, что вид собирается); картинки — в
/// FCXL_LOOK_DIR, чтобы посмотреть глазами.
@MainActor
final class FolderRulesLookTests: XCTestCase {

    private func snapshot<V: View>(_ view: V, size: NSSize, name: String) throws {
        for (theme, appearanceName) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
            let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
            host.sizingOptions = []          // как у окна диалога: размер держит AppKit, не SwiftUI
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearanceName)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let dir = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: dir + "/правила-\(name)-\(theme).png"))
            }
            window.contentView = nil
        }
    }

    private func move(_ path: String) -> RuleAction {
        var action = RuleAction(); action.kind = .move; action.destination = path; return action
    }

    func test_редакторЖурналИНастройкиРисуются() throws {
        let pictures = RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf, text: ".jpg, .png, .heic")],
                                  action: move("~/Картинки"))
        let documents = RuleBranch(matchAll: false, conditions: [
            RuleCondition(field: .ext, test: .isOneOf, text: ".pdf, .docx"),
            RuleCondition(field: .name, test: .matches, text: "счёт*")], action: move("~/Документы"))
        let auto = FolderRule(name: "Загрузки по полкам", folder: "~/Загрузки", isAutomatic: true,
                              automaticSince: Date(), branches: [pictures, documents], otherwise: move("~/Разное"))
        let manual = FolderRule(name: "Без папки", branches: [pictures])
        try snapshot(FolderRulesEditorView(session: FCXLDialogSession<[FolderRule]>(), rules: [auto, manual],
                                           onJournal: {}),
                     size: NSSize(width: 800, height: 600), name: "редактор")
        let kinds = RuleBranch(conditions: [
            RuleCondition(field: .kind, test: .isOneOf, text: "image, video, archive"),
            RuleCondition(field: .kind, test: .isNotOneOf, text: ""),
            RuleCondition(field: .kind, test: .isOneOf, text: RuleKind.text(Set(RuleKind.allCases)))],
                               action: move("~/Медиа"))
        try snapshot(FolderRulesEditorView(session: FCXLDialogSession<[FolderRule]>(),
                                           rules: [FolderRule(name: "По роду файла", branches: [kinds])]),
                     size: NSSize(width: 800, height: 600), name: "род-файла")
        try snapshot(FCXLCheckList(selection: .constant([RuleKind.image, .video, .archive]),
                                   options: RuleKind.allCases.map { ($0, $0.localizedName) },
                                   note: L("rules.kind.foldersNote")),
                     size: NSSize(width: 230, height: 460), name: "род-список")
        let tags = RuleBranch(conditions: [
            RuleCondition(field: .tag, test: .isOneOf, text: "Red, Blue"),
            RuleCondition(field: .tag, test: .isNotOneOf, text: ""),
            RuleCondition(field: .tag, test: .isOneOf, text: FinderTag.text(Set(FinderTag.allCases)))],
                              action: move("~/Важное"))
        try snapshot(FolderRulesEditorView(session: FCXLDialogSession<[FolderRule]>(),
                                           rules: [FolderRule(name: "По метке", branches: [tags])]),
                     size: NSSize(width: 800, height: 600), name: "метки")
        try snapshot(FCXLCheckList(selection: .constant([FinderTag.red, .blue]),
                                   options: FinderTag.allCases.map { ($0, $0.localizedName) },
                                   dot: { Color(nsColor: $0.color) }),
                     size: NSSize(width: 230, height: 180), name: "метки-список")
        var blocked = auto
        blocked.folder = ""
        try snapshot(FolderRulesEditorView(session: FCXLDialogSession<[FolderRule]>(), rules: [blocked]),
                     size: NSSize(width: 800, height: 600), name: "редактор-без-папки")

        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-look-journal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let journal = FolderRuleJournal(fileURL: URL(fileURLWithPath: dir + "/journal.json"))
        journal.append([
            FolderRuleOutcome(source: "/Загрузки/снимок.heic", result: "/Картинки/снимок (1).heic", kind: .move,
                              trashPath: nil, error: nil, ruleName: "Загрузки по полкам"),
            FolderRuleOutcome(source: "/Загрузки/счёт-2026.pdf", result: "", kind: .move, trashPath: nil,
                              error: L("preflight.destNotWritable", "Документы"), ruleName: "Загрузки по полкам"),
            FolderRuleOutcome(source: "/Загрузки/архив.zip", result: "", kind: .trash, trashPath: "/.Trash/архив.zip",
                              error: nil, ruleName: "Чистка"),
        ])
        try snapshot(FolderRulesJournalView(session: FCXLDialogSession<String>(), journal: journal,
                                            ops: FileOperationsService(bridgeService: CoreBridgeService())),
                     size: NSSize(width: 680, height: 500), name: "журнал")
        try snapshot(SettingsGeneralView(), size: NSSize(width: 680, height: 1100), name: "основные")
    }
}
