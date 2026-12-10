import XCTest
@testable import TotumComXLApp

/// Дата папки для памяти списков — одним `stat`. Раньше её брал `attributesOfItem`, а он
/// заодно перечисляет расширенные атрибуты (listxattr): на сетевом томе это вопрос серверу, и
/// при возврате в программу перечитка панели ждала его в главном потоке.
final class FolderStampTests: XCTestCase {

    private var folder: String!

    override func setUpWithError() throws {
        folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-stamp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: folder)
    }

    func test_датаПапки_какУФайловойСистемы() throws {
        let stamp = Date(timeIntervalSince1970: 1_700_000_000.5)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: folder)
        let date = try XCTUnwrap(PanelViewModel.folderModificationDate(atPath: folder))
        XCTAssertEqual(date.timeIntervalSince1970, stamp.timeIntervalSince1970, accuracy: 0.001)
    }

    func test_нетПапки_нетДаты() {
        XCTAssertNil(PanelViewModel.folderModificationDate(atPath: folder + "/нет-такой"))
        let file = folder + "/файл.txt"
        FileManager.default.createFile(atPath: file, contents: Data("x".utf8))
        XCTAssertNil(PanelViewModel.folderModificationDate(atPath: file), "файл — не папка")
    }
}
