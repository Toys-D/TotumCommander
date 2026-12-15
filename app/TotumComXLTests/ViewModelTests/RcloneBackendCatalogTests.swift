import XCTest
@testable import TotumComXLApp

/// «Другое облако»: список хранилищ и поля формы берутся из описания самого rclone.
/// Здесь — наша половина: как это описание читается и что из него показывается.
final class RcloneBackendCatalogTests: XCTestCase {

    /// Кусочек настоящего описания (`rclone config providers`), урезанный до сути.
    private static let sample = """
    [
     {"Name":"mega","Description":"Mega","Prefix":"mega","Hide":false,"Options":[
       {"Name":"user","Help":"User name.","Type":"string","DefaultStr":"","Required":true,
        "IsPassword":false,"Sensitive":true,"Advanced":false,"Hide":0,"Exclusive":false},
       {"Name":"pass","Help":"Password.","Type":"string","DefaultStr":"","Required":true,
        "IsPassword":true,"Sensitive":false,"Advanced":false,"Hide":0,"Exclusive":false},
       {"Name":"2fa","Help":"The 2FA code of your MEGA account.\\nSecond line.","Type":"string",
        "DefaultStr":"","Required":false,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false},
       {"Name":"debug","Help":"Output more debug.","Type":"bool","DefaultStr":"false",
        "Required":false,"IsPassword":false,"Advanced":true,"Hide":0,"Exclusive":false},
       {"Name":"description","Help":"Description of the remote.","Type":"string","DefaultStr":"",
        "Required":false,"IsPassword":false,"Advanced":false,"Hide":3,"Exclusive":false}]},
     {"Name":"koofr","Description":"Koofr, Digi Storage and other Koofr-compatible storage providers",
      "Prefix":"koofr","Hide":false,"Options":[
       {"Name":"provider","Help":"Choose your storage provider.","Type":"string","DefaultStr":"",
        "Required":false,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false,
        "Examples":[{"Value":"koofr","Help":"Koofr, https://app.koofr.net/"},
                    {"Value":"digistorage","Help":"Digi Storage"},
                    {"Value":"other","Help":"Any other Koofr API compatible storage service"}]},
       {"Name":"endpoint","Help":"The Koofr API endpoint to use.","Type":"string","DefaultStr":"",
        "Required":true,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false,"Provider":"other"},
       {"Name":"user","Help":"Your user name.","Type":"string","DefaultStr":"","Required":true,
        "IsPassword":false,"Sensitive":true,"Advanced":false,"Hide":0,"Exclusive":false},
       {"Name":"password","Help":"Your password for rclone.","Type":"string","DefaultStr":"",
        "Required":true,"IsPassword":true,"Advanced":false,"Hide":0,"Exclusive":false,"Provider":"koofr"},
       {"Name":"password","Help":"Your password for rclone (other).","Type":"string","DefaultStr":"",
        "Required":true,"IsPassword":true,"Advanced":false,"Hide":0,"Exclusive":false,"Provider":"other"}]},
     {"Name":"zoho","Description":"Zoho","Prefix":"zoho","Hide":false,"Options":[
       {"Name":"client_id","Help":"OAuth Client Id.","Type":"string","DefaultStr":"","Required":false,
        "IsPassword":false,"Sensitive":true,"Advanced":false,"Hide":0,"Exclusive":false},
       {"Name":"region","Help":"Zoho region to connect to.","Type":"string","DefaultStr":"",
        "Required":false,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false,
        "Examples":[{"Value":"com","Help":"United states / Global"},{"Value":"eu","Help":"Europe"}]},
       {"Name":"token","Help":"OAuth Access Token as a JSON blob.","Type":"string","DefaultStr":"",
        "Required":false,"IsPassword":false,"Sensitive":true,"Advanced":true,"Hide":0,"Exclusive":false}]},
     {"Name":"google cloud storage","Description":"Google Cloud Storage (this is not Google Drive)",
      "Prefix":"gcs","Hide":false,"Options":[
       {"Name":"anonymous","Help":"Access public buckets without credentials.","Type":"bool",
        "DefaultStr":"false","Required":false,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false}]},
     {"Name":"seafile","Description":"seafile","Prefix":"seafile","Hide":false,"Options":[]},
     {"Name":"drive","Description":"Google Drive","Prefix":"drive","Hide":false,"Options":[]},
     {"Name":"sftp","Description":"SSH/SFTP","Prefix":"sftp","Hide":false,"Options":[]},
     {"Name":"crypt","Description":"Encrypt/Decrypt a remote","Prefix":"crypt","Hide":false,"Options":[
       {"Name":"remote","Help":"Remote to encrypt/decrypt.","Type":"string","DefaultStr":"",
        "Required":true,"IsPassword":false,"Advanced":false,"Hide":0,"Exclusive":false}]},
     {"Name":"local","Description":"Local Disk","Prefix":"local","Hide":false,"Options":[]},
     {"Name":"tardigrade","Description":"Storj Decentralized Cloud Storage","Prefix":"tardigrade",
      "Hide":true,"Options":[]}
    ]
    """

    private var all: [RcloneBackend] { RcloneBackendCatalog.parse(Data(Self.sample.utf8)) }
    private func backend(_ name: String) throws -> RcloneBackend {
        try XCTUnwrap(all.first { $0.name == name }, "в описании есть \(name)")
    }

    func test_описаниеЧитается() throws {
        XCTAssertEqual(all.count, 10)
        let mega = try backend("mega")
        XCTAssertEqual(mega.title, "Mega")
        XCTAssertEqual(mega.options.map(\.name), ["user", "pass", "2fa", "debug", "description"])
        let pass = mega.options[1]
        XCTAssertTrue(pass.isPassword)
        XCTAssertTrue(pass.isRequired)
        XCTAssertTrue(mega.options[0].isSensitive)
        XCTAssertTrue(mega.options[3].isAdvanced)
        XCTAssertTrue(mega.options[4].isHidden)
        XCTAssertEqual(try backend("koofr").options[0].choices.map(\.value), ["koofr", "digistorage", "other"])
        XCTAssertEqual(try backend("google cloud storage").prefix, "gcs")
        XCTAssertEqual(try backend("seafile").title, "Seafile", "название — с большой буквы")
        XCTAssertEqual(RcloneBackendCatalog.parse(Data("не json".utf8)), [], "мусор — пустой список, не падение")
    }

    /// В «другие облака» не идут те, у кого в окне своя плитка (облака и серверы), служебные
    /// обёртки и то, что rclone сам прячет.
    func test_вСпискеТолькоДругиеОблака_поАлфавиту() {
        XCTAssertEqual(RcloneBackendCatalog.offered(all).map(\.name),
                       ["google cloud storage", "koofr", "mega", "seafile", "zoho"])
    }

    func test_поискПоНазваниюИИмени() {
        let list = RcloneBackendCatalog.offered(all)
        XCTAssertEqual(RcloneBackendCatalog.search(list, "  digi ").map(\.name), ["koofr"])
        XCTAssertEqual(RcloneBackendCatalog.search(list, "GCS").map(\.name), [], "приставка флагов — не имя")
        XCTAssertEqual(RcloneBackendCatalog.search(list, "google cloud").map(\.name), ["google cloud storage"])
        XCTAssertEqual(RcloneBackendCatalog.search(list, "").count, list.count)
    }

    /// В форме — только простые поля: без «для знатоков», без скрытых и без ключей приложения.
    func test_поляФормы_толькоПростые() throws {
        let mega = try backend("mega")
        XCTAssertEqual(RcloneBackendCatalog.fields(of: mega, values: [:]).map(\.name), ["user", "pass", "2fa"])
        let zoho = try backend("zoho")
        XCTAssertEqual(RcloneBackendCatalog.fields(of: zoho, values: [:]).map(\.name), ["region"],
                       "client_id — для тех, кто завёл своё приложение; в простой форме его нет")
    }

    /// Поля зависят от поставщика: у Koofr пароль свой, у «другого» ещё и адрес.
    func test_поляЗависятОтПоставщика() throws {
        let koofr = try backend("koofr")
        var values = RcloneBackendCatalog.initialValues(of: koofr)
        XCTAssertEqual(values["provider"], "koofr", "поставщик выбран сразу: от него зависят поля")
        XCTAssertEqual(RcloneBackendCatalog.fields(of: koofr, values: values).map(\.help),
                       ["Choose your storage provider.", "Your user name.", "Your password for rclone."])
        values["provider"] = "other"
        XCTAssertEqual(RcloneBackendCatalog.fields(of: koofr, values: values).map(\.name),
                       ["provider", "endpoint", "user", "password"])
        XCTAssertEqual(RcloneBackendCatalog.fields(of: koofr, values: values).last?.help,
                       "Your password for rclone (other).")

        XCTAssertTrue(RcloneBackendCatalog.matches(filter: "", provider: "koofr"))
        XCTAssertTrue(RcloneBackendCatalog.matches(filter: "koofr,other", provider: "other"))
        XCTAssertFalse(RcloneBackendCatalog.matches(filter: "koofr,other", provider: "digistorage"))
        XCTAssertTrue(RcloneBackendCatalog.matches(filter: "!koofr,other", provider: "digistorage"))
        XCTAssertFalse(RcloneBackendCatalog.matches(filter: "!koofr,other", provider: "koofr"))
    }

    func test_пустыеОбязательныеПоляНазываются() throws {
        let mega = try backend("mega")
        var values = RcloneBackendCatalog.initialValues(of: mega)
        XCTAssertEqual(RcloneBackendCatalog.missing(in: mega, values: values).map(\.name), ["user", "pass"])
        values["user"] = "  ivan@example.com "
        values["pass"] = " секрет "
        XCTAssertEqual(RcloneBackendCatalog.missing(in: mega, values: values), [])
        // Необязательное пустое rclone не отдаётся; пароль — как набран, с пробелами.
        XCTAssertEqual(RcloneBackendCatalog.parameters(of: mega, values: values),
                       ["user": "ivan@example.com", "pass": " секрет "])
    }

    /// В аргументы процесса входа через браузер (их видно в `ps`) идёт только несекретное.
    func test_вАргументыПроцесса_толькоНесекретное() throws {
        let zoho = try backend("zoho")
        XCTAssertEqual(RcloneBackendCatalog.openParameters(of: zoho, values: ["region": "eu"]), ["region": "eu"])
        let mega = try backend("mega")
        XCTAssertEqual(RcloneBackendCatalog.openParameters(
            of: mega, values: ["user": "ivan@example.com", "pass": "секрет", "2fa": "123456"]),
                       ["2fa": "123456"])
        let gcs = try backend("google cloud storage")
        XCTAssertEqual(RcloneBackendCatalog.parameters(of: gcs, values: ["anonymous": "false"]), [:],
                       "значение по умолчанию не отдаётся")
        XCTAssertEqual(RcloneBackendCatalog.parameters(of: gcs, values: ["anonymous": "true"]),
                       ["anonymous": "true"])
    }

    /// Имя подключения rclone принимает не любое: ни запятых, ни скобок, ни пробела по краям.
    func test_имяПодключения() throws {
        XCTAssertEqual(RcloneBackendCatalog.connectionName(for: try backend("koofr")), "Koofr")
        XCTAssertEqual(RcloneBackendCatalog.connectionName(for: try backend("google cloud storage")),
                       "Google Cloud Storage")
        XCTAssertEqual(RcloneBackendCatalog.connectionName(for: try backend("mega")), "Mega")
        XCTAssertEqual(RcloneBackendCatalog.cleanName("  Мой: диск/2 (рабочий)  "), "Мой диск 2 рабочий")
        XCTAssertEqual(RcloneBackendCatalog.cleanName("-минус"), "минус", "с минуса имя начинаться не может")
        XCTAssertEqual(RcloneBackendCatalog.cleanName("a.b_c+d@e-f"), "a.b_c+d@e-f")
        XCTAssertEqual(RcloneBackendCatalog.cleanName("///"), "")
    }

    func test_подписиПолей() {
        XCTAssertEqual(RcloneBackendCatalog.label(for: RcloneOption(name: "pass")), L("rclone.field.password"))
        XCTAssertEqual(RcloneBackendCatalog.label(for: RcloneOption(name: "password")), L("rclone.field.password"))
        XCTAssertEqual(RcloneBackendCatalog.label(for: RcloneOption(name: "user")), L("rclone.field.user"))
        XCTAssertEqual(RcloneBackendCatalog.label(for: RcloneOption(name: "storage_class")), "Storage class",
                       "незнакомое поле — как у rclone, только читаемо")
    }
}
