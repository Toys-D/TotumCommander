import Foundation

/// Сведения о файлах Matroska и WebM своим разбором: macOS эти форматы не открывает, а фильмы
/// в MKV — самое частое, о чём спрашивают «что там за звук и субтитры».
///
/// Читаются только заголовки: Info, Tracks, Chapters, Tags, Attachments. Мимо кадров (Cluster)
/// проходим по их длине, а если длина неизвестна (запись с камеры, поток) — прыгаем к нужному
/// по оглавлению SeekHead в начале файла. Весь фильм в память не попадает никогда.
enum MatroskaInfo {
    // Номера элементов EBML (matroska.org/technical/elements).
    private enum ID {
        static let ebml: UInt32 = 0x1A45DFA3, docType: UInt32 = 0x4282, docTypeVersion: UInt32 = 0x4287
        static let segment: UInt32 = 0x18538067, seekHead: UInt32 = 0x114D9B74, seek: UInt32 = 0x4DBB
        static let seekID: UInt32 = 0x53AB, seekPosition: UInt32 = 0x53AC
        static let info: UInt32 = 0x1549A966, timecodeScale: UInt32 = 0x2AD7B1, duration: UInt32 = 0x4489
        static let dateUTC: UInt32 = 0x4461, title: UInt32 = 0x7BA9, muxingApp: UInt32 = 0x4D80
        static let writingApp: UInt32 = 0x5741
        static let tracks: UInt32 = 0x1654AE6B, trackEntry: UInt32 = 0xAE, trackNumber: UInt32 = 0xD7
        static let trackUID: UInt32 = 0x73C5, trackType: UInt32 = 0x83, flagEnabled: UInt32 = 0xB9
        static let flagDefault: UInt32 = 0x88, flagForced: UInt32 = 0x55AA, defaultDuration: UInt32 = 0x23E383
        static let name: UInt32 = 0x536E, language: UInt32 = 0x22B59C, languageIETF: UInt32 = 0x22B59D
        static let codecID: UInt32 = 0x86, codecPrivate: UInt32 = 0x63A2, codecName: UInt32 = 0x258688
        static let blockAdditionMapping: UInt32 = 0x41E4, blockAddIDType: UInt32 = 0x41E7
        static let blockAddIDExtraData: UInt32 = 0x41ED
        static let video: UInt32 = 0xE0, pixelWidth: UInt32 = 0xB0, pixelHeight: UInt32 = 0xBA
        static let displayWidth: UInt32 = 0x54B0, displayHeight: UInt32 = 0x54BA, displayUnit: UInt32 = 0x54B2
        static let flagInterlaced: UInt32 = 0x9A, colour: UInt32 = 0x55B0, matrix: UInt32 = 0x55B1
        static let bitsPerChannel: UInt32 = 0x55B2, range: UInt32 = 0x55B9, transfer: UInt32 = 0x55BA
        static let primaries: UInt32 = 0x55BB, maxCLL: UInt32 = 0x55BC, maxFALL: UInt32 = 0x55BD
        static let audio: UInt32 = 0xE1, samplingFrequency: UInt32 = 0xB5, outputSamplingFrequency: UInt32 = 0x78B5
        static let channels: UInt32 = 0x9F, bitDepth: UInt32 = 0x6264
        static let cluster: UInt32 = 0x1F43B675, chapters: UInt32 = 0x1043A770, editionEntry: UInt32 = 0x45B9
        static let chapterAtom: UInt32 = 0xB6, chapterTimeStart: UInt32 = 0x91, chapterDisplay: UInt32 = 0x80
        static let chapString: UInt32 = 0x85, chapterFlagHidden: UInt32 = 0x98
        static let tags: UInt32 = 0x1254C367, tag: UInt32 = 0x7373, targets: UInt32 = 0x63C0
        static let tagTrackUID: UInt32 = 0x63C5, simpleTag: UInt32 = 0x67C8, tagName: UInt32 = 0x45A3
        static let tagString: UInt32 = 0x4487
        static let attachments: UInt32 = 0x1941A469, attachedFile: UInt32 = 0x61A7
    }

    static func isMatroska(path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)).map { [UInt8]($0) } == [0x1A, 0x45, 0xDF, 0xA3]
    }

    // MARK: - Что вычитано

    struct Track {
        var number = 0, uid: UInt64 = 0, type = 0
        var enabled = true, isDefault = true, forced = false
        var defaultDuration: UInt64?
        var name: String?, language = "eng", languageIETF: String?
        var codecID = "", codecPrivate: Data?, codecName: String?
        var dolbyVision: Data?
        var pixelWidth = 0, pixelHeight = 0, displayWidth: Int?, displayHeight: Int?, displayUnit = 0
        var interlaced = 0
        var matrix: Int?, bitsPerChannel: Int?, range: Int?, transfer: Int?, primaries: Int?
        var maxCLL: Int?, maxFALL: Int?
        var samplingFrequency: Double?, outputSamplingFrequency: Double?, channels = 1, bitDepth: Int?
        var tags: [(String, String)] = []
    }

    struct Parsed {
        var docType = "matroska", docTypeVersion: Int?
        var timecodeScale: UInt64 = 1_000_000, duration: Double?, date: Date?
        var title: String?, muxingApp: String?, writingApp: String?
        var tracks: [Track] = []
        var chapters: [(seconds: Double, title: String)] = []
        var globalTags: [(String, String)] = []
        var attachments = 0
        var sawInfo = false, sawTracks = false, sawChapters = false, sawTags = false, sawAttachments = false
    }

    // MARK: - Чтение

    static func read(path: String, fileSize: Int64) -> MediaInfoReport? {
        guard let file = EBMLFile(path: path) else { return nil }
        guard let parsed = parse(file) else { return nil }
        return report(parsed, fileSize: fileSize)
    }

    private static func parse(_ file: EBMLFile) -> Parsed? {
        var p = Parsed()
        guard let ebml = file.header(at: 0), ebml.id == ID.ebml, let size = ebml.size,
              let head = file.bytes(at: ebml.dataStart, count: size) else { return nil }
        for child in EBMLBuffer(head).children() {
            if child.id == ID.docType { p.docType = child.string }
            if child.id == ID.docTypeVersion { p.docTypeVersion = Int(child.uint) }
        }
        guard let segment = file.header(at: ebml.dataStart + size), segment.id == ID.segment else { return nil }
        let segmentStart = segment.dataStart
        let segmentEnd = segment.size.map { segmentStart + $0 } ?? file.length

        var seekPositions: [UInt32: [UInt64]] = [:]
        var parsedSeekHeads = Set<UInt64>()
        var offset = segmentStart
        var steps = 0

        func handle(_ element: EBMLFile.Header, at position: UInt64) {
            guard let size = element.size else { return }
            switch element.id {
            case ID.seekHead:
                guard parsedSeekHeads.insert(position).inserted, size < 1 << 20,
                      let data = file.bytes(at: element.dataStart, count: size) else { return }
                for seek in EBMLBuffer(data).children() where seek.id == ID.seek {
                    var target: UInt32?, pos: UInt64?
                    for field in seek.children() {
                        if field.id == ID.seekID { target = UInt32(truncatingIfNeeded: field.uint) }
                        if field.id == ID.seekPosition { pos = field.uint }
                    }
                    if let target, let pos { seekPositions[target, default: []].append(segmentStart + pos) }
                }
            case ID.info where !p.sawInfo:
                guard size < 1 << 20, let data = file.bytes(at: element.dataStart, count: size) else { return }
                p.sawInfo = true
                parseInfo(EBMLBuffer(data), into: &p)
            case ID.tracks where !p.sawTracks:
                guard size < 16 << 20, let data = file.bytes(at: element.dataStart, count: size) else { return }
                p.sawTracks = true
                p.tracks = EBMLBuffer(data).children().filter { $0.id == ID.trackEntry }.map(parseTrack)
            case ID.chapters where !p.sawChapters:
                guard size < 16 << 20, let data = file.bytes(at: element.dataStart, count: size) else { return }
                p.sawChapters = true
                parseChapters(EBMLBuffer(data), into: &p)
            case ID.tags:
                guard size < 16 << 20, let data = file.bytes(at: element.dataStart, count: size) else { return }
                p.sawTags = true
                parseTags(EBMLBuffer(data), into: &p)
            case ID.attachments where !p.sawAttachments:
                // Вложения (шрифты для субтитров) бывают по десятку мегабайт: считаем по заголовкам.
                p.sawAttachments = true
                var inner = element.dataStart
                while inner < element.dataStart + size, let h = file.header(at: inner), let hs = h.size {
                    if h.id == ID.attachedFile { p.attachments += 1 }
                    inner = h.dataStart + hs
                }
            default:
                break
            }
        }

        while offset < segmentEnd, steps < 200_000, let element = file.header(at: offset) {
            steps += 1
            if element.id == ID.cluster {
                // До кадров всё нужное обычно уже прочитано; остальное — по оглавлению, а не
                // проходом по тысячам кластеров (на сетевом диске это минуты).
                let wanted: [UInt32] = [ID.chapters, ID.tags, ID.attachments, ID.seekHead]
                let jumps = wanted.flatMap { seekPositions[$0] ?? [] }.filter { $0 > offset }
                if !jumps.isEmpty || element.size == nil {
                    // Оглавление на конце файла может назвать ещё одно оглавление — читаем и его.
                    var queue = jumps.sorted()
                    var done = Set<UInt64>()
                    while let position = queue.first {
                        queue.removeFirst()
                        guard done.insert(position).inserted, let h = file.header(at: position) else { continue }
                        handle(h, at: position)
                        let more = wanted.flatMap { seekPositions[$0] ?? [] }.filter { $0 > offset && !done.contains($0) }
                        queue = Array(Set(queue + more)).sorted()
                    }
                    break
                }
            }
            handle(element, at: offset)
            guard let size = element.size else { break }
            offset = element.dataStart + size
        }
        // Без дорожек это не тот файл, о котором есть что сказать.
        return p.sawTracks ? p : nil
    }

    private static func parseInfo(_ buffer: EBMLBuffer, into p: inout Parsed) {
        for e in buffer.children() {
            switch e.id {
            case ID.timecodeScale: p.timecodeScale = max(1, e.uint)
            case ID.duration: p.duration = e.float
            case ID.dateUTC:
                // Наносекунды от 2001-01-01 — та же точка отсчёта, что у Date.
                p.date = Date(timeIntervalSinceReferenceDate: Double(e.int) / 1e9)
            case ID.title: p.title = e.string
            case ID.muxingApp: p.muxingApp = e.string
            case ID.writingApp: p.writingApp = e.string
            default: break
            }
        }
    }

    private static func parseTrack(_ entry: EBMLBuffer.Element) -> Track {
        var t = Track()
        for e in entry.children() {
            switch e.id {
            case ID.trackNumber: t.number = Int(e.uint)
            case ID.trackUID: t.uid = e.uint
            case ID.trackType: t.type = Int(e.uint)
            case ID.flagEnabled: t.enabled = e.uint != 0
            case ID.flagDefault: t.isDefault = e.uint != 0
            case ID.flagForced: t.forced = e.uint != 0
            case ID.defaultDuration: t.defaultDuration = e.uint
            case ID.name: t.name = e.string
            case ID.language: t.language = e.string
            case ID.languageIETF: t.languageIETF = e.string
            case ID.codecID: t.codecID = e.string
            case ID.codecPrivate: t.codecPrivate = e.data
            case ID.codecName: t.codecName = e.string
            case ID.blockAdditionMapping:
                var type: UInt64?, extra: Data?
                for f in e.children() {
                    if f.id == ID.blockAddIDType { type = f.uint }
                    if f.id == ID.blockAddIDExtraData { extra = f.data }
                }
                // 'dvcC' / 'dvvC' — запись Dolby Vision.
                if let type, [0x6476_6343, 0x6476_7643].contains(type), let extra { t.dolbyVision = extra }
            case ID.video:
                for v in e.children() {
                    switch v.id {
                    case ID.pixelWidth: t.pixelWidth = Int(v.uint)
                    case ID.pixelHeight: t.pixelHeight = Int(v.uint)
                    case ID.displayWidth: t.displayWidth = Int(v.uint)
                    case ID.displayHeight: t.displayHeight = Int(v.uint)
                    case ID.displayUnit: t.displayUnit = Int(v.uint)
                    case ID.flagInterlaced: t.interlaced = Int(v.uint)
                    case ID.colour:
                        for c in v.children() {
                            switch c.id {
                            case ID.matrix: t.matrix = Int(c.uint)
                            case ID.bitsPerChannel: t.bitsPerChannel = Int(c.uint)
                            case ID.range: t.range = Int(c.uint)
                            case ID.transfer: t.transfer = Int(c.uint)
                            case ID.primaries: t.primaries = Int(c.uint)
                            case ID.maxCLL: t.maxCLL = Int(c.uint)
                            case ID.maxFALL: t.maxFALL = Int(c.uint)
                            default: break
                            }
                        }
                    default: break
                    }
                }
            case ID.audio:
                for a in e.children() {
                    switch a.id {
                    case ID.samplingFrequency: t.samplingFrequency = a.float
                    case ID.outputSamplingFrequency: t.outputSamplingFrequency = a.float
                    case ID.channels: t.channels = Int(a.uint)
                    case ID.bitDepth: t.bitDepth = Int(a.uint)
                    default: break
                    }
                }
            default: break
            }
        }
        return t
    }

    private static func parseChapters(_ buffer: EBMLBuffer, into p: inout Parsed) {
        // Первое издание — главное; у остальных обычно те же главы другим порядком.
        guard let edition = buffer.children().first(where: { $0.id == ID.editionEntry }) else { return }
        for atom in edition.children() where atom.id == ID.chapterAtom {
            var start: UInt64 = 0, title: String?, hidden = false
            for e in atom.children() {
                if e.id == ID.chapterTimeStart { start = e.uint }
                if e.id == ID.chapterFlagHidden { hidden = e.uint != 0 }
                if e.id == ID.chapterDisplay, title == nil {
                    title = e.children().first { $0.id == ID.chapString }?.string
                }
            }
            if !hidden { p.chapters.append((Double(start) / 1e9, title ?? "—")) }
            if p.chapters.count >= 500 { break }
        }
    }

    private static func parseTags(_ buffer: EBMLBuffer, into p: inout Parsed) {
        for tag in buffer.children() where tag.id == ID.tag {
            var trackUIDs: [UInt64] = []
            var simple: [(String, String)] = []
            for e in tag.children() {
                if e.id == ID.targets {
                    trackUIDs += e.children().filter { $0.id == ID.tagTrackUID }.map(\.uint).filter { $0 != 0 }
                }
                if e.id == ID.simpleTag {
                    var name: String?, value: String?
                    for f in e.children() {
                        if f.id == ID.tagName { name = f.string }
                        if f.id == ID.tagString { value = f.string }
                    }
                    if let name, let value, !value.isEmpty { simple.append((name, value)) }
                }
            }
            if trackUIDs.isEmpty {
                p.globalTags += simple
            } else {
                for i in p.tracks.indices where trackUIDs.contains(p.tracks[i].uid) { p.tracks[i].tags += simple }
            }
        }
    }

    // MARK: - Отчёт

    /// Метки, которые mkvmerge пишет к каждой дорожке, и что они значат.
    private static let statisticTags: Set<String> = [
        "BPS", "DURATION", "NUMBER_OF_FRAMES", "NUMBER_OF_BYTES", "_STATISTICS_WRITING_APP",
        "_STATISTICS_WRITING_DATE_UTC", "_STATISTICS_TAGS", "SOURCE_ID",
    ]

    private static func report(_ p: Parsed, fileSize: Int64) -> MediaInfoReport {
        var report = MediaInfoReport()
        let seconds = (p.duration ?? 0) * Double(p.timecodeScale) / 1e9

        var general = MediaInfoSectionBuilder(kind: .general)
        general.add("mediainfo.format", p.docType == "webm" ? "WebM" : "Matroska")
        general.add("mediainfo.formatVersion", p.docTypeVersion.map(String.init))
        general.add("mediainfo.fileSize", ByteText.file(fileSize))
        general.add("mediainfo.duration", MediaInfoText.duration(seconds))
        if seconds > 0 { general.add("mediainfo.overallBitrate", MediaInfoText.bitrate(Double(fileSize) * 8 / seconds)) }
        general.add("mediainfo.recorded", p.date.map { DateFormatter.fcxlDisplay(date: .medium, time: .medium).string(from: $0) })

        // Глобальные метки: известные — своими словами, остальные — в «Прочие».
        let knownGlobal: [String: String] = [
            "TITLE": "mediainfo.title", "ARTIST": "mediainfo.artist", "ALBUM": "mediainfo.album",
            "GENRE": "mediainfo.genre", "DATE_RELEASED": "mediainfo.year", "DATE_RECORDED": "mediainfo.year",
            "COMPOSER": "mediainfo.composer", "COMMENT": "mediainfo.comment", "DESCRIPTION": "mediainfo.description",
            "SUMMARY": "mediainfo.description", "COPYRIGHT": "mediainfo.copyright", "PUBLISHER": "mediainfo.publisher",
            "ENCODER": "mediainfo.software",
        ]
        var known: [String: String] = [:]
        var other: [MediaInfoReport.Row] = []
        for (name, value) in p.globalTags {
            if let key = knownGlobal[name.uppercased()] {
                if known[key] == nil { known[key] = value }
            } else {
                other.append(.init(label: name, value: value))
            }
        }
        if let title = p.title { known["mediainfo.title"] = title }
        // ffmpeg пишет своё имя трижды — в метку ENCODER, WritingApp и MuxingApp. Хватит одного раза.
        if known["mediainfo.software"] == p.writingApp { known["mediainfo.software"] = nil }
        for key in MediaTags.generalOrder { general.add(key, known[key]) }
        general.add("mediainfo.writingApp", p.writingApp)
        if p.muxingApp != p.writingApp { general.add("mediainfo.muxingApp", p.muxingApp) }
        if !p.chapters.isEmpty { general.add("mediainfo.chapters", "\(p.chapters.count)") }
        if p.attachments > 0 { general.add("mediainfo.attachments", "\(p.attachments)") }
        if let section = general.section(title: L("mediainfo.section.general")) { report.sections.append(section) }

        let video = p.tracks.filter { $0.type == 1 }
        let audio = p.tracks.filter { $0.type == 2 }
        let text = p.tracks.filter { $0.type == 17 }
        for (i, t) in video.enumerated() {
            if let s = videoSection(t).section(title: MediaInfo.sectionTitle(.video, number: i + 1, of: video.count)) {
                report.sections.append(s)
            }
        }
        for (i, t) in audio.enumerated() {
            if let s = audioSection(t).section(title: MediaInfo.sectionTitle(.audio, number: i + 1, of: audio.count)) {
                report.sections.append(s)
            }
        }
        for (i, t) in text.enumerated() {
            if let s = textSection(t).section(title: MediaInfo.sectionTitle(.text, number: i + 1, of: text.count)) {
                report.sections.append(s)
            }
        }
        if !p.chapters.isEmpty {
            report.sections.append(.init(kind: .chapters, title: L("mediainfo.section.chapters"),
                                         rows: p.chapters.map { .init(label: MediaInfoText.timestamp($0.seconds), value: $0.title) }))
        }
        if !other.isEmpty {
            report.sections.append(.init(kind: .tags, title: L("mediainfo.section.tags"), rows: other))
        }
        return report
    }

    private static func statistic(_ t: Track, _ name: String) -> String? {
        t.tags.first { $0.0.uppercased() == name }?.1
    }

    private static func common(_ t: Track, into s: inout MediaInfoSectionBuilder) {
        if let bps = statistic(t, "BPS").flatMap(Double.init) { s.add("mediainfo.bitrate", MediaInfoText.bitrate(bps)) }
        if let bytes = statistic(t, "NUMBER_OF_BYTES").flatMap(Int64.init) { s.add("mediainfo.streamSize", ByteText.file(bytes)) }
        s.add("mediainfo.language", MediaInfoText.language(t.languageIETF ?? t.language))
        s.add("mediainfo.trackName", t.name)
        var flags: [String] = []
        if t.isDefault { flags.append(L("mediainfo.flag.default")) }
        if t.forced { flags.append(L("mediainfo.flag.forced")) }
        if !t.enabled { flags.append(L("mediainfo.flag.disabled")) }
        s.add("mediainfo.flags", flags.joined(separator: ", "))
        for (name, value) in t.tags where !statisticTags.contains(name.uppercased()) {
            s.addRaw(name, value)
        }
    }

    private static func videoSection(_ t: Track) -> MediaInfoSectionBuilder {
        var s = MediaInfoSectionBuilder(kind: .video)
        let details: MediaInfoText.CodecDetails?
        switch t.codecID {
        case "V_MPEG4/ISO/AVC": details = t.codecPrivate.flatMap(MediaInfoText.avcDetails)
        case "V_MPEGH/ISO/HEVC": details = t.codecPrivate.flatMap(MediaInfoText.hevcDetails)
        case "V_AV1": details = t.codecPrivate.flatMap(MediaInfoText.av1Details)
        default: details = nil
        }
        let dv = t.dolbyVision.flatMap(MediaInfoText.dolbyVision)
        var codec = MediaInfoText.matroskaCodec(t.codecID)
        if t.codecID.hasPrefix("V_MS/VFW/"), let bih = t.codecPrivate, bih.count >= 20 {
            // BITMAPINFOHEADER: четыре буквы кодека с 16-го байта (XVID, DIVX, H264…).
            let fourCC = String(bytes: [UInt8](bih[16..<20]), encoding: .ascii) ?? ""
            codec = fourCC.isEmpty ? codec : "\(codec) (\(fourCC))"
        }
        if dv != nil { codec += ", Dolby Vision" }
        s.add("mediainfo.codec", codec)
        s.add("mediainfo.codecID", t.codecID)
        s.add("mediainfo.profile", details?.profile)
        s.add("mediainfo.compressor", t.codecName)
        s.add("mediainfo.resolution", MediaInfoText.resolution(width: t.pixelWidth, height: t.pixelHeight))
        // DisplayWidth/Height — в точках только при DisplayUnit 0; иначе это доли и сантиметры.
        let dw = t.displayUnit == 0 ? Double(t.displayWidth ?? t.pixelWidth) : Double(t.pixelWidth)
        let dh = t.displayUnit == 0 ? Double(t.displayHeight ?? t.pixelHeight) : Double(t.pixelHeight)
        s.add("mediainfo.aspect", MediaInfoText.aspectRatio(width: dw, height: dh))
        if let ns = t.defaultDuration, ns > 0 { s.add("mediainfo.frameRate", MediaInfoText.frameRate(1e9 / Double(ns))) }
        if t.interlaced != 0 {
            s.add("mediainfo.scan", t.interlaced == 1 ? L("mediainfo.scan.interlaced") : L("mediainfo.scan.progressive"))
        }
        s.add("mediainfo.bitDepth", (t.bitsPerChannel ?? details?.bitDepth).map(MediaInfoText.bits))
        s.add("mediainfo.chroma", details?.chroma)
        let transfer = t.transfer.flatMap(MediaInfoText.transfer(cicp:))
        s.add("mediainfo.primaries", t.primaries.flatMap(MediaInfoText.primaries(cicp:)))
        s.add("mediainfo.transfer", transfer?.name)
        s.add("mediainfo.matrix", t.matrix.flatMap(MediaInfoText.matrix(cicp:)))
        if let range = t.range, range == 1 || range == 2 {
            s.add("mediainfo.range", range == 2 ? L("mediainfo.range.full") : L("mediainfo.range.limited"))
        }
        s.add("mediainfo.hdr", MediaInfoText.hdr(transfer: transfer?.kind, dolbyVision: dv))
        if (t.maxCLL ?? 0) > 0 || (t.maxFALL ?? 0) > 0 {
            s.add("mediainfo.lightLevel", String(format: L("mediainfo.lightLevel.value"), t.maxCLL ?? 0, t.maxFALL ?? 0))
        }
        s.add("mediainfo.frames", statistic(t, "NUMBER_OF_FRAMES"))
        common(t, into: &s)
        return s
    }

    private static func audioSection(_ t: Track) -> MediaInfoSectionBuilder {
        var s = MediaInfoSectionBuilder(kind: .audio)
        var codec = MediaInfoText.matroskaCodec(t.codecID)
        if t.codecID == "A_AAC", let asc = t.codecPrivate, let kind = MediaInfoText.aacObjectType(asc) { codec = kind }
        s.add("mediainfo.codec", codec)
        s.add("mediainfo.codecID", t.codecID)
        s.add("mediainfo.compressor", t.codecName)
        s.add("mediainfo.channels", MediaInfoText.channels(t.channels))
        // У HE-AAC внутри половинная частота, а слышна — выходная.
        s.add("mediainfo.sampleRate", (t.outputSamplingFrequency ?? t.samplingFrequency).flatMap(MediaInfoText.sampleRate))
        s.add("mediainfo.bitDepth", t.bitDepth.map(MediaInfoText.bits))
        common(t, into: &s)
        return s
    }

    private static func textSection(_ t: Track) -> MediaInfoSectionBuilder {
        var s = MediaInfoSectionBuilder(kind: .text)
        s.add("mediainfo.codec", MediaInfoText.matroskaCodec(t.codecID))
        s.add("mediainfo.codecID", t.codecID)
        s.add("mediainfo.elements", statistic(t, "NUMBER_OF_FRAMES"))
        common(t, into: &s)
        return s
    }
}

// MARK: - EBML

/// Файл, из которого читаются заголовки элементов EBML и небольшие куски по месту.
final class EBMLFile {
    struct Header {
        let id: UInt32
        /// nil — длина неизвестна (поток, запись с камеры).
        let size: UInt64?
        let dataStart: UInt64
    }

    private let handle: FileHandle
    let length: UInt64

    init?(path: String) {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        self.handle = handle
        length = (try? handle.seekToEnd()) ?? 0
    }

    deinit { try? handle.close() }

    func bytes(at offset: UInt64, count: UInt64) -> Data? {
        guard offset + count <= length else { return nil }
        do {
            try handle.seek(toOffset: offset)
            let data = try handle.read(upToCount: Int(count)) ?? Data()
            return data.count == Int(count) ? data : nil
        } catch {
            return nil
        }
    }

    func header(at offset: UInt64) -> Header? {
        guard offset < length, let head = bytes(at: offset, count: min(12, length - offset)) else { return nil }
        let b = [UInt8](head)
        guard let id = EBMLBuffer.vint(b, at: 0, keepMarker: true), id.length <= 4,
              let size = EBMLBuffer.vint(b, at: id.length, keepMarker: false) else { return nil }
        return Header(id: UInt32(truncatingIfNeeded: id.value),
                      size: size.unknown ? nil : size.value,
                      dataStart: offset + UInt64(id.length + size.length))
    }
}

/// Кусок EBML в памяти: дети элемента и их значения.
struct EBMLBuffer {
    struct Element {
        let id: UInt32
        let bytes: ArraySlice<UInt8>

        func children() -> [Element] { EBMLBuffer(bytes).children() }

        var uint: UInt64 { bytes.prefix(8).reduce(0) { $0 << 8 | UInt64($1) } }

        var int: Int64 {
            guard let first = bytes.first else { return 0 }
            var value: Int64 = first & 0x80 != 0 ? -1 : 0
            for b in bytes.prefix(8) { value = value << 8 | Int64(b) }
            return value
        }

        var float: Double? {
            switch bytes.count {
            case 4: return Double(Float(bitPattern: UInt32(truncatingIfNeeded: uint)))
            case 8: return Double(bitPattern: uint)
            default: return nil
            }
        }

        var string: String {
            let trimmed = bytes.prefix { $0 != 0 }
            return String(decoding: trimmed, as: UTF8.self)
        }

        var data: Data { Data(bytes) }
    }

    let bytes: ArraySlice<UInt8>

    init(_ data: Data) { bytes = ArraySlice([UInt8](data)) }
    init(_ slice: ArraySlice<UInt8>) { bytes = slice }

    func children() -> [Element] {
        var out: [Element] = []
        var i = bytes.startIndex
        while i < bytes.endIndex {
            guard let id = Self.vint(bytes, at: i, keepMarker: true),
                  let size = Self.vint(bytes, at: i + id.length, keepMarker: false) else { break }
            let start = i + id.length + size.length
            // Неизвестная длина внутри уже прочитанного — до конца куска.
            guard start <= bytes.endIndex else { break }
            let room = UInt64(bytes.endIndex - start)
            let end = size.unknown || size.value > room ? bytes.endIndex : start + Int(size.value)
            out.append(Element(id: UInt32(truncatingIfNeeded: id.value), bytes: bytes[start..<end]))
            i = end
        }
        return out
    }

    /// Число переменной длины EBML: число ведущих нулей первого байта — сколько байт ещё.
    static func vint<C: RandomAccessCollection>(_ b: C, at index: C.Index, keepMarker: Bool) -> (value: UInt64, length: Int, unknown: Bool)?
    where C.Element == UInt8, C.Index == Int {
        guard index >= b.startIndex, index < b.endIndex else { return nil }
        let first = b[index]
        guard first != 0 else { return nil }
        let length = first.leadingZeroBitCount + 1
        guard index + length <= b.endIndex else { return nil }
        var value = UInt64(keepMarker ? first : first & (0xff >> length))
        var allOnes = (first & (0xff >> length)) == (0xff >> length)
        for k in 1..<length {
            let byte = b[index + k]
            value = value << 8 | UInt64(byte)
            if byte != 0xff { allOnes = false }
        }
        return (value, length, !keepMarker && allOnes)
    }
}
