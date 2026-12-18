import AVFoundation
import CoreVideo
import XCTest
@testable import TotumComXLApp

/// Сведения о видео и звуке: подписи и числа, записи настройки кодеков, чтение настоящих
/// файлов через macOS и своё чтение Matroska.
final class MediaInfoTests: XCTestCase {

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mediainfo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private var sep: String { AppLanguage.displayLocale.decimalSeparator ?? "." }

    private var clipPath: String {
        FileManager.default.currentDirectoryPath + "/app/TotumComXLTests/Fixtures/Video/clip.mp4"
    }

    // MARK: - Подписи и числа

    func test_длительностьЧасыМинутыСекунды() {
        XCTAssertEqual(MediaInfoText.duration(3), "0:03")
        XCTAssertEqual(MediaInfoText.duration(192.4), "3:12")
        XCTAssertEqual(MediaInfoText.duration(3725), "1:02:05")
        XCTAssertNil(MediaInfoText.duration(0))
        XCTAssertNil(MediaInfoText.duration(.nan))
    }

    func test_битрейтКилобитыИМегабиты() {
        XCTAssertEqual(MediaInfoText.bitrate(320_000), String(format: L("mediainfo.unit.kbps"), "320"))
        XCTAssertEqual(MediaInfoText.bitrate(12_400_000),
                       String(format: L("mediainfo.unit.mbps"), "12\(sep)4"))
        XCTAssertNil(MediaInfoText.bitrate(0))
    }

    func test_частотаДискретизации() {
        XCTAssertEqual(MediaInfoText.sampleRate(48_000), String(format: L("mediainfo.unit.khz"), "48"))
        XCTAssertEqual(MediaInfoText.sampleRate(44_100), String(format: L("mediainfo.unit.khz"), "44\(sep)1"))
        XCTAssertEqual(MediaInfoText.sampleRate(22_050), String(format: L("mediainfo.unit.khz"), "22\(sep)05"))
    }

    func test_каналы() {
        XCTAssertEqual(MediaInfoText.channels(1), "1 (\(L("mediainfo.channels.mono")))")
        XCTAssertEqual(MediaInfoText.channels(2), "2 (\(L("mediainfo.channels.stereo")))")
        XCTAssertEqual(MediaInfoText.channels(6), "6 (5.1)")
        XCTAssertEqual(MediaInfoText.channels(8), "8 (7.1)")
        XCTAssertEqual(MediaInfoText.channels(4), "4")
    }

    func test_разрешениеСНазваниемРазмера() {
        XCTAssertEqual(MediaInfoText.resolution(width: 3840, height: 2160), "3840 × 2160 (4K UHD)")
        XCTAssertEqual(MediaInfoText.resolution(width: 1920, height: 800), "1920 × 800 (Full HD)")
        XCTAssertEqual(MediaInfoText.resolution(width: 4096, height: 2160), "4096 × 2160 (DCI 4K)")
        XCTAssertEqual(MediaInfoText.resolution(width: 1080, height: 1920),
                       "1080 × 1920 (Full HD, \(L("mediainfo.vertical")))")
        XCTAssertEqual(MediaInfoText.resolution(width: 160, height: 120), "160 × 120")
    }

    func test_соотношениеСторон() {
        XCTAssertEqual(MediaInfoText.aspectRatio(width: 1920, height: 1080), "16:9")
        XCTAssertEqual(MediaInfoText.aspectRatio(width: 640, height: 480), "4:3")
        XCTAssertEqual(MediaInfoText.aspectRatio(width: 1920, height: 803), "2.39:1")
        XCTAssertEqual(MediaInfoText.aspectRatio(width: 1080, height: 1920), "9:16")
        XCTAssertEqual(MediaInfoText.aspectRatio(width: 1000, height: 700), "1\(sep)43:1")
    }

    func test_частотаКадров() {
        XCTAssertEqual(MediaInfoText.frameRate(1e9 / 41_708_333),
                       String(format: L("mediainfo.unit.fps"), "23\(sep)976"))
        XCTAssertEqual(MediaInfoText.frameRate(29.97003), String(format: L("mediainfo.unit.fps"), "29\(sep)97"))
        XCTAssertEqual(MediaInfoText.frameRate(25), String(format: L("mediainfo.unit.fps"), "25"))
    }

    func test_языкПоКоду() {
        XCTAssertNotNil(MediaInfoText.language("rus"))
        XCTAssertEqual(MediaInfoText.language("rus"), MediaInfoText.language("ru"))
        XCTAssertNil(MediaInfoText.language("und"))
        XCTAssertNil(MediaInfoText.language(""))
        let name = MediaInfoText.language("eng") ?? ""
        XCTAssertEqual(String(name.prefix(1)), name.prefix(1).uppercased(), "название языка с большой буквы")
    }

    // MARK: - Записи настройки кодеков

    func test_профильH264ИзЗаписиAvcC() {
        // Начало и хвост записи из clip.mp4: High, уровень 1.0, 4:2:0, 8 бит.
        let avcC = Data([0x01, 0x64, 0x00, 0x0a, 0xff, 0xe1, 0x00, 0x02, 0x67, 0x64,
                         0x01, 0x00, 0x02, 0x68, 0xeb, 0xfd, 0xf8, 0xf8, 0x00])
        let d = MediaInfoText.avcDetails(avcC)
        XCTAssertEqual(d?.profile, "High@L1")
        XCTAssertEqual(d?.chroma, "4:2:0")
        XCTAssertEqual(d?.bitDepth, 8)
        XCTAssertEqual(MediaInfoText.avcDetails(Data([0x01, 0x4d, 0x40, 0x29]))?.profile, "Main@L4.1")
        XCTAssertEqual(MediaInfoText.avcDetails(Data([0x01, 0x42, 0xc0, 0x1e]))?.profile,
                       "Constrained Baseline@L3")
    }

    func test_профильHEVCИзЗаписиHvcC() {
        var hvcC = [UInt8](repeating: 0, count: 23)
        hvcC[0] = 1
        hvcC[1] = 0x02          // Main tier, Main 10
        hvcC[12] = 153          // уровень 5.1
        hvcC[16] = 0xfd         // 4:2:0
        hvcC[17] = 0xfa         // 10 бит
        let d = MediaInfoText.hevcDetails(Data(hvcC))
        XCTAssertEqual(d?.profile, "Main 10@L5.1@Main")
        XCTAssertEqual(d?.bitDepth, 10)
        XCTAssertEqual(d?.chroma, "4:2:0")
        hvcC[1] = 0x21          // High tier, Main
        hvcC[12] = 120
        XCTAssertEqual(MediaInfoText.hevcDetails(Data(hvcC))?.profile, "Main@L4@High")
    }

    func test_профильAV1ИзЗаписиAv1C() {
        // Main, seq_level_idx 13 (уровень 5.1), 10 бит, 4:2:0.
        let d = MediaInfoText.av1Details(Data([0x81, 0x0d, 0x4c, 0x00]))
        XCTAssertEqual(d?.profile, "Main@L5.1")
        XCTAssertEqual(d?.bitDepth, 10)
        XCTAssertEqual(d?.chroma, "4:2:0")
    }

    func test_DolbyVisionИзЗаписиDvcC() {
        // Профиль 8, уровень 6, совместимость 4 (HLG) — так снимает iPhone.
        let dvcC = Data([0x01, 0x00, 0x10, 0x35, 0x40, 0, 0, 0])
        let dv = MediaInfoText.dolbyVision(dvcC)
        XCTAssertEqual(dv?.profile, "8.4")
        XCTAssertEqual(dv?.level, 6)
        XCTAssertEqual(dv?.compatibility, 4)
    }

    func test_HDRПоПередаточнойФункции() {
        XCTAssertEqual(MediaInfoText.hdr(transfer: .pq, dolbyVision: nil), "HDR10")
        XCTAssertEqual(MediaInfoText.hdr(transfer: .hlg, dolbyVision: nil), "HLG")
        XCTAssertNil(MediaInfoText.hdr(transfer: .other, dolbyVision: nil))
        let dv = MediaInfoText.DolbyVision(profile: "8.4", level: 6, compatibility: 4)
        XCTAssertTrue(MediaInfoText.hdr(transfer: .hlg, dolbyVision: dv)?.hasPrefix("Dolby Vision 8.4") == true)
    }

    func test_именаЦветаCICPИCoreMedia() {
        XCTAssertEqual(MediaInfoText.primaries(cicp: 9), "BT.2020")
        XCTAssertEqual(MediaInfoText.transfer(cicp: 16)?.kind, .pq)
        XCTAssertEqual(MediaInfoText.transfer(cicp: 18)?.kind, .hlg)
        XCTAssertEqual(MediaInfoText.matrix(cicp: 1), "BT.709")
        XCTAssertEqual(MediaInfoText.primaries(coreMedia: "ITU_R_2020"), "BT.2020")
        XCTAssertEqual(MediaInfoText.transfer(coreMedia: "ITU_R_2100_HLG")?.kind, .hlg)
        XCTAssertEqual(MediaInfoText.transfer(coreMedia: "SMPTE_ST_2084_PQ")?.kind, .pq)
    }

    func test_именаКодеков() {
        XCTAssertEqual(MediaInfoText.videoCodec(fourCC: "avc1"), "AVC (H.264)")
        XCTAssertEqual(MediaInfoText.videoCodec(fourCC: "hvc1"), "HEVC (H.265)")
        XCTAssertEqual(MediaInfoText.videoCodec(fourCC: "apch"), "Apple ProRes 422 HQ")
        XCTAssertEqual(MediaInfoText.videoCodec(fourCC: "zzzz"), "zzzz")
        XCTAssertEqual(MediaInfoText.audioCodec(formatID: "ec-3"), "E-AC-3 (Dolby Digital Plus)")
        XCTAssertEqual(MediaInfoText.audioCodec(formatID: "aac "), "AAC LC")
        XCTAssertEqual(MediaInfoText.matroskaCodec("V_MPEGH/ISO/HEVC"), "HEVC (H.265)")
        XCTAssertEqual(MediaInfoText.matroskaCodec("A_DTS/LOSSLESS"), "DTS-HD Master Audio")
        XCTAssertEqual(MediaInfoText.matroskaCodec("S_TEXT/UTF8"), "SubRip (SRT)")
        XCTAssertEqual(MediaInfoText.aacObjectType(Data([0x2b, 0x92])), "HE-AAC")
        XCTAssertEqual(MediaInfoText.aacObjectType(Data([0x12, 0x10])), "AAC LC")
    }

    func test_местоИзЗаписиISO6709() {
        let c = MediaInfoText.coordinate(iso6709: "+55.7558+037.6173+150.000/")
        XCTAssertEqual(c?.latitude ?? 0, 55.7558, accuracy: 0.0001)
        XCTAssertEqual(c?.longitude ?? 0, 37.6173, accuracy: 0.0001)
        XCTAssertEqual(MediaInfoText.coordinate(iso6709: "-33.8688+151.2093/")?.latitude ?? 0, -33.8688,
                       accuracy: 0.0001)
        XCTAssertNil(MediaInfoText.coordinate(iso6709: "нет места"))
    }

    // MARK: - Файлы, которые читает macOS

    func test_видеоMP4() async throws {
        let report = await MediaInfo.read(path: clipPath)
        XCTAssertNil(report.note)
        XCTAssertEqual(report.value("mediainfo.duration", in: .general), "0:03")
        XCTAssertEqual(report.value("mediainfo.format", in: .general), "MPEG-4")
        XCTAssertEqual(report.value("mediainfo.codec", in: .video), "AVC (H.264)")
        XCTAssertEqual(report.value("mediainfo.codecID", in: .video), "avc1")
        XCTAssertEqual(report.value("mediainfo.profile", in: .video), "High@L1")
        XCTAssertEqual(report.value("mediainfo.resolution", in: .video), "160 × 120")
        XCTAssertEqual(report.value("mediainfo.aspect", in: .video), "4:3")
        XCTAssertEqual(report.value("mediainfo.frameRate", in: .video),
                       String(format: L("mediainfo.unit.fps"), "10"))
        XCTAssertEqual(report.value("mediainfo.bitDepth", in: .video), String(format: L("mediainfo.bits"), 8))
        XCTAssertEqual(report.value("mediainfo.chroma", in: .video), "4:2:0")
        XCTAssertNil(report.section(.audio), "в ролике нет звука")
        XCTAssertEqual(report.section(.video)?.title, L("mediainfo.section.video"),
                       "одна дорожка — без номера")
    }

    func test_звукWAV() async throws {
        let url = dir.appendingPathComponent("тон.wav")
        try makeWAV(at: url, sampleRate: 44_100, channels: 2, seconds: 1)
        let report = await MediaInfo.read(path: url.path)
        XCTAssertNil(report.section(.video))
        XCTAssertEqual(report.value("mediainfo.codec", in: .audio), "PCM")
        XCTAssertEqual(report.value("mediainfo.channels", in: .audio), MediaInfoText.channels(2))
        XCTAssertEqual(report.value("mediainfo.sampleRate", in: .audio), MediaInfoText.sampleRate(44_100))
        XCTAssertEqual(report.value("mediainfo.bitDepth", in: .audio), String(format: L("mediainfo.bits"), 16))
        XCTAssertEqual(report.value("mediainfo.duration", in: .general), "0:01")
    }

    func test_видеоСМеткамиКамерыИМеста() async throws {
        let url = dir.appendingPathComponent("прогулка.mov")
        try await makeMovie(at: url, metadata: [
            item(.commonIdentifierTitle, "Прогулка"),
            item(.quickTimeMetadataMake, "Apple"),
            item(.quickTimeMetadataModel, "iPhone 15 Pro"),
            item(.quickTimeMetadataLocationISO6709, "+55.7558+037.6173+150.000/"),
            item(.quickTimeMetadataKeywords, "парк"),
        ])
        let report = await MediaInfo.read(path: url.path)
        XCTAssertEqual(report.value("mediainfo.format", in: .general), "QuickTime")
        XCTAssertEqual(report.value("mediainfo.title", in: .general), "Прогулка")
        XCTAssertEqual(report.value("mediainfo.camera", in: .general), "Apple iPhone 15 Pro")
        XCTAssertNotNil(report.value("mediainfo.place", in: .general))
        XCTAssertEqual(report.latitude ?? 0, 55.7558, accuracy: 0.0001)
        XCTAssertEqual(report.longitude ?? 0, 37.6173, accuracy: 0.0001)
        let other = report.section(.tags)?.rows.map(\.value) ?? []
        XCTAssertTrue(other.contains("парк"), "незнакомая метка попадает в «Прочие метки»: \(other)")
    }

    func test_неЧитаемыйФорматГоворитОбЭтом() async throws {
        let url = dir.appendingPathComponent("старое.avi")
        try Data(repeating: 0x41, count: 4096).write(to: url)
        let report = await MediaInfo.read(path: url.path)
        XCTAssertNotNil(report.note)
        XCTAssertEqual(report.value("mediainfo.fileSize", in: .general), ByteText.file(4096))
        XCTAssertNil(report.section(.video))
    }

    func test_текстОтчётаДляКопирования() async throws {
        let report = await MediaInfo.read(path: clipPath)
        let text = report.plainText
        XCTAssertTrue(text.contains(L("mediainfo.section.general")))
        XCTAssertTrue(text.contains(L("mediainfo.section.video")))
        XCTAssertTrue(text.contains("AVC (H.264)"))
    }

    func test_кнопкаСведенийТолькоУВидеоИЗвука() {
        XCTAssertTrue(MediaInfo.isMediaFile(name: "фильм.MKV"))
        XCTAssertTrue(MediaInfo.isMediaFile(name: "песня.flac"))
        XCTAssertTrue(MediaInfo.isMediaFile(name: "clip.mp4"))
        XCTAssertFalse(MediaInfo.isMediaFile(name: "photo.jpg"))
        XCTAssertFalse(MediaInfo.isMediaFile(name: "заметки.txt"))
    }

    // MARK: - Matroska

    func test_matroskaДорожкиМеткиИГлавы() async throws {
        let url = dir.appendingPathComponent("фильм.mkv")
        try Data(MKV.file(clusterUnknownSize: false)).write(to: url)
        let report = await MediaInfo.read(path: url.path)
        try checkMKV(report)
    }

    /// Кластер неизвестной длины (запись с камеры, поток): дальше по порядку не пройти —
    /// метки и главы находятся по оглавлению в начале файла.
    func test_matroskaМеткиПоОглавлениюЗаПотоком() async throws {
        let url = dir.appendingPathComponent("поток.mkv")
        try Data(MKV.file(clusterUnknownSize: true)).write(to: url)
        let report = await MediaInfo.read(path: url.path)
        try checkMKV(report)
    }

    private func checkMKV(_ report: MediaInfoReport, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNil(report.note, file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.format", in: .general), "Matroska", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.duration", in: .general), "0:10", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.title", in: .general), "Пример", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.writingApp", in: .general), "mkvmerge v80", file: file, line: line)

        XCTAssertEqual(report.value("mediainfo.codec", in: .video), "AVC (H.264)", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.codecID", in: .video), "V_MPEG4/ISO/AVC", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.profile", in: .video), "High@L4", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.resolution", in: .video), "1920 × 1080 (Full HD)",
                       file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.frameRate", in: .video),
                       String(format: L("mediainfo.unit.fps"), "23\(sep)976"), file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.bitDepth", in: .video),
                       String(format: L("mediainfo.bits"), 10), file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.primaries", in: .video), "BT.2020", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.hdr", in: .video), "HDR10", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.bitrate", in: .video), MediaInfoText.bitrate(8_000_000),
                       file: file, line: line)

        XCTAssertEqual(report.section(.audio, 0)?.title, String(format: L("mediainfo.section.audioN"), 1),
                       "две звуковые дорожки — с номерами", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.codec", in: .audio, 0), "E-AC-3 (Dolby Digital Plus)",
                       file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.channels", in: .audio, 0), "6 (5.1)", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.language", in: .audio, 0), MediaInfoText.language("rus"),
                       file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.trackName", in: .audio, 0), "Дубляж", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.flags", in: .audio, 0), L("mediainfo.flag.default"),
                       file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.codec", in: .audio, 1), "HE-AAC", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.sampleRate", in: .audio, 1), MediaInfoText.sampleRate(44_100),
                       file: file, line: line)

        XCTAssertEqual(report.value("mediainfo.codec", in: .text), "SubRip (SRT)", file: file, line: line)
        XCTAssertEqual(report.value("mediainfo.flags", in: .text), L("mediainfo.flag.forced"),
                       file: file, line: line)

        let chapters = report.section(.chapters)?.rows ?? []
        XCTAssertEqual(chapters.map(\.label), ["0:00", "1:00", "2:30"], file: file, line: line)
        XCTAssertEqual(chapters.map(\.value), ["Начало", "Середина", "Финал"], file: file, line: line)

        XCTAssertEqual(report.value("mediainfo.comment", in: .general), "проверка", file: file, line: line)
        let other = report.section(.tags)?.rows ?? []
        XCTAssertTrue(other.contains { $0.label == "LOCATION_NOTE" && $0.value == "дача" },
                      "незнакомая метка — своим именем: \(other)", file: file, line: line)
    }

    // MARK: - Заготовки файлов

    private func makeWAV(at url: URL, sampleRate: Int, channels: Int, seconds: Int) throws {
        let frames = sampleRate * seconds
        let dataBytes = frames * channels * 2
        var d = Data()
        func u32(_ v: Int) { var x = UInt32(v).littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: Int) { var x = UInt16(v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(channels); u32(sampleRate)
        u32(sampleRate * channels * 2); u16(channels * 2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        d.append(Data(count: dataBytes))
        try d.write(to: url)
    }

    private func item(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = id
        item.value = value as NSString
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        return item
    }

    /// Пять кадров H.264 64×48 с метками — как короткое видео с телефона.
    private func makeMovie(at url: URL, metadata: [AVMetadataItem]) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.metadata = metadata
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 48,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64,
            kCVPixelBufferHeightKey as String: 48,
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<5 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { return XCTFail("нет кадра") }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, writer.error.map { "\($0)" } ?? "")
    }
}

/// Маленький файл Matroska, собранный по байтам: две звуковые дорожки, субтитры, HDR,
/// главы и метки — всё, что встречается в фильмах.
private enum MKV {
    static func id(_ v: UInt32) -> [UInt8] {
        var bytes: [UInt8] = []
        var started = false
        for shift in stride(from: 24, through: 0, by: -8) {
            let b = UInt8((v >> UInt32(shift)) & 0xff)
            if b != 0 || started { bytes.append(b); started = true }
        }
        return bytes
    }

    static func size(_ n: Int) -> [UInt8] {
        [0x01] + (0..<7).reversed().map { UInt8((UInt64(n) >> UInt64($0 * 8)) & 0xff) }
    }

    static let unknownSize: [UInt8] = [0x01, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]

    static func el(_ i: UInt32, _ payload: [UInt8]) -> [UInt8] { id(i) + size(payload.count) + payload }
    static func el(_ i: UInt32, _ parts: [[UInt8]]) -> [UInt8] { el(i, parts.flatMap { $0 }) }

    static func uint(_ i: UInt32, _ v: UInt64) -> [UInt8] {
        var bytes = (0..<8).reversed().map { UInt8((v >> UInt64($0 * 8)) & 0xff) }
        while bytes.count > 1, bytes.first == 0 { bytes.removeFirst() }
        return el(i, bytes)
    }

    static func str(_ i: UInt32, _ s: String) -> [UInt8] { el(i, Array(s.utf8)) }

    static func float(_ i: UInt32, _ d: Double) -> [UInt8] {
        let bits = d.bitPattern
        return el(i, (0..<8).reversed().map { UInt8((bits >> UInt64($0 * 8)) & 0xff) })
    }

    static func file(clusterUnknownSize: Bool) -> [UInt8] {
        let header = el(0x1A45DFA3, [uint(0x4286, 1), str(0x4282, "matroska"), uint(0x4287, 4)])

        let info = el(0x1549A966, [
            uint(0x2AD7B1, 1_000_000), float(0x4489, 10_000), str(0x7BA9, "Пример"),
            str(0x4D80, "libebml v1.4.4 + libmatroska v1.7.1"), str(0x5741, "mkvmerge v80"),
        ])
        let avcC: [UInt8] = [0x01, 0x64, 0x00, 0x28, 0xff, 0xe1, 0x00, 0x02, 0x67, 0x64, 0x01, 0x00, 0x02, 0x68, 0xeb]
        let video = el(0xAE, [
            uint(0xD7, 1), uint(0x73C5, 101), uint(0x83, 1), str(0x86, "V_MPEG4/ISO/AVC"),
            el(0x63A2, avcC), uint(0x23E383, 41_708_333),
            el(0xE0, [uint(0xB0, 1920), uint(0xBA, 1080),
                      el(0x55B0, [uint(0x55B1, 9), uint(0x55B2, 10), uint(0x55B9, 1),
                                  uint(0x55BA, 16), uint(0x55BB, 9)])]),
        ])
        let dub = el(0xAE, [
            uint(0xD7, 2), uint(0x73C5, 102), uint(0x83, 2), str(0x86, "A_EAC3"),
            str(0x22B59C, "rus"), str(0x536E, "Дубляж"), uint(0x88, 1),
            el(0xE1, [float(0xB5, 48_000), uint(0x9F, 6)]),
        ])
        let original = el(0xAE, [
            uint(0xD7, 3), uint(0x73C5, 103), uint(0x83, 2), str(0x86, "A_AAC"),
            el(0x63A2, [0x2b, 0x92, 0x08, 0x00]), uint(0x88, 0),
            el(0xE1, [float(0xB5, 22_050), float(0x78B5, 44_100), uint(0x9F, 2)]),
        ])
        let subs = el(0xAE, [
            uint(0xD7, 4), uint(0x73C5, 104), uint(0x83, 17), str(0x86, "S_TEXT/UTF8"),
            str(0x22B59C, "rus"), uint(0x88, 0), uint(0x55AA, 1),
        ])
        let tracks = el(0x1654AE6B, [video, dub, original, subs])

        func atom(_ ns: UInt64, _ title: String) -> [UInt8] {
            el(0xB6, [uint(0x73C4, ns + 1), uint(0x91, ns), el(0x80, [str(0x85, title), str(0x437C, "rus")])])
        }
        let chapters = el(0x1043A770, [el(0x45B9, [
            atom(0, "Начало"), atom(60_000_000_000, "Середина"), atom(150_000_000_000, "Финал"),
        ])])
        let tags = el(0x1254C367, [
            el(0x7373, [el(0x63C0, [uint(0x63C5, 101)]),
                        el(0x67C8, [str(0x45A3, "BPS"), str(0x4487, "8000000")])]),
            el(0x7373, [el(0x63C0, [uint(0x68CA, 50)]),
                        el(0x67C8, [str(0x45A3, "COMMENT"), str(0x4487, "проверка")]),
                        el(0x67C8, [str(0x45A3, "LOCATION_NOTE"), str(0x4487, "дача")])]),
        ])

        // Кластер: пара мегабайт нулей, чтобы пройти мимо него было заметно.
        let clusterPayload = [UInt8](repeating: 0, count: 2_000_000)
        let cluster = clusterUnknownSize
            ? id(0x1F43B675) + unknownSize + clusterPayload
            : el(0x1F43B675, clusterPayload)

        // Оглавление в начале: места Info, Tracks, Chapters, Tags от начала данных Segment.
        // Длина оглавления постоянная (числа по 8 байт), поэтому места считаются заранее.
        func seek(_ target: UInt32, _ pos: UInt64) -> [UInt8] {
            el(0x4DBB, [el(0x53AB, id(target)), el(0x53AC, (0..<8).reversed().map { UInt8((pos >> UInt64($0 * 8)) & 0xff) })])
        }
        func seekHead(_ positions: [UInt64]) -> [UInt8] {
            el(0x114D9B74, [seek(0x1549A966, positions[0]), seek(0x1654AE6B, positions[1]),
                            seek(0x1043A770, positions[2]), seek(0x1254C367, positions[3])])
        }
        let headLength = UInt64(seekHead([0, 0, 0, 0]).count)
        let infoPos = headLength
        let tracksPos = infoPos + UInt64(info.count)
        let clusterPos = tracksPos + UInt64(tracks.count)
        let chaptersPos = clusterPos + UInt64(cluster.count)
        let tagsPos = chaptersPos + UInt64(chapters.count)
        let body = seekHead([infoPos, tracksPos, chaptersPos, tagsPos]) + info + tracks + cluster + chapters + tags
        let segment = id(0x18538067) + (clusterUnknownSize ? unknownSize : size(body.count)) + body
        return header + segment
    }
}
