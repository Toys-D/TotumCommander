import SwiftUI
import XCTest
@testable import TotumComXLApp

/// Как выглядит окно «Новое подключение».
///
/// Внешность проверяется картинкой: окно рисуется в файл, и на него можно посмотреть — это
/// быстрее и надёжнее, чем щёлкать по живой программе и описывать увиденное словами.
/// Заодно это проверка, что вид вообще собирается: SwiftUI умеет разваливаться только
/// в работе, и без такой отрисовки поломка нашлась бы у человека.
@MainActor
final class NewConnectionLookTests: XCTestCase {

    private static var folder: String {
        ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] ?? NSTemporaryDirectory()
    }

    func test_окноРисуетсяВОбеихТемах() throws {
        for (name, scheme) in [("светлая", ColorScheme.light), ("тёмная", ColorScheme.dark)] {
            // Тема задаётся окружением SwiftUI, а не `NSAppearance.current`: последнее
            // ImageRenderer не слушает, и «тёмная» картинка выходила такой же светлой —
            // проверка врала бы, показывая одно и то же дважды.
            NSAppearance.current = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)

            // Рисуются сами плитки: ImageRenderer не умеет разворачивать ScrollView и
            // отдаёт пустоту вместо содержимого — проверять было бы нечего.
            let view = NewConnectionDialogView(session: FCXLDialogSession()).chooser
                .frame(width: 520)
                .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
                .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            renderer.proposedSize = ProposedViewSize(width: 520, height: nil)

            let image = try XCTUnwrap(renderer.nsImage, "окно нарисовалось (\(name))")
            XCTAssertGreaterThan(image.size.width, 100)

            let data = try XCTUnwrap(image.tiffRepresentation)
            let png = try XCTUnwrap(NSBitmapImageRep(data: data)?
                .representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: Self.folder + "/подключение-\(name).png"))
        }
    }

    /// Шаг «как подключить облако» в том же окне: Google Drive (оба пути открыты) и Box с
    /// уже подключённым аккаунтом (через программу — нельзя), в обеих темах.
    func test_путиОблакаРисуютсяВОбеихТемах() throws {
        for (name, scheme) in [("светлая", ColorScheme.light), ("тёмная", ColorScheme.dark)] {
            NSAppearance.current = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            for (kind, provider, route) in [("google", CloudProvider.googleDrive, CloudAccountAdding.AppRoute.open),
                                            ("box", CloudProvider.box, .unavailable)] {
                let view = CloudRoutesView(provider: provider, appRoute: route, connected: true,
                                           disabled: false, onApp: {}, onBrowser: {})
                    .padding(20)
                    .frame(width: 520)
                    .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.96))
                    .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                renderer.proposedSize = ProposedViewSize(width: 520, height: nil)
                let image = try XCTUnwrap(renderer.nsImage, "шаг нарисовался (\(kind), \(name))")
                XCTAssertGreaterThan(image.size.height, 100)
                let data = try XCTUnwrap(image.tiffRepresentation)
                let png = try XCTUnwrap(NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: Self.folder + "/пути-облака-\(kind)-\(name).png"))
            }
        }
    }

    // MARK: - «Другое облако»

    private static let megaLike = RcloneBackend(name: "mega", title: "Mega", options: [
        RcloneOption(name: "user", help: "User name.", isRequired: true, isSensitive: true),
        RcloneOption(name: "pass", help: "Password.", isRequired: true, isPassword: true),
        RcloneOption(name: "2fa", help: "The 2FA code of your MEGA account if the account is set up with one")
    ])
    private static let koofrLike = RcloneBackend(
        name: "koofr", title: "Koofr, Digi Storage and other Koofr-compatible storage providers", options: [
            RcloneOption(name: "provider", help: "Choose your storage provider.",
                         choices: [.init(value: "koofr", help: "Koofr, https://app.koofr.net/"),
                                   .init(value: "other", help: "Any other Koofr API compatible storage service")]),
            RcloneOption(name: "endpoint", help: "The Koofr API endpoint to use.", isRequired: true, provider: "other"),
            RcloneOption(name: "user", help: "Your user name.", isRequired: true, isSensitive: true),
            RcloneOption(name: "password",
                         help: "Your password for rclone generate one at https://app.koofr.net/app/admin/preferences/password.",
                         isRequired: true, isPassword: true, provider: "koofr"),
            RcloneOption(name: "speedup_enable", help: "Skip full upload if there is another file with same data hash.",
                         type: "bool", defaultValue: "true")
        ])

    /// Шаг «Другое облако»: список, форма (с выбором, паролем и переключателем) и вопрос
    /// rclone — в обеих темах. Поля тут настоящие, из AppKit, поэтому рисуется окном, а не
    /// `ImageRenderer`: тот вместо них оставил бы заглушки.
    @MainActor
    func test_другоеОблакоРисуетсяВОбеихТемах() async throws {
        let question = RcloneQuestion(
            name: "config_type", help: "Type of authentication.", defaultValue: "standard", isExclusive: true,
            choices: [.init(value: "standard", help: "Standard authentication.\nUse this if you are a normal user."),
                      .init(value: "legacy", help: "Legacy authentication.")])
        let engine = OtherCloudModel.Engine(
            catalog: { [Self.koofrLike, Self.megaLike,
                        RcloneBackend(name: "protondrive", title: "Proton Drive"),
                        RcloneBackend(name: "pikpak", title: "PikPak")] },
            takenNames: { [] },
            setUp: { _, _, _, _ in .ask(question, state: "s", complaint: "") },
            authorize: { _, _, _ in "" }, verify: { _ in }, delete: { _ in })

        func model(at stage: String) async -> OtherCloudModel {
            let model = OtherCloudModel(engine: engine)
            model.load()
            await model.loading?.value
            guard stage != "список" else { return model }
            model.choose(Self.koofrLike)
            await model.naming?.value
            model.values["user"] = "ivan@example.com"
            guard stage != "форма" else { return model }
            if stage == "ошибка" {
                model.submit()                       // пароль не набран
                await model.work?.value
                return model
            }
            model.values["password"] = "слово"
            model.submit()
            await model.work?.value
            return model
        }

        for stage in ["список", "форма", "ошибка", "вопрос"] {
            let model = await model(at: stage)
            switch stage {
            case "список": XCTAssertEqual(model.stage, .list)
            case "вопрос": XCTAssertEqual(model.stage, .question(question))
            default: XCTAssertEqual(model.stage, .form)
            }
            for (theme, appearanceName) in [("светлая", NSAppearance.Name.aqua), ("тёмная", .darkAqua)] {
                let host = NSHostingView(rootView: OtherCloudView(model: model, accent: .purple)
                    .frame(width: 520)
                    .padding(.vertical, 12)
                    .background(Color(nsColor: .windowBackgroundColor)))
                host.appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
                host.frame.size = host.fittingSize
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(host.bounds.height, 100, "\(stage), \(theme)")
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: Self.folder + "/другое-облако-\(stage)-\(theme).png"))
            }
        }
    }

    /// Пункты выбора в поле с вариантами: пустой — только когда поле можно оставить пустым,
    /// «другое значение» — только когда rclone не настаивает на вариантах.
    func test_пунктыВыбораВПоле() {
        let choices = [RcloneOption.Choice(value: "com", help: "United states / Global"),
                       RcloneOption.Choice(value: "eu", help: "Europe")]
        XCTAssertEqual(OtherCloudView.items(for: RcloneOption(name: "region", choices: choices), choices: choices),
                       ["", "com", "eu", "\n"])
        XCTAssertEqual(OtherCloudView.items(
            for: RcloneOption(name: "service", defaultValue: "drive", isExclusive: true, choices: choices),
            choices: choices), ["com", "eu"], "есть умолчание и выбор строгий")
        XCTAssertEqual(OtherCloudView.items(for: RcloneOption(name: "provider", choices: choices), choices: choices),
                       ["com", "eu", "\n"], "поставщик пустым не бывает: от него зависят поля")

        XCTAssertEqual(OtherCloudView.title(of: "eu", in: choices), "eu — Europe")
        XCTAssertEqual(OtherCloudView.title(of: "", in: choices), L("rclone.other.notChosen"))
        XCTAssertEqual(OtherCloudView.title(of: "\n", in: choices), L("rclone.other.custom"))
        XCTAssertEqual(OtherCloudView.title(of: "true", in: [.init(value: "true", help: "True")]), "true",
                       "подсказка, повторяющая значение, не дублируется")
        XCTAssertEqual(OtherCloudView.firstParagraph(of: "Password.\nSee the docs.\n\nLong story."),
                       "Password. See the docs.")
    }

    /// Mega в списке подключений зовётся «Mega», а не «rclone».
    func test_другоеОблакоВСпискеЗовётсяПоИмени() {
        let key = "fcxl.test.backendTitles.\(UUID().uuidString)"
        let kept = RcloneBackendCatalog.titlesKey
        RcloneBackendCatalog.titlesKey = key
        defer {
            RcloneBackendCatalog.titlesKey = kept
            UserDefaults.standard.removeObject(forKey: key)
        }
        let mega = RemoteConnection(label: "Mega 2", proto: .rclone, rcloneRemote: "Mega 2", cloudService: "mega")
        XCTAssertEqual(mega.kindTitle, RemoteProtocol.rclone.displayName, "пока названия не знаем")
        UserDefaults.standard.set(["mega": "Mega"], forKey: key)
        XCTAssertEqual(mega.kindTitle, "Mega")
        XCTAssertEqual(RemoteConnection(proto: .rclone, rcloneRemote: "x").kindTitle,
                       RemoteProtocol.rclone.displayName, "хранилище без службы — как было")
    }
}
