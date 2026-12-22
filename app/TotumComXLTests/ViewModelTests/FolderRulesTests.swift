import Foundation
import XCTest

@testable import TotumComXLApp

/// Rules in the manner of Hazel. The engine is pure — files in, a plan out — so every rule here
/// is checked without a folder full of bait files, and the dates are pinned instead of waited for.
final class FolderRulesTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_760_000_000)   // 2025-10-09 UTC

    private func file(_ name: String, size: UInt64 = 1024,
                      daysOld: Double = 0, isDirectory: Bool = false) -> FileItem {
        let ext = isDirectory ? "" : (name as NSString).pathExtension
        return FileItem(path: "/дом/Загрузки/\(name)", name: name, fileExtension: ext,
                        size: size, isDirectory: isDirectory, isHidden: false, isSymlink: false,
                        permissions: isDirectory ? "drwxr-xr-x" : "-rw-r--r--",
                        dateModified: now.addingTimeInterval(-daysOld * 86_400))
    }

    private func rule(_ name: String, _ conditions: [RuleCondition],
                      action: RuleAction = RuleAction(), matchAll: Bool = true,
                      includeFolders: Bool = false) -> FolderRule {
        FolderRule(name: name, includeFolders: includeFolders,
                   branches: [RuleBranch(matchAll: matchAll, conditions: conditions, action: action)])
    }

    private func move(to folder: String) -> RuleAction {
        var action = RuleAction(); action.kind = .move; action.destination = folder; return action
    }

    private func ext(_ text: String) -> RuleCondition {
        RuleCondition(field: .ext, test: .isOneOf, text: text)
    }

    // MARK: - Развилки и «иначе»

    /// Правило, записанное до развилок: matchAll/conditions/action на уровне правила. Оно
    /// читается как одна развилка, и ничего из него не теряется.
    func test_старыйJSONСтановитсяОднойРазвилкой() throws {
        let json = """
        [{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"старое","isEnabled":true,
          "matchAll":false,"includeFolders":true,
          "conditions":[{"id":"7F9619FF-8B86-D011-B42D-00C04FC964FF","field":"ext","test":"isOneOf",
                         "text":".jpg","number":0}],
          "action":{"kind":"trash","destination":"","subfolder":"","nameMask":"[N]",
                    "extMask":"[E]","tag":"Red"}}]
        """
        let rules = try JSONDecoder().decode([FolderRule].self, from: Data(json.utf8))
        let rule = try XCTUnwrap(rules.first)
        XCTAssertEqual(rule.name, "старое")
        XCTAssertEqual(rule.branches.count, 1)
        XCTAssertEqual(rule.branches.first?.matchAll, false)
        XCTAssertEqual(rule.branches.first?.conditions.first?.text, ".jpg")
        XCTAssertEqual(rule.branches.first?.action.kind, .trash)
        XCTAssertTrue(rule.includeFolders)
        XCTAssertEqual(rule.folder, "")
        XCTAssertFalse(rule.isAutomatic)
        XCTAssertNil(rule.otherwise)
    }

    func test_перваяПодходящаяРазвилкаЗабираетФайл() {
        let sorting = FolderRule(name: "загрузки", branches: [
            RuleBranch(conditions: [ext("jpg")], action: move(to: "/дом/Картинки")),
            RuleBranch(conditions: [ext("mp4")], action: move(to: "/дом/Видео")),
        ])
        let plan = FolderRules.plan(items: [file("снимок.jpg"), file("кино.mp4"), file("записка.txt")],
                                    rules: [sorting], now: now)
        XCTAssertEqual(plan.map(\.target), ["/дом/Картинки/снимок.jpg", "/дом/Видео/кино.mp4"])
        XCTAssertEqual(plan.first?.ruleName, "загрузки")
    }

    func test_иначеЗабираетОстальное() {
        var trash = RuleAction(); trash.kind = .trash
        let sorting = FolderRule(name: "загрузки", branches: [
            RuleBranch(conditions: [ext("jpg")], action: move(to: "/дом/Картинки")),
        ], otherwise: trash)
        let up = FileItem(path: "/дом", name: "..", fileExtension: "", size: 0,
                          isDirectory: true, isHidden: false, isSymlink: false,
                          permissions: "drwxr-xr-x", dateModified: now)
        let plan = FolderRules.plan(items: [file("снимок.jpg"), file("записка.txt"),
                                            file("Архив", isDirectory: true), up],
                                    rules: [sorting], now: now)
        XCTAssertEqual(plan.map(\.source), ["/дом/Загрузки/снимок.jpg", "/дом/Загрузки/записка.txt"],
                       "папки без флажка и «..» «иначе» не забирает")
        XCTAssertEqual(plan.last?.action.kind, .trash)
    }

    func test_выключенноеПравилоИначеНеСрабатывает() {
        var trash = RuleAction(); trash.kind = .trash
        var off = FolderRule(name: "выкл", branches: [], otherwise: trash)
        off.isEnabled = false
        XCTAssertTrue(FolderRules.plan(items: [file("записка.txt")], rules: [off], now: now).isEmpty)
    }

    func test_правилоСПапкойНеДляЧужойПапки() {
        var rule = FolderRule(name: "загрузки")
        rule.folder = "/дом/Загрузки"
        XCTAssertTrue(rule.applies(toFolder: "/дом/Загрузки/"))
        XCTAssertTrue(rule.applies(toFolder: "/дом/Загрузки"))
        XCTAssertFalse(rule.applies(toFolder: "/дом/Документы"))
        XCTAssertFalse(rule.applies(toFolder: "/дом/Загрузки/Старое"), "вложенные папки — не своя")
        XCTAssertTrue(FolderRule(name: "везде").applies(toFolder: "/где/угодно"))
    }

    /// Какие правила только что стали автоматическими: для них — предпросмотр уже лежащих
    /// файлов, и с этого мига они берут только новые.
    func test_новаяАвтоматикаЗамечается() {
        let manual = FolderRule(name: "ручное", folder: "/дом/Загрузки",
                                branches: [RuleBranch(conditions: [ext("jpg")], action: move(to: "/дом/К"))])
        var auto = manual
        auto.isAutomatic = true
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [manual], after: [auto]), [manual.id])
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [auto], after: [auto]), [], "без изменений")
        var moved = auto
        moved.folder = "/дом/Рабочий стол"
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [auto], after: [moved]), [auto.id],
                       "сменилась папка — новая папка снова с предпросмотром")
        var off = auto
        off.isEnabled = false
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [manual], after: [off]), [], "выключено")
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [off], after: [auto]), [auto.id],
                       "снова включили — снова только новые")
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [], after: [auto]), [auto.id], "новое правило")
        var noFolder = auto
        noFolder.folder = ""
        XCTAssertEqual(FolderRules.newlyAutomatic(before: [], after: [noFolder]), [], "без папки не следит")
    }

    func test_развилкаДвигаетсяВПределахСписка() {
        let a = RuleBranch(), b = RuleBranch(), c = RuleBranch()
        var list = [a, b, c]
        FolderRules.moveBranch(&list, at: 0, by: -1)
        XCTAssertEqual(list.map(\.id), [a, b, c].map(\.id))
        FolderRules.moveBranch(&list, at: 0, by: 1)
        XCTAssertEqual(list.map(\.id), [b, a, c].map(\.id))
        FolderRules.moveBranch(&list, at: 2, by: 1)
        XCTAssertEqual(list.map(\.id), [b, a, c].map(\.id))
    }

    func test_автоматикаБезПапкиИСПолкойНельзя() {
        var rule = FolderRule(name: "загрузки",
                              branches: [RuleBranch(conditions: [ext("jpg")], action: move(to: "/дом/К"))])
        XCTAssertEqual(rule.automaticBlocker, "rules.auto.needsFolder")
        rule.folder = "/дом/Загрузки"
        XCTAssertNil(rule.automaticBlocker)
        var shelf = RuleAction(); shelf.kind = .shelf
        rule.otherwise = shelf
        XCTAssertEqual(rule.automaticBlocker, "rules.auto.noShelf")
        rule.otherwise = nil
        rule.branches.append(RuleBranch(conditions: [ext("png")], action: shelf))
        XCTAssertEqual(rule.automaticBlocker, "rules.auto.noShelf")
    }

    // MARK: - One condition at a time

    func testNameIsAskedInThePanelsOwnMaskLanguage() {
        let mask = RuleCondition(field: .name, test: .matches, text: "отчёт*")
        XCTAssertTrue(FolderRules.passes(file("отчёт за май.pdf"), condition: mask,
                                         now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("счёт.pdf"), condition: mask, now: now, tags: []))

        let notMask = RuleCondition(field: .name, test: .notMatches, text: "отчёт*")
        XCTAssertTrue(FolderRules.passes(file("счёт.pdf"), condition: notMask, now: now, tags: []))
    }

    /// An empty mask is a rule nobody finished writing. Reading it as "everything" would turn it
    /// into a folder-wide sweep the moment it is saved.
    func testAnEmptyMaskMatchesNothing() {
        let empty = RuleCondition(field: .name, test: .matches, text: "   ")
        XCTAssertFalse(FolderRules.passes(file("что угодно.txt"), condition: empty,
                                          now: now, tags: []))
    }

    /// The listing spells an extension the way std::filesystem does — ".zip", dot included —
    /// and a rule that compared it raw against a typed "zip" matched nothing at all. This is the
    /// shape the panel actually hands in, so it is the shape the test uses.
    func testTheDotTheListingCarriesDoesNotBreakTheMatch() {
        let asTheListingGivesIt = FileItem(
            path: "/дом/Загрузки/Multiple files.zip", name: "Multiple files.zip",
            fileExtension: ".zip", size: 100, isDirectory: false, isHidden: false,
            isSymlink: false, permissions: "-rw-r--r--", dateModified: now)
        let condition = RuleCondition(field: .ext, test: .isOneOf, text: "zip, 7z, rar")
        XCTAssertTrue(FolderRules.passes(asTheListingGivesIt, condition: condition,
                                         now: now, tags: []))
        let unpack = rule("распаковать", [condition],
                          action: { var a = RuleAction(); a.kind = .unpack; return a }(),
                          matchAll: false)
        let plan = FolderRules.plan(items: [asTheListingGivesIt], rules: [unpack], now: now)
        XCTAssertEqual(plan.count, 1, "архив попадает в план")
        XCTAssertEqual(plan.first?.target, "/дом/Загрузки/Multiple files")
    }

    /// The list tidies itself as it is typed: a finished piece gets its dot and its comma, and
    /// the piece still under the cursor is left alone.
    func testTheExtensionListTidiesItselfWhileTyping() {
        XCTAssertEqual(FolderRules.tidiedExtensions("jpg "), ".jpg, ")
        XCTAssertEqual(FolderRules.tidiedExtensions(".jpg, jpeg "), ".jpg, .jpeg, ")
        XCTAssertEqual(FolderRules.tidiedExtensions("JPG;"), ".jpg, ", "регистр приводится к нижнему")
        XCTAssertEqual(FolderRules.tidiedExtensions("jpg, jpg "), ".jpg, ", "повтор не удваивается")
        XCTAssertEqual(FolderRules.tidiedExtensions("jpg, jpe"), "jpg, jpe",
                       "недописанное слово под курсором не трогается")
        XCTAssertEqual(FolderRules.tidiedExtensions(""), "")
        XCTAssertEqual(FolderRules.tidiedExtensions("  "), "", "одни пробелы — пустой список")
        // And whatever shape it ends up in, the matching still answers the same.
        let tidied = RuleCondition(field: .ext, test: .isOneOf,
                                   text: FolderRules.tidiedExtensions("jpg png "))
        XCTAssertTrue(FolderRules.passes(file("снимок.png"), condition: tidied, now: now, tags: []))
    }

    /// Typed first, switched to "Extension" afterwards: nothing was half-written at that
    /// moment, so the whole line is put in order at once.
    func testSwitchingAFieldToExtensionPutsWhatIsAlreadyThereInOrder() {
        XCTAssertEqual(FolderRules.normalizedExtensions("jpg jpeg"), ".jpg, .jpeg")
        XCTAssertEqual(FolderRules.normalizedExtensions(".JPG, jpeg"), ".jpg, .jpeg")
        XCTAssertEqual(FolderRules.normalizedExtensions("jpg"), ".jpg",
                       "одно расширение без разделителя тоже получает точку")
        XCTAssertEqual(FolderRules.normalizedExtensions("   "), "")
    }

    func testExtensionListTakesCommasSpacesAndALeadingDot() {
        let condition = RuleCondition(field: .ext, test: .isOneOf, text: ".jpg, png; JPEG")
        XCTAssertTrue(FolderRules.passes(file("снимок.png"), condition: condition,
                                         now: now, tags: []))
        XCTAssertTrue(FolderRules.passes(file("снимок.JPG"), condition: condition,
                                         now: now, tags: []), "регистр расширения не считается")
        XCTAssertFalse(FolderRules.passes(file("текст.txt"), condition: condition,
                                          now: now, tags: []))
    }

    func testKindUsesTheSameFamiliesTheViewerKnows() {
        let pictures = RuleCondition(field: .kind, test: .isOneOf, text: "image")
        XCTAssertTrue(FolderRules.passes(file("снимок.heic"), condition: pictures,
                                         now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("книга.pdf"), condition: pictures,
                                          now: now, tags: []))
        let folders = RuleCondition(field: .kind, test: .isOneOf, text: "folder")
        XCTAssertTrue(FolderRules.passes(file("Архив", isDirectory: true), condition: folders,
                                         now: now, tags: []))
    }

    /// «Архивы» — то, что Totum сам открывает как архив. Справка обещала слово archive, а
    /// условие его не знало: архивы молча считались «остальным».
    func testKindKnowsArchives() {
        let archives = RuleCondition(field: .kind, test: .isOneOf, text: "archive")
        for name in ["проект.zip", "ПРОЕКТ.RAR", "копия.7z", "исходники.tar.gz", "лог.gz"] {
            XCTAssertTrue(FolderRules.passes(file(name), condition: archives, now: now, tags: []), name)
        }
        for name in ["книга.pdf", "снимок.jpg", "программа.pkg", "без расширения"] {
            XCTAssertFalse(FolderRules.passes(file(name), condition: archives, now: now, tags: []), name)
        }
    }

    /// «Книга.fb2.zip» — книга: Totum её читает, а не распаковывает.
    func testZippedBookIsABookNotAnArchive() {
        let books = RuleCondition(field: .kind, test: .isOneOf, text: "book")
        let archives = RuleCondition(field: .kind, test: .isOneOf, text: "archive")
        XCTAssertTrue(FolderRules.passes(file("Книга.fb2.zip"), condition: books, now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("Книга.fb2.zip"), condition: archives, now: now, tags: []))
    }

    /// Ничего не выбрано — условие не дописано. «Не из ничего» подходило каждому файлу, и
    /// автоматическое правило вымело бы всю папку.
    func testKindWithNothingChosenTakesNoFile() {
        for text in ["", "  ", "картинки"] {
            for test in [RuleCondition.Test.isOneOf, .isNotOneOf] {
                let condition = RuleCondition(field: .kind, test: test, text: text)
                XCTAssertFalse(FolderRules.passes(file("снимок.jpg"), condition: condition,
                                                  now: now, tags: []), "\(test) «\(text)»")
            }
        }
    }

    /// Правила, где роды вписаны словами, читаются как прежде, а список пишет те же слова.
    func testKindsReadOldWordsAndWriteThemBack() {
        XCTAssertEqual(RuleKind.listed(in: "Image, VIDEO; officeDocument картинки"),
                       [.image, .video, .officedocument])
        XCTAssertEqual(RuleKind.text([.video, .image, .archive]), "image, video, archive")
        for kind in RuleKind.allCases {
            XCTAssertEqual(RuleKind.listed(in: RuleKind.text([kind])), [kind])
        }
    }

    func testEveryKindHasAName() {
        for kind in RuleKind.allCases {
            XCTAssertFalse(kind.localizedName.hasPrefix("rules.kind."), kind.rawValue)
        }
        XCTAssertEqual(Set(RuleKind.allCases.map(\.localizedName)).count, RuleKind.allCases.count,
                       "две одинаковые строки в списке не различить")
    }

    func testChangingTheFieldKeepsOnlyWhatStillMakesSense() {
        var condition = RuleCondition(field: .name, test: .matches, text: "отчёт*")
        condition.change(to: .kind)
        XCTAssertEqual(condition.test, .isOneOf)
        XCTAssertEqual(condition.text, "", "маска — не род файла")

        condition.text = RuleKind.text([.officedocument])
        condition.change(to: .name)
        XCTAssertEqual(condition.test, .matches)
        XCTAssertEqual(condition.text, "", "внутреннее слово маской не становится")

        condition.text = "jpg jpeg"
        condition.change(to: .ext)
        XCTAssertEqual(condition.text, ".jpg, .jpeg")
        condition.change(to: .ext)
        XCTAssertEqual(condition.text, ".jpg, .jpeg", "тот же признак ничего не трогает")
    }

    /// Правила, где метки вписаны словами, читаются как прежде; список пишет те же слова.
    func testTagsReadOldWordsAndWriteThemBack() {
        XCTAssertEqual(FinderTag.listed(in: "blue, RED; Красный"), [.red, .blue])
        XCTAssertEqual(FinderTag.text([.blue, .red]), "Red, Blue")
        for tag in FinderTag.allCases {
            XCTAssertEqual(FinderTag.listed(in: FinderTag.text([tag])), [tag])
        }
    }

    /// Метки выбираются галочками, поэтому слова в условии — внутренние, как у родов файла.
    func testChangingTheFieldToAndFromTags() {
        var condition = RuleCondition(field: .name, test: .matches, text: "отчёт*")
        condition.change(to: .tag)
        XCTAssertEqual(condition.test, .isOneOf)
        XCTAssertEqual(condition.text, "", "маска — не метка")

        condition.text = "Red, Blue"
        condition.change(to: .name)
        XCTAssertEqual(condition.text, "", "имя метки маской не становится")
    }

    func testSizeIsAskedInMegabytes() {
        let big = RuleCondition(field: .size, test: .isBigger, number: 10)
        XCTAssertTrue(FolderRules.passes(file("кино.mp4", size: 11 * 1024 * 1024),
                                         condition: big, now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("записка.txt", size: 900),
                                          condition: big, now: now, tags: []))
    }

    func testAgeIsAskedInDaysAgainstAPinnedNow() {
        let old = RuleCondition(field: .modified, test: .isOlder, number: 30)
        XCTAssertTrue(FolderRules.passes(file("старое.txt", daysOld: 31), condition: old,
                                         now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("вчерашнее.txt", daysOld: 1), condition: old,
                                          now: now, tags: []))
        let fresh = RuleCondition(field: .modified, test: .isNewer, number: 7)
        XCTAssertTrue(FolderRules.passes(file("вчерашнее.txt", daysOld: 1), condition: fresh,
                                         now: now, tags: []))
    }

    /// A date the filesystem never gave us must not quietly count as "very old" and sweep the
    /// file into the Trash.
    func testAMissingDateAnswersNo() {
        let condition = RuleCondition(field: .created, test: .isOlder, number: 1)
        XCTAssertFalse(FolderRules.passes(file("без даты.txt"), condition: condition,
                                          now: now, tags: []))
    }

    func testTagIsAskedByName() {
        let condition = RuleCondition(field: .tag, test: .isOneOf, text: "Red, Green")
        XCTAssertTrue(FolderRules.passes(file("важное.txt"), condition: condition,
                                         now: now, tags: [.green]))
        XCTAssertFalse(FolderRules.passes(file("важное.txt"), condition: condition,
                                          now: now, tags: [.blue]))
    }

    /// Поле, в которое ничего не вписано, — недописанное условие. «Не из» и «не подходит под» с таким
    /// полем подходили бы каждому файлу, и автоматическое правило увезло бы всю папку.
    func testAnUnfinishedConditionTakesNoFile() {
        let unfinished: [(RuleCondition.Field, [String])] = [
            (.name, ["", "   ", ";", "!", " , "]),
            (.ext, ["", "  ", ".", " , ."]),
            (.tag, ["", "  ", ",", "нет такой метки"]),
        ]
        for (field, texts) in unfinished {
            for text in texts {
                for test in field.tests {
                    let condition = RuleCondition(field: field, test: test, text: text)
                    XCTAssertFalse(FolderRules.passes(file("снимок.jpg"), condition: condition,
                                                      now: now, tags: [.red]),
                                   "\(field) \(test) «\(text)»")
                }
            }
        }
    }

    /// Дописанное «не из» работает как прежде, и файлы без расширения и без метки под него подходят.
    func testAFinishedExclusionStillTakesTheRest() {
        let notJpg = RuleCondition(field: .ext, test: .isNotOneOf, text: ".jpg")
        XCTAssertTrue(FolderRules.passes(file("договор.pdf"), condition: notJpg, now: now, tags: []))
        XCTAssertTrue(FolderRules.passes(file("README"), condition: notJpg, now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("снимок.jpg"), condition: notJpg, now: now, tags: []))

        let notRed = RuleCondition(field: .tag, test: .isNotOneOf, text: "Red")
        XCTAssertTrue(FolderRules.passes(file("а.txt"), condition: notRed, now: now, tags: []))
        XCTAssertTrue(FolderRules.passes(file("а.txt"), condition: notRed, now: now, tags: [.blue]))
        XCTAssertFalse(FolderRules.passes(file("а.txt"), condition: notRed, now: now, tags: [.red]))

        // Одни исключения в маске — тоже дописанное условие.
        let onlyExcludes = RuleCondition(field: .name, test: .matches, text: "!*.tmp")
        XCTAssertTrue(FolderRules.passes(file("а.txt"), condition: onlyExcludes, now: now, tags: []))
        XCTAssertFalse(FolderRules.passes(file("а.tmp"), condition: onlyExcludes, now: now, tags: []))
    }

    // MARK: - A whole rule

    func testAllConditionsVersusAnyOfThem() {
        let conditions = [
            RuleCondition(field: .ext, test: .isOneOf, text: "jpg"),
            RuleCondition(field: .size, test: .isBigger, number: 5),
        ]
        let strict = rule("оба", conditions)
        let loose = rule("любое", conditions, matchAll: false)
        let smallPicture = file("снимок.jpg", size: 1024)
        XCTAssertFalse(FolderRules.matches(smallPicture, rule: strict, now: now))
        XCTAssertTrue(FolderRules.matches(smallPicture, rule: loose, now: now))
    }

    func testFoldersAreLeftAloneUnlessAskedFor() {
        let condition = [RuleCondition(field: .name, test: .matches, text: "*")]
        XCTAssertFalse(FolderRules.matches(file("Папка", isDirectory: true),
                                           rule: rule("всё", condition), now: now))
        XCTAssertTrue(FolderRules.matches(file("Папка", isDirectory: true),
                                          rule: rule("всё", condition, includeFolders: true),
                                          now: now))
    }

    func testARuleWithoutConditionsAndADisabledOneTakeNothing() {
        XCTAssertFalse(FolderRules.matches(file("что угодно.txt"), rule: rule("пустое", []),
                                           now: now))
        var off = rule("выключено", [RuleCondition(field: .name, test: .matches, text: "*")])
        off.isEnabled = false
        XCTAssertFalse(FolderRules.matches(file("что угодно.txt"), rule: off, now: now))
    }

    func testTheParentRowIsNeverTouched() {
        let up = FileItem(path: "/дом", name: "..", fileExtension: "", size: 0,
                          isDirectory: true, isHidden: false, isSymlink: false,
                          permissions: "drwxr-xr-x", dateModified: now)
        let everything = rule("всё", [RuleCondition(field: .name, test: .matches, text: "*")],
                              includeFolders: true)
        XCTAssertTrue(FolderRules.plan(items: [up], rules: [everything], now: now).isEmpty)
    }

    // MARK: - The plan

    /// Two rules wanting the same file would each move it; the second would then act on a file
    /// that is no longer where the plan said. The first one written wins.
    func testTheFirstMatchingRuleTakesTheFile() {
        var toPictures = RuleAction(); toPictures.kind = .move
        toPictures.destination = "/дом/Картинки"
        var toTrash = RuleAction(); toTrash.kind = .trash
        let rules = [
            rule("картинки", [RuleCondition(field: .ext, test: .isOneOf, text: "jpg")],
                 action: toPictures),
            rule("большое вон", [RuleCondition(field: .size, test: .isBigger, number: 0)],
                 action: toTrash),
        ]
        let plan = FolderRules.plan(items: [file("снимок.jpg")], rules: rules, now: now)
        XCTAssertEqual(plan.count, 1)
        XCTAssertEqual(plan.first?.action.kind, .move)
        XCTAssertEqual(plan.first?.ruleName, "картинки")
        XCTAssertEqual(plan.first?.target, "/дом/Картинки/снимок.jpg")
    }

    /// Sorting by date has to use the FILE's date. Sorting last year's photographs into this
    /// year's folder is the one thing such a rule must never do.
    func testTheDateSubfolderComesFromTheFileNotFromToday() {
        var action = RuleAction()
        action.kind = .move
        action.destination = "/дом/Картинки"
        action.subfolder = "yyyy/MM"
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let old = file("прошлогоднее.jpg", daysOld: 400)
        let target = FolderRules.target(for: old, action: action, calendar: calendar)
        XCTAssertEqual(target, "/дом/Картинки/2024/09/прошлогоднее.jpg")
    }

    func testRenameUsesTheGroupRenameMasks() {
        var action = RuleAction()
        action.kind = .rename
        action.nameMask = "счёт-[N]"
        let target = FolderRules.target(for: file("2026.pdf"), action: action)
        XCTAssertEqual(target, "/дом/Загрузки/счёт-2026.pdf")
    }

    func testUnpackingGoesIntoAFolderNamedAfterTheArchive() {
        var action = RuleAction()
        action.kind = .unpack
        XCTAssertEqual(FolderRules.target(for: file("макеты.zip"), action: action),
                       "/дом/Загрузки/макеты")
    }

    func testTheActionsThatLeaveAFileWhereItIsNameNoTarget() {
        for kind in [RuleAction.Kind.trash, .tag, .shelf] {
            var action = RuleAction()
            action.kind = kind
            XCTAssertEqual(FolderRules.target(for: file("х.txt"), action: action), "",
                           "\(kind) не двигает файл")
        }
    }

    func testEveryFieldOffersOnlyTheTestsThatSuitIt() {
        for field in RuleCondition.Field.allCases {
            XCTAssertFalse(field.tests.isEmpty, "\(field) без единой проверки")
        }
        XCTAssertFalse(RuleCondition.Field.size.tests.contains(.matches),
                       "размер не сравнивают с маской")
        XCTAssertFalse(RuleCondition.Field.name.tests.contains(.isBigger))
    }
}

/// Keeping the rules. Order is the person's own arrangement and carries meaning — the first
/// match wins — so it has to survive being written down and read back.
final class FolderRuleStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: FolderRuleStore!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "fcxl.rules.\(UUID().uuidString)")
        store = FolderRuleStore(defaults: defaults)
    }

    private func rule(_ name: String, enabled: Bool = true) -> FolderRule {
        FolderRule(name: name, isEnabled: enabled,
                   branches: [RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf,
                                                                    text: "jpg")])])
    }

    func testNothingSavedIsAnEmptyList() {
        XCTAssertTrue(store.all().isEmpty)
        XCTAssertTrue(store.active().isEmpty)
    }

    func testRulesSurviveWritingAndReadingInTheSameOrder() {
        var second = rule("второе")
        second.branches[0].action.kind = .trash
        second.branches[0].matchAll = false
        second.includeFolders = true
        store.replaceAll([rule("первое"), second])

        let read = store.all()
        XCTAssertEqual(read.map(\.name), ["первое", "второе"], "порядок — это смысл, он сохраняется")
        XCTAssertEqual(read.last?.branches.first?.action.kind, .trash)
        XCTAssertFalse(read.last?.branches.first?.matchAll ?? true)
        XCTAssertTrue(read.last?.includeFolders ?? false)
        XCTAssertEqual(read.first?.branches.first?.conditions.first?.text, ".jpg",
                       "сохранение приводит список расширений в законченный вид")
    }

    /// The last extension typed never meets a separator, so it never gets its dot while typing.
    /// Saving is where the list is finished — nobody should have to type a trailing comma.
    func testSavingFinishesTheLastExtension() {
        let rule = FolderRule(name: "картинки", branches: [RuleBranch(conditions: [
            RuleCondition(field: .ext, test: .isOneOf, text: ".jpg, .jpeg, png"),
            RuleCondition(field: .name, test: .matches, text: "отчёт за май"),
        ])])
        store.replaceAll([rule])
        let read = store.all()
        XCTAssertEqual(read.first?.branches.first?.conditions.first?.text, ".jpg, .jpeg, .png")
        XCTAssertEqual(read.first?.branches.first?.conditions.last?.text, "отчёт за май",
                       "маска имени — не список расширений, её трогать нельзя")
    }

    func test_сохранениеПриводитРасширенияВоВсехРазвилках() {
        let rule = FolderRule(name: "две", branches: [
            RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf, text: "jpg")]),
            RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf, text: "mp4 mov")]),
        ])
        store.replaceAll([rule])
        XCTAssertEqual(store.all().first?.branches.map { $0.conditions.first?.text },
                       [".jpg", ".mp4, .mov"])
    }

    func test_развилкиИИначеПереживаютСохранение() {
        var trash = RuleAction(); trash.kind = .trash
        let since = Date(timeIntervalSince1970: 1_766_000_000)
        let rule = FolderRule(name: "загрузки", folder: "/дом/Загрузки", isAutomatic: true,
                              automaticSince: since, branches: [
                                  RuleBranch(conditions: [RuleCondition(field: .ext, test: .isOneOf,
                                                                        text: ".jpg")]),
                                  RuleBranch(matchAll: false, conditions: [
                                      RuleCondition(field: .size, test: .isBigger, number: 5)]),
                              ], otherwise: trash)
        store.replaceAll([rule])
        XCTAssertEqual(store.all(), [rule])
    }

    /// Одно испорченное правило не уносит с собой весь список.
    func test_нечитаемоеПравилоНеУноситОстальные() throws {
        let good = try JSONEncoder().encode(rule("целое"))
        let goodText = String(decoding: good, as: UTF8.self)
        let list = "[{\"name\": 5}, \(goodText)]"
        defaults.set(Data(list.utf8), forKey: FolderRuleStore.defaultsKey)
        XCTAssertEqual(store.all().map(\.name), ["целое"])
    }

    func testOnlySwitchedOnRulesAreRun() {
        store.replaceAll([rule("работает"), rule("отдыхает", enabled: false)])
        XCTAssertEqual(store.active().map(\.name), ["работает"])
        XCTAssertEqual(store.all().count, 2, "выключенное правило не потеряно, только не работает")
    }
}
