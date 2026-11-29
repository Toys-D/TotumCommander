import Foundation
import XCTest

@testable import TotumComXLApp

/// Одиночный сжатый файл («таблица.csv.gz»): программа видит в нём один файл и распаковывает
/// его, а не пустую папку. Раньше текст внутри ядро принимало за опись mtree — ноль записей.
final class SingleStreamArchiveTests: XCTestCase {

    private let bridge = CoreBridgeService()
    private var root = ""

    override func setUpWithError() throws {
        root = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fcxl-single-stream-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: root)
        super.tearDown()
    }

    private func path(_ name: String) -> String { (root as NSString).appendingPathComponent(name) }

    private var rows: String {
        (0..<300).map { "NET,7,2,\(1000 + $0),500,0,10.1234,20.5678,250,12,1,\(1700000000 + $0)\n" }
            .joined()
    }

    /// Сжимает текст системным gzip — как файл приходит со стороны.
    private func gzipped(_ text: String, as name: String) throws -> String {
        let source = path("plain.csv")
        try text.write(toFile: source, atomically: true, encoding: .utf8)
        let archive = path(name)
        FileManager.default.createFile(atPath: archive, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-c", source]
        process.standardOutput = try FileHandle(forWritingTo: URL(fileURLWithPath: archive))
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        try FileManager.default.removeItem(atPath: source)
        return archive
    }

    func test_списокОдиночногоGz_одинФайлСИменемИРазмером() throws {
        let text = rows
        let archive = try gzipped(text, as: "cells.csv.gz")

        let entries = try bridge.listArchiveEntries(archivePath: archive)
        XCTAssertEqual(entries.map(\.path), ["cells.csv"])
        XCTAssertEqual(entries.first?.isDirectory, false)
        XCTAssertEqual(entries.first?.uncompressedSize, UInt64(text.utf8.count))
    }

    func test_распаковкаОдиночногоGz_даётФайл() throws {
        let text = rows
        let archive = try gzipped(text, as: "cells.csv.gz")
        let out = path("out")
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

        try bridge.extractArchiveAll(archivePath: archive, destinationPath: out,
                                     overwriteExisting: false) { _, _, _, _, _, _ in }

        let contents = try FileManager.default.contentsOfDirectory(atPath: out)
        XCTAssertEqual(contents, ["cells.csv"], "в папке распаковки — сам файл, а не пусто")
        XCTAssertEqual(try String(contentsOfFile: (out as NSString).appendingPathComponent("cells.csv"),
                                  encoding: .utf8), text)
    }
}
