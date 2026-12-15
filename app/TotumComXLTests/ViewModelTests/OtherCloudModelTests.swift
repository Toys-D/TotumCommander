import XCTest
@testable import TotumComXLApp

/// «Другое облако»: логика шага без rclone, сети и браузера — их заменяет учебный двойник,
/// который записывает, о чём его просили. Вторую половину (что rclone и правда так
/// отвечает) проверяет `RcloneRealTests`.
@MainActor
final class OtherCloudModelTests: XCTestCase {

    private let mega = RcloneBackend(name: "mega", title: "Mega", prefix: "mega", options: [
        RcloneOption(name: "user", isRequired: true, isSensitive: true),
        RcloneOption(name: "pass", isRequired: true, isPassword: true),
        RcloneOption(name: "2fa")
    ])
    private let zoho = RcloneBackend(name: "zoho", title: "Zoho", prefix: "zoho", options: [
        RcloneOption(name: "region", choices: [.init(value: "com", help: ""), .init(value: "eu", help: "")])
    ])

    /// Двойник rclone: отвечает заготовленным и записывает просьбы.
    private final class Fake {
        var turns: [RcloneSetupTurn] = []
        var taken: [String] = []
        var verifyError: Error?
        var setUps: [(name: String, type: String, parameters: [String: String], reply: String?)] = []
        var authorized: [[String: String]] = []
        var verified: [String] = []
        var deleted: [String] = []
        var opened: [URL] = []
    }

    private func model(_ fake: Fake, backends: [RcloneBackend]) -> OtherCloudModel {
        let model = OtherCloudModel(engine: OtherCloudModel.Engine(
            catalog: { backends },
            takenNames: { fake.taken },
            setUp: { name, type, parameters, reply in
                fake.setUps.append((name, type, parameters, reply.map { "\($0.state)=\($0.result)" }))
                return fake.turns.isEmpty ? .done : fake.turns.removeFirst()
            },
            authorize: { _, open, onLink in
                fake.authorized.append(open)
                onLink(URL(string: "http://127.0.0.1:53682/auth?state=x")!)
                return "ПРОПУСК"
            },
            verify: { name in
                fake.verified.append(name)
                if let error = fake.verifyError { throw error }
            },
            delete: { fake.deleted.append($0) }))
        model.openLink = { fake.opened.append($0) }
        return model
    }

    private func ready(_ fake: Fake, choose backend: RcloneBackend) async -> OtherCloudModel {
        let model = model(fake, backends: [mega, zoho])
        model.load()
        await model.loading?.value
        model.choose(backend)
        await model.naming?.value
        return model
    }

    func test_списокЧитаетсяИИщется() async {
        let model = model(Fake(), backends: [mega, zoho])
        XCTAssertEqual(model.stage, .loading)
        model.load()
        await model.loading?.value
        XCTAssertEqual(model.stage, .list)
        XCTAssertEqual(model.shown.map(\.name), ["mega", "zoho"])
        model.query = "zo"
        XCTAssertEqual(model.shown.map(\.name), ["zoho"])
        XCTAssertFalse(model.back(), "со списка «Назад» ведёт к плиткам")
    }

    /// Логин и пароль: один заход, проверка — и готово. Имя — свободное.
    func test_облакоСПаролем_заводитсяИПроверяется() async {
        let fake = Fake()
        fake.taken = ["Mega"]
        let model = await ready(fake, choose: mega)
        XCTAssertEqual(model.stage, .form)
        XCTAssertEqual(model.name, "Mega 2", "занятое имя не предлагается")
        XCTAssertEqual(model.fields.map(\.name), ["user", "pass", "2fa"])

        var done: [String] = []
        model.onDone = { name, backend in done.append("\(name):\(backend.name)") }
        model.values["user"] = "ivan@example.com"
        model.values["pass"] = "Тайное-Слово-1"
        XCTAssertTrue(model.canSubmit)
        model.submit()
        await model.work?.value

        XCTAssertEqual(fake.setUps.count, 1)
        XCTAssertEqual(fake.setUps.first?.name, "Mega 2")
        XCTAssertEqual(fake.setUps.first?.type, "mega")
        XCTAssertEqual(fake.setUps.first?.parameters, ["user": "ivan@example.com", "pass": "Тайное-Слово-1"])
        XCTAssertEqual(fake.verified, ["Mega 2"], "вход проверен до того, как окно закрылось")
        XCTAssertEqual(done, ["Mega 2:mega"])
        XCTAssertEqual(fake.deleted, [], "заведённое не убирается")
    }

    func test_пустоеОбязательноеПоле_rcloneНеТревожим() async {
        let fake = Fake()
        let model = await ready(fake, choose: mega)
        model.values["user"] = "ivan@example.com"
        model.submit()
        await model.work?.value
        XCTAssertEqual(fake.setUps.count, 0)
        XCTAssertEqual(model.trouble, L("rclone.other.fillIn", L("rclone.field.password")))
        XCTAssertEqual(model.stage, .form)
    }

    /// Занятое имя перезаписало бы чужое хранилище — так нельзя.
    func test_занятоеИмя_неПерезаписывается() async {
        let fake = Fake()
        fake.taken = ["Рабочее"]
        let model = await ready(fake, choose: mega)
        model.name = " Рабочее "
        model.values["user"] = "ivan@example.com"
        model.values["pass"] = "п"
        model.submit()
        await model.work?.value
        XCTAssertEqual(fake.setUps.count, 0)
        XCTAssertEqual(fake.deleted, [], "и уж точно не удаляется")
        XCTAssertEqual(model.trouble, L("rclone.other.nameTaken", "Рабочее"))

        model.name = "///"
        model.submit()
        await model.work?.value
        XCTAssertEqual(model.trouble, L("rclone.other.needName"))
    }

    /// Вопрос rclone показывается человеку, а его ответ уходит обратно.
    func test_вопросRclone_доходитИОтветУходит() async {
        let fake = Fake()
        let question = RcloneQuestion(name: "config_type", help: "Type of authentication.",
                                      defaultValue: "standard", isExclusive: true,
                                      choices: [.init(value: "standard", help: ""), .init(value: "legacy", help: "")])
        fake.turns = [.ask(question, state: "s1", complaint: ""), .done]
        let model = await ready(fake, choose: zoho)
        var done = 0
        model.onDone = { _, _ in done += 1 }
        model.values["region"] = "eu"
        model.submit()
        await model.work?.value

        XCTAssertEqual(model.stage, .question(question))
        XCTAssertEqual(model.reply, "standard", "предложено то, что предлагает rclone")
        XCTAssertEqual(done, 0)
        model.reply = "legacy"
        model.submit()
        await model.work?.value

        XCTAssertEqual(fake.setUps.map(\.reply), [nil, "s1=legacy"])
        XCTAssertEqual(fake.setUps.last?.parameters, ["region": "eu"], "поля уходят с каждым заходом")
        XCTAssertEqual(done, 1)
    }

    func test_обязательныйОтветПустымНеУходит() async {
        let fake = Fake()
        let question = RcloneQuestion(name: "config_login_token", isRequired: true)
        fake.turns = [.ask(question, state: "s1", complaint: "")]
        let model = await ready(fake, choose: zoho)
        model.submit()
        await model.work?.value
        model.submit()
        await model.work?.value
        XCTAssertEqual(fake.setUps.count, 1, "пустой ответ rclone не отправлен")
        XCTAssertEqual(model.trouble, L("rclone.other.needAnswer"))
    }

    /// Служба со входом через браузер: ведём в браузер, пропуск кладём в настройку.
    func test_входВБраузере_пропускЛожитсяВНастройку() async {
        let fake = Fake()
        fake.turns = [.browser, .done]
        let model = await ready(fake, choose: zoho)
        var done: [String] = []
        model.onDone = { name, _ in done.append(name) }
        model.values["region"] = "eu"
        model.submit()
        await model.work?.value

        XCTAssertEqual(fake.authorized, [["region": "eu"]], "регион нужен уже при входе")
        XCTAssertEqual(fake.opened.map(\.host), ["127.0.0.1"], "браузер открыт нами")
        XCTAssertEqual(fake.setUps.count, 2)
        XCTAssertEqual(fake.setUps.last?.parameters, ["region": "eu", "token": "ПРОПУСК"])
        XCTAssertNil(fake.setUps.last?.reply ?? nil, "с пропуском разговор начинается заново")
        XCTAssertEqual(done, ["Zoho"])
    }

    /// Вход не принят: заведённое убирается, человек остаётся в форме с объяснением.
    func test_проверкаНеПрошла_огрызокУбран() async {
        let fake = Fake()
        fake.verifyError = RemoteFileSystemError.authenticationFailed("неверный пароль")
        let model = await ready(fake, choose: mega)
        var done = 0
        model.onDone = { _, _ in done += 1 }
        model.values["user"] = "ivan@example.com"
        model.values["pass"] = "не тот"
        model.submit()
        await model.work?.value

        XCTAssertEqual(done, 0)
        XCTAssertEqual(fake.deleted, ["Mega"])
        XCTAssertEqual(model.stage, .form)
        XCTAssertTrue(model.trouble?.contains("неверный пароль") == true, model.trouble ?? "nil")
        XCTAssertEqual(model.values["pass"], "не тот", "набранное не теряется")
    }

    /// Ушли посреди вопроса — «Назад» или закрыли окно: начатое хранилище не остаётся.
    func test_уходПосредиВопроса_огрызокУбран() async {
        let question = RcloneQuestion(name: "config_login_token", isRequired: true)
        for leave in ["назад", "закрыть"] {
            let fake = Fake()
            fake.turns = [.ask(question, state: "s1", complaint: "")]
            let model = await ready(fake, choose: zoho)
            model.submit()
            await model.work?.value
            XCTAssertEqual(model.stage, .question(question))

            if leave == "назад" {
                XCTAssertTrue(model.back(), "с вопроса «Назад» ведёт в форму")
                XCTAssertEqual(model.stage, .form)
            } else {
                model.cancel()
            }
            await model.work?.value
            XCTAssertEqual(fake.deleted, ["Zoho"], leave)
        }
    }

    func test_назадИзФормы_кСписку() async {
        let model = await ready(Fake(), choose: mega)
        XCTAssertTrue(model.back())
        XCTAssertEqual(model.stage, .list)
        XCTAssertNil(model.chosen)
    }
}
