import AudioToolbox
import AVFoundation
import CoreLocation
import CoreMedia
import Foundation

/// Сведения о видео- или звуковом файле, как в MediaInfo: общее, затем каждая дорожка своим
/// разделом, главы и все метки файла.
struct MediaInfoReport: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case general, video, audio, text, chapters, tags }

    struct Row: Equatable, Sendable, Identifiable {
        let label: String
        let value: String
        var id: String { label + "\u{1}" + value }
    }

    struct Section: Equatable, Sendable, Identifiable {
        let kind: Kind
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    var sections: [Section] = []
    /// Где снято — для карты под сведениями.
    var latitude: Double?
    var longitude: Double?
    /// Что не удалось и почему — над сведениями.
    var note: String?

    func section(_ kind: Kind, _ index: Int = 0) -> Section? {
        let found = sections.filter { $0.kind == kind }
        return index < found.count ? found[index] : nil
    }

    /// Значение строки по ключу её подписи (для проверок и для заголовка просмотра).
    func value(_ labelKey: String, in kind: Kind, _ index: Int = 0) -> String? {
        let label = L(labelKey)
        return section(kind, index)?.rows.first { $0.label == label }?.value
    }

    /// Для окна «Свойства»: размер файла там уже есть в верхней карточке.
    var withoutFileFacts: MediaInfoReport {
        var copy = self
        let size = L("mediainfo.fileSize")
        copy.sections = sections.compactMap { section in
            guard section.kind == .general else { return section }
            var trimmed = section
            trimmed.rows.removeAll { $0.label == size }
            return trimmed.rows.isEmpty ? nil : trimmed
        }
        return copy
    }

    /// Всё одним текстом — для «Скопировать сведения».
    var plainText: String {
        var lines: [String] = []
        if let note { lines.append(note); lines.append("") }
        for section in sections {
            lines.append(section.title)
            for row in section.rows { lines.append("\(row.label): \(row.value)") }
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Раздел, который собирают по строке: пустые значения пропускаются сами.
struct MediaInfoSectionBuilder {
    let kind: MediaInfoReport.Kind
    private(set) var rows: [MediaInfoReport.Row] = []

    init(kind: MediaInfoReport.Kind) { self.kind = kind }

    mutating func add(_ labelKey: String, _ value: String?) {
        addRaw(L(labelKey), value)
    }

    mutating func addRaw(_ label: String, _ value: String?) {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
        rows.append(.init(label: label, value: value))
    }

    func section(title: String) -> MediaInfoReport.Section? {
        rows.isEmpty ? nil : .init(kind: kind, title: title, rows: rows)
    }
}

enum MediaInfo {
    /// Кому показывать сведения: видео и звук — то, что просмотр играет.
    static func isMediaFile(name: String) -> Bool {
        let category = fileCategory(forFileName: name)
        return category == .video || category == .audio
    }

    static func read(path: String) async -> MediaInfoReport {
        let size = ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
        if MatroskaInfo.isMatroska(path: path), let report = MatroskaInfo.read(path: path, fileSize: size) {
            return report
        }
        if let report = await readWithAVFoundation(path: path, fileSize: size) { return report }
        return unreadable(path: path, fileSize: size)
    }

    /// macOS этот формат не знает (AVI, WMV, FLV…): честно сказать и показать то, что известно.
    static func unreadable(path: String, fileSize: Int64) -> MediaInfoReport {
        var general = MediaInfoSectionBuilder(kind: .general)
        general.add("mediainfo.format", containerName(path: path))
        general.add("mediainfo.fileSize", ByteText.file(fileSize))
        var report = MediaInfoReport()
        if let section = general.section(title: L("mediainfo.section.general")) { report.sections.append(section) }
        let ext = (path as NSString).pathExtension.uppercased()
        report.note = String(format: L("mediainfo.unreadable"), ext.isEmpty ? L("mediainfo.thisFormat") : ext)
        return report
    }

    // MARK: - Контейнер

    /// Что за контейнер — по первым байтам, а не по имени: «.mp4» бывает и QuickTime.
    static func containerName(path: String) -> String {
        if let brands = ftypBrands(path: path) {
            let major = brands.major
            switch major {
            case "qt  ": return "QuickTime"
            case "M4A ", "M4B ", "M4P ": return "MPEG-4 Audio"
            case "M4V ", "M4VH", "M4VP": return "MPEG-4 (iTunes)"
            case _ where major.hasPrefix("3gp"): return "3GPP"
            case _ where major.hasPrefix("3g2"): return "3GPP2"
            case "crx ": return "Canon RAW Video"
            default: return "MPEG-4"
            }
        }
        let ext = (path as NSString).pathExtension.lowercased()
        let names: [String: String] = [
            "mp3": "MPEG Audio (MP3)", "wav": "WAVE", "aif": "AIFF", "aiff": "AIFF", "aifc": "AIFF-C",
            "caf": "Core Audio (CAF)", "flac": "FLAC", "aac": "ADTS (AAC)", "ac3": "AC-3", "amr": "AMR",
            "au": "Sun Audio", "snd": "Sun Audio", "ogg": "Ogg", "opus": "Ogg (Opus)", "avi": "AVI",
            "wmv": "Windows Media", "wma": "Windows Media", "asf": "Windows Media", "flv": "Flash Video",
            "ts": "MPEG-TS", "m2ts": "BDAV (MPEG-TS)", "mts": "AVCHD (MPEG-TS)", "mpg": "MPEG-PS",
            "mpeg": "MPEG-PS", "vob": "DVD Video (MPEG-PS)", "mxf": "MXF", "rm": "RealMedia",
            "rmvb": "RealMedia", "ape": "Monkey's Audio", "dts": "DTS",
        ]
        return names[ext] ?? ext.uppercased()
    }

    /// Марка файла ISO BMFF: главная и совместимые — «isom (isom, iso2, avc1, mp41)».
    static func ftypBrands(path: String) -> (major: String, compatible: [String])? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 256), head.count >= 16 else { return nil }
        let b = [UInt8](head)
        guard String(bytes: b[4..<8], encoding: .ascii) == "ftyp" else { return nil }
        let size = min(Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3]), b.count)
        let major = String(bytes: b[8..<12], encoding: .macOSRoman) ?? ""
        var compatible: [String] = []
        var i = 16
        while i + 4 <= size {
            if let brand = String(bytes: b[i..<i + 4], encoding: .macOSRoman), brand != "\0\0\0\0" {
                compatible.append(brand)
            }
            i += 4
        }
        return (major, compatible)
    }

    // MARK: - Чтение через macOS

    static func readWithAVFoundation(path: String, fileSize: Int64) async -> MediaInfoReport? {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let loaded = try? await asset.load(.duration, .tracks), !loaded.1.isEmpty else { return nil }
        let (duration, tracks) = loaded
        let seconds = duration.seconds

        var report = MediaInfoReport()
        var general = MediaInfoSectionBuilder(kind: .general)
        general.add("mediainfo.format", containerName(path: path))
        if let brands = ftypBrands(path: path) {
            let list = brands.compatible.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
            general.add("mediainfo.brand",
                        brands.major.trimmingCharacters(in: .whitespaces) + (list.isEmpty ? "" : " (\(list))"))
        }
        general.add("mediainfo.fileSize", ByteText.file(fileSize))
        general.add("mediainfo.duration", MediaInfoText.duration(seconds))
        if seconds.isFinite, seconds > 0 {
            general.add("mediainfo.overallBitrate", MediaInfoText.bitrate(Double(fileSize) * 8 / seconds))
        }

        // Метки файла — из всех форматов меток сразу: у одного файла бывают и QuickTime, и iTunes.
        var items: [AVMetadataItem] = []
        if let formats = try? await asset.load(.availableMetadataFormats) {
            for format in formats { items += (try? await asset.loadMetadata(for: format)) ?? [] }
        }
        let tags = await MediaTags.read(items)
        let creation = await creationDate(asset)
        tags.fillGeneral(&general, recorded: creation)
        if let place = tags.coordinate {
            report.latitude = place.latitude
            report.longitude = place.longitude
        }

        let chapters = await chapterRows(asset)
        if !chapters.isEmpty { general.add("mediainfo.chapters", "\(chapters.count)") }

        if let section = general.section(title: L("mediainfo.section.general")) { report.sections.append(section) }

        let video = tracks.filter { $0.mediaType == .video }
        let audio = tracks.filter { $0.mediaType == .audio }
        let text = tracks.filter { [.subtitle, .text, .closedCaption].contains($0.mediaType) }
        for (i, track) in video.enumerated() {
            if let s = await videoSection(track, number: i + 1, of: video.count) { report.sections.append(s) }
        }
        for (i, track) in audio.enumerated() {
            if let s = await audioSection(track, number: i + 1, of: audio.count) { report.sections.append(s) }
        }
        for (i, track) in text.enumerated() {
            if let s = await textSection(track, number: i + 1, of: text.count) { report.sections.append(s) }
        }
        if !chapters.isEmpty {
            report.sections.append(.init(kind: .chapters, title: L("mediainfo.section.chapters"), rows: chapters))
        }
        if !tags.other.isEmpty {
            report.sections.append(.init(kind: .tags, title: L("mediainfo.section.tags"), rows: tags.other))
        }
        return report
    }

    static func sectionTitle(_ kind: MediaInfoReport.Kind, number: Int, of count: Int) -> String {
        let key: String
        switch kind {
        case .video: key = "mediainfo.section.video"
        case .audio: key = "mediainfo.section.audio"
        case .text: key = "mediainfo.section.text"
        default: return ""
        }
        return count > 1 ? String(format: L(key + "N"), number) : L(key)
    }

    private static func creationDate(_ asset: AVURLAsset) async -> Date? {
        guard let item = try? await asset.load(.creationDate) else { return nil }
        if let date = try? await item.load(.dateValue) { return date }
        if let text = try? await item.load(.stringValue) { return MediaTags.parseDate(text) }
        return nil
    }

    private static func chapterRows(_ asset: AVURLAsset) async -> [MediaInfoReport.Row] {
        guard let groups = try? await asset.loadChapterMetadataGroups(
            bestMatchingPreferredLanguages: [AppLanguage.displayLocale.identifier] + Locale.preferredLanguages)
        else { return [] }
        var rows: [MediaInfoReport.Row] = []
        for group in groups.prefix(500) {
            let titleItem = AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle).first
                ?? group.items.first
            let title = (try? await titleItem?.load(.stringValue)) ?? nil
            rows.append(.init(label: MediaInfoText.timestamp(group.timeRange.start.seconds),
                              value: title ?? "—"))
        }
        return rows
    }

    // MARK: Дорожки

    private static func commonInfo(_ track: AVAssetTrack, into section: inout MediaInfoSectionBuilder) async {
        let (lang, extLang, enabled) = (try? await track.load(.languageCode, .extendedLanguageTag, .isEnabled))
            ?? (nil, nil, true)
        section.add("mediainfo.language", MediaInfoText.language(extLang ?? lang))
        if let meta = try? await track.load(.commonMetadata),
           let title = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierTitle).first {
            section.add("mediainfo.trackName", (try? await title.load(.stringValue)) ?? nil)
        }
        if !enabled { section.add("mediainfo.flags", L("mediainfo.flag.disabled")) }
    }

    private static func atoms(_ desc: CMFormatDescription) -> [String: Data] {
        guard let raw = CMFormatDescriptionGetExtension(
            desc, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        else { return [:] }
        var out: [String: Data] = [:]
        for (key, value) in raw {
            if let data = value as? Data { out[key] = data } else if let list = value as? [Data], let first = list.first { out[key] = first }
        }
        return out
    }

    private static func videoSection(_ track: AVAssetTrack, number: Int, of count: Int) async -> MediaInfoReport.Section? {
        guard let geometry = try? await track.load(.formatDescriptions, .naturalSize, .preferredTransform)
        else { return nil }
        let (descs, natural, transform) = geometry
        let (fps, rate, minFrame) = (try? await track.load(.nominalFrameRate, .estimatedDataRate, .minFrameDuration))
            ?? (Float(0), Float(0), CMTime.invalid)
        let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
        var s = MediaInfoSectionBuilder(kind: .video)
        guard let desc = descs.first else { return nil }

        let fourCC = MediaInfoText.fourCC(CMFormatDescriptionGetMediaSubType(desc))
        let atoms = atoms(desc)
        let dv = (atoms["dvcC"] ?? atoms["dvvC"] ?? atoms["dvwC"]).flatMap(MediaInfoText.dolbyVision)
        var codec = MediaInfoText.videoCodec(fourCC: fourCC)
        if dv != nil, !codec.contains("Dolby Vision") { codec += ", Dolby Vision" }
        s.add("mediainfo.codec", codec)
        s.add("mediainfo.codecID", fourCC.trimmingCharacters(in: .whitespaces))
        let details = atoms["avcC"].flatMap(MediaInfoText.avcDetails)
            ?? atoms["hvcC"].flatMap(MediaInfoText.hevcDetails)
            ?? atoms["av1C"].flatMap(MediaInfoText.av1Details)
            ?? atoms["vpcC"].flatMap(MediaInfoText.vp9Details)
        s.add("mediainfo.profile", details?.profile)
        if let name = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_FormatName) as? String,
           name != fourCC, name != codec {
            s.add("mediainfo.compressor", name)
        }

        let shown = natural.applying(transform)
        let width = Int(abs(shown.width).rounded()), height = Int(abs(shown.height).rounded())
        s.add("mediainfo.resolution", MediaInfoText.resolution(width: width, height: height))
        var aspectW = Double(abs(shown.width)), aspectH = Double(abs(shown.height))
        if let pasp = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_PixelAspectRatio) as? [String: Any],
           let h = (pasp[kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing as String] as? NSNumber)?.doubleValue,
           let v = (pasp[kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing as String] as? NSNumber)?.doubleValue,
           h > 0, v > 0, h != v {
            if abs(transform.b) > 0.5 { aspectH *= h / v } else { aspectW *= h / v }
        }
        s.add("mediainfo.aspect", MediaInfoText.aspectRatio(width: aspectW, height: aspectH))
        let angle = Int((atan2(transform.b, transform.a) * 180 / .pi).rounded())
        if angle != 0 { s.add("mediainfo.rotation", "\((angle + 360) % 360)°") }

        if let rateText = MediaInfoText.frameRate(Double(fps)) {
            // Переменная частота (телефоны): самый короткий кадр заметно короче среднего.
            if minFrame.isNumeric, minFrame.seconds > 0, 1 / minFrame.seconds > Double(fps) * 1.1 {
                s.add("mediainfo.frameRate", String(format: L("mediainfo.frameRate.variable"), rateText))
            } else {
                s.add("mediainfo.frameRate", rateText)
            }
        }
        s.add("mediainfo.bitrate", MediaInfoText.bitrate(Double(rate)))

        let bits = details?.bitDepth
            ?? (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber)?.intValue
        s.add("mediainfo.bitDepth", bits.map(MediaInfoText.bits))
        s.add("mediainfo.chroma", details?.chroma)
        if let fields = (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_FieldCount) as? NSNumber)?.intValue {
            s.add("mediainfo.scan", fields == 2 ? L("mediainfo.scan.interlaced") : L("mediainfo.scan.progressive"))
        }

        let primaries = (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String)
            .flatMap(MediaInfoText.primaries(coreMedia:))
        let transfer = (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String)
            .flatMap(MediaInfoText.transfer(coreMedia:))
        let matrix = (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String)
            .flatMap(MediaInfoText.matrix(coreMedia:))
        s.add("mediainfo.primaries", primaries)
        s.add("mediainfo.transfer", transfer?.name)
        s.add("mediainfo.matrix", matrix)
        if let full = (CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? NSNumber)?.boolValue {
            s.add("mediainfo.range", full ? L("mediainfo.range.full") : L("mediainfo.range.limited"))
        }
        var hdr = MediaInfoText.hdr(transfer: transfer?.kind, dolbyVision: dv)
        if hdr == nil, characteristics.contains(.containsHDRVideo) { hdr = "HDR" }
        s.add("mediainfo.hdr", hdr)
        if let light = CMFormatDescriptionGetExtension(desc, extensionKey: kCMFormatDescriptionExtension_ContentLightLevelInfo) as? Data,
           light.count >= 4 {
            let b = [UInt8](light)
            let cll = Int(b[0]) << 8 | Int(b[1]), fall = Int(b[2]) << 8 | Int(b[3])
            if cll > 0 || fall > 0 { s.add("mediainfo.lightLevel", String(format: L("mediainfo.lightLevel.value"), cll, fall)) }
        }

        await commonInfo(track, into: &s)
        return s.section(title: sectionTitle(.video, number: number, of: count))
    }

    private static func audioSection(_ track: AVAssetTrack, number: Int, of count: Int) async -> MediaInfoReport.Section? {
        guard let descs = try? await track.load(.formatDescriptions), let desc = descs.first else { return nil }
        let rate = (try? await track.load(.estimatedDataRate)) ?? 0
        var s = MediaInfoSectionBuilder(kind: .audio)
        let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee
        let formatID = MediaInfoText.fourCC(asbd?.mFormatID ?? CMFormatDescriptionGetMediaSubType(desc))
        let subtype = MediaInfoText.fourCC(CMFormatDescriptionGetMediaSubType(desc))
        s.add("mediainfo.codec", MediaInfoText.audioCodec(formatID: formatID))
        s.add("mediainfo.codecID", subtype.trimmingCharacters(in: .whitespaces))
        if let asbd {
            s.add("mediainfo.channels", MediaInfoText.channels(Int(asbd.mChannelsPerFrame)))
            // Раскладка нужна, когда каналов больше двух: «стерео» уже сказано числом каналов.
            if asbd.mChannelsPerFrame > 2 { s.add("mediainfo.channelLayout", channelLayoutName(desc)) }
            s.add("mediainfo.sampleRate", MediaInfoText.sampleRate(asbd.mSampleRate))
            s.add("mediainfo.bitDepth", audioBitDepth(asbd).map(MediaInfoText.bits))
        }
        s.add("mediainfo.bitrate", MediaInfoText.bitrate(Double(rate)))
        await commonInfo(track, into: &s)
        return s.section(title: sectionTitle(.audio, number: number, of: count))
    }

    /// Разрядность: у PCM — прямо в описании; у ALAC и FLAC — флагом источника.
    static func audioBitDepth(_ asbd: AudioStreamBasicDescription) -> Int? {
        if asbd.mFormatID == kAudioFormatLinearPCM { return asbd.mBitsPerChannel > 0 ? Int(asbd.mBitsPerChannel) : nil }
        if asbd.mFormatID == kAudioFormatAppleLossless || asbd.mFormatID == kAudioFormatFLAC {
            switch asbd.mFormatFlags {
            case kAppleLosslessFormatFlag_16BitSourceData: return 16
            case kAppleLosslessFormatFlag_20BitSourceData: return 20
            case kAppleLosslessFormatFlag_24BitSourceData: return 24
            case kAppleLosslessFormatFlag_32BitSourceData: return 32
            default: return nil
            }
        }
        return nil
    }

    /// «L R C LFE Ls Rs» — раскладка каналов словами Core Audio, если файл её называет.
    private static func channelLayoutName(_ desc: CMAudioFormatDescription) -> String? {
        var layoutSize = 0
        guard let layout = CMAudioFormatDescriptionGetChannelLayout(desc, sizeOut: &layoutSize), layoutSize > 0 else {
            return nil
        }
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioFormatGetProperty(kAudioFormatProperty_ChannelLayoutSimpleName,
                                            UInt32(layoutSize), layout, &size, &name)
        guard status == noErr, let text = name?.takeRetainedValue() as String? else { return nil }
        return text
    }

    private static func textSection(_ track: AVAssetTrack, number: Int, of count: Int) async -> MediaInfoReport.Section? {
        guard let descs = try? await track.load(.formatDescriptions), let desc = descs.first else { return nil }
        var s = MediaInfoSectionBuilder(kind: .text)
        let fourCC = MediaInfoText.fourCC(CMFormatDescriptionGetMediaSubType(desc))
        s.add("mediainfo.format", MediaInfoText.textCodec(fourCC: fourCC))
        s.add("mediainfo.codecID", fourCC.trimmingCharacters(in: .whitespaces))
        let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
        if characteristics.contains(.containsOnlyForcedSubtitles) {
            s.add("mediainfo.flags", L("mediainfo.flag.forced"))
        }
        await commonInfo(track, into: &s)
        return s.section(title: sectionTitle(.text, number: number, of: count))
    }
}

// MARK: - Метки файла

/// Метки из файла: известные — своими словами в «Общем», остальные — в «Прочих метках»
/// под своими именами.
struct MediaTags {
    var known: [String: String] = [:]
    var other: [MediaInfoReport.Row] = []
    var coordinate: (latitude: Double, longitude: Double)?

    /// Порядок известных меток в разделе «Общее».
    static let generalOrder = [
        "mediainfo.title", "mediainfo.artist", "mediainfo.album", "mediainfo.albumArtist",
        "mediainfo.trackNumber", "mediainfo.genre", "mediainfo.year", "mediainfo.composer",
        "mediainfo.description", "mediainfo.comment", "mediainfo.copyright", "mediainfo.publisher",
        "mediainfo.software", "mediainfo.camera", "mediainfo.lens", "mediainfo.place",
    ]

    func fillGeneral(_ general: inout MediaInfoSectionBuilder, recorded: Date?) {
        if let recorded {
            general.add("mediainfo.recorded", DateFormatter.fcxlDisplay(date: .medium, time: .medium).string(from: recorded))
        } else {
            general.add("mediainfo.recorded", known["mediainfo.recorded"])
        }
        for key in Self.generalOrder { general.add(key, known[key]) }
    }

    static func read(_ items: [AVMetadataItem]) async -> MediaTags {
        var tags = MediaTags()
        var make: String?, model: String?
        var seen = Set<String>()
        for item in items {
            let rawKey = keyName(item)
            guard let value = await valueText(item) else { continue }
            guard let label = knownLabel(item, rawKey: rawKey) else {
                guard !rawKey.isEmpty, !hiddenKeys.contains(rawKey) else { continue }
                if seen.insert(rawKey + "\u{1}" + value).inserted { tags.other.append(.init(label: rawKey, value: value)) }
                continue
            }
            if label == "mediainfo.make" {
                make = make ?? value
            } else if label == "mediainfo.model" {
                model = model ?? value
            } else if label == "mediainfo.place" {
                if tags.coordinate == nil, let c = MediaInfoText.coordinate(iso6709: value) {
                    tags.coordinate = (c.latitude, c.longitude)
                    tags.known[label] = PhotoMetadataService.format(c)
                }
            } else if label == "mediainfo.recorded" {
                if tags.known[label] == nil {
                    tags.known[label] = parseDate(value).map {
                        DateFormatter.fcxlDisplay(date: .medium, time: .medium).string(from: $0)
                    } ?? value
                }
            } else if generalOrder.contains(label) {
                if tags.known[label] == nil { tags.known[label] = value }
            } else if seen.insert(label + "\u{1}" + value).inserted {
                // Известная, но не для «Общего» (ключевые слова, оценка…) — в «Прочие» своим именем.
                tags.other.append(.init(label: L(label), value: value))
            }
        }
        let camera = [make, model].compactMap { $0 }.reduce(into: [String]()) { parts, word in
            // «Apple» + «Apple iPhone 15» — марка уже в модели, дважды её не пишем.
            if let last = parts.last, word.hasPrefix(last) { parts[parts.count - 1] = word } else { parts.append(word) }
        }
        if !camera.isEmpty { tags.known["mediainfo.camera"] = camera.joined(separator: " ") }
        return tags
    }

    /// Служебные метки iPhone и монтажных программ: человеку в них читать нечего.
    static let hiddenKeys: Set<String> = [
        "com.apple.quicktime.content.identifier", "com.apple.quicktime.live-photo.auto",
        "com.apple.quicktime.live-photo.vitality-score", "com.apple.quicktime.live-photo.vitality-scoring-version",
        "com.apple.quicktime.full-frame-rate-playback-intent", "com.apple.photos.originating.signature",
        "com.apple.quicktime.cinematic-video", "iTunSMPB", "iTunNORM",
    ]

    static func keyName(_ item: AVMetadataItem) -> String {
        if let key = item.key as? String { return key }
        if let number = item.key as? NSNumber { return MediaInfoText.fourCC(number.uint32Value) }
        if let id = item.identifier?.rawValue, let slash = id.firstIndex(of: "/") {
            return String(id[id.index(after: slash)...]).removingPercentEncoding ?? String(id[id.index(after: slash)...])
        }
        return ""
    }

    /// Подпись метки, если её смысл известен. Общие ключи AVFoundation одни на все форматы.
    static func knownLabel(_ item: AVMetadataItem, rawKey: String) -> String? {
        switch item.commonKey {
        case .commonKeyTitle?: return "mediainfo.title"
        case .commonKeyArtist?, .commonKeyCreator?, .commonKeyAuthor?: return "mediainfo.artist"
        case .commonKeyAlbumName?: return "mediainfo.album"
        case .commonKeyDescription?: return "mediainfo.description"
        case .commonKeyCopyrights?: return "mediainfo.copyright"
        case .commonKeyPublisher?: return "mediainfo.publisher"
        case .commonKeySoftware?: return "mediainfo.software"
        case .commonKeyMake?: return "mediainfo.make"
        case .commonKeyModel?: return "mediainfo.model"
        case .commonKeyLocation?: return "mediainfo.place"
        case .commonKeyCreationDate?: return "mediainfo.recorded"
        case .commonKeyType?: return "mediainfo.genre"
        case .commonKeyArtwork?: return "mediainfo.artwork"
        default: break
        }
        switch rawKey {
        case "©nam", "TIT2", "com.apple.quicktime.title": return "mediainfo.title"
        case "©ART", "TPE1", "com.apple.quicktime.artist", "©aut": return "mediainfo.artist"
        case "aART", "TPE2": return "mediainfo.albumArtist"
        case "©alb", "TALB", "com.apple.quicktime.album": return "mediainfo.album"
        case "©gen", "gnre", "TCON", "com.apple.quicktime.genre": return "mediainfo.genre"
        case "©day", "TYER", "TDRC", "com.apple.quicktime.year": return "mediainfo.year"
        case "©wrt", "TCOM", "com.apple.quicktime.composer": return "mediainfo.composer"
        case "©cmt", "COMM", "com.apple.quicktime.comment": return "mediainfo.comment"
        case "desc", "ldes", "com.apple.quicktime.description": return "mediainfo.description"
        case "cprt", "©cpy", "TCOP", "com.apple.quicktime.copyright": return "mediainfo.copyright"
        case "©too", "TSSE", "encoder", "com.apple.quicktime.software", "©swr": return "mediainfo.software"
        case "©mak", "com.apple.quicktime.make": return "mediainfo.make"
        case "©mod", "com.apple.quicktime.model": return "mediainfo.model"
        case "©xyz", "com.apple.quicktime.location.ISO6709": return "mediainfo.place"
        case "com.apple.quicktime.creationdate": return "mediainfo.recorded"
        case "com.apple.quicktime.camera.lens_model": return "mediainfo.lens"
        case "trkn", "TRCK": return "mediainfo.trackNumber"
        case "com.apple.quicktime.keywords", "keyw": return "mediainfo.keywords"
        case "covr", "APIC", "com.apple.quicktime.artwork": return "mediainfo.artwork"
        case "com.apple.quicktime.rating.user", "rtng": return "mediainfo.rating"
        default: return nil
        }
    }

    /// Значение метки словами. Картинка (обложка) — её размером, а не байтами.
    static func valueText(_ item: AVMetadataItem) async -> String? {
        if let text = try? await item.load(.stringValue), !text.isEmpty {
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let date = try? await item.load(.dateValue) {
            return DateFormatter.fcxlDisplay(date: .medium, time: .medium).string(from: date)
        }
        if let number = try? await item.load(.numberValue) { return number.stringValue }
        if let data = try? await item.load(.dataValue) {
            if MediaTags.keyName(item) == "trkn", data.count >= 6 {
                let b = [UInt8](data)
                let n = Int(b[2]) << 8 | Int(b[3]), total = Int(b[4]) << 8 | Int(b[5])
                return n == 0 ? nil : total > 0 ? "\(n) / \(total)" : "\(n)"
            }
            return String(format: L("mediainfo.binary"), ByteText.file(Int64(data.count)))
        }
        return nil
    }

    /// Даты в метках: ISO 8601 с поясом («2024-05-12T14:03:11+0300») или просто год.
    static func parseDate(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
                                                       [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone]] {
            iso.formatOptions = options
            if let date = iso.date(from: text) { return date }
        }
        return nil
    }
}
