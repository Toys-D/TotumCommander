import CoreLocation
import Foundation

/// Как сказать человеку то, что записано в видео- или звуковом файле: имена кодеков вместо
/// четырёх букв, профиль и уровень из записи настройки кодека, частоты, битрейты, длительность.
///
/// Только чистые функции — числа и байты на входе, строки на выходе. Читают файлы
/// `MediaInfo` (через macOS) и `MatroskaInfo` (своим разбором), а говорят одинаково отсюда.
enum MediaInfoText {

    // MARK: - Числа

    static func number(_ value: Double, maxFraction: Int) -> String {
        let f = NumberFormatter()
        f.locale = AppLanguage.displayLocale
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = maxFraction
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// «3:12», «1:02:05» — как у проигрывателя. Нет длительности — нет строки.
    static func duration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        return timestamp(max(seconds, 1))
    }

    /// Место на шкале: «0:00», «2:30», «1:02:05». Ноль — тоже место (начало первой главы).
    static func timestamp(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(0, Int(seconds.rounded())) : 0
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func bitrate(_ bitsPerSecond: Double) -> String? {
        guard bitsPerSecond.isFinite, bitsPerSecond > 0 else { return nil }
        if bitsPerSecond >= 1_000_000 {
            let mbps = bitsPerSecond / 1_000_000
            return String(format: L("mediainfo.unit.mbps"), number(mbps, maxFraction: mbps >= 100 ? 0 : 1))
        }
        return String(format: L("mediainfo.unit.kbps"), number((bitsPerSecond / 1000).rounded(), maxFraction: 0))
    }

    static func sampleRate(_ hz: Double) -> String? {
        guard hz.isFinite, hz > 0 else { return nil }
        if hz >= 1000 { return String(format: L("mediainfo.unit.khz"), number(hz / 1000, maxFraction: 3)) }
        return String(format: L("mediainfo.unit.hz"), number(hz, maxFraction: 0))
    }

    static func channels(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        let layout: String?
        switch count {
        case 1: layout = L("mediainfo.channels.mono")
        case 2: layout = L("mediainfo.channels.stereo")
        case 6: layout = "5.1"
        case 8: layout = "7.1"
        default: layout = nil
        }
        return layout.map { "\(count) (\($0))" } ?? "\(count)"
    }

    static func bits(_ n: Int) -> String { String(format: L("mediainfo.bits"), n) }

    /// «3840 × 2160 (4K UHD)». Название — только у стандартных размеров: 2704 × 1520 с экшн-камеры
    /// не «QHD», и придумывать ему имя хуже, чем промолчать.
    static func resolution(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        var notes: [String] = []
        if let label = sizeLabel(width: width, height: height) { notes.append(label) }
        if height > width { notes.append(L("mediainfo.vertical")) }
        let base = "\(width) × \(height)"
        return notes.isEmpty ? base : base + " (" + notes.joined(separator: ", ") + ")"
    }

    static func sizeLabel(width: Int, height: Int) -> String? {
        let long = max(width, height), short = min(width, height)
        switch long {
        case 7680 where short <= 4320: return "8K UHD"
        case 4096 where short <= 2160: return "DCI 4K"
        case 3840 where short <= 2160: return "4K UHD"
        case 2560 where short <= 1440: return "QHD"
        case 1920 where short <= 1080: return "Full HD"
        case 1280 where short <= 720: return "HD"
        case 704, 720 where (480...576).contains(short): return "SD"
        default: return nil
        }
    }

    /// «16:9», «2.39:1». Около привычного соотношения — его имя, иначе десятичная дробь.
    static func aspectRatio(width: Double, height: Double) -> String? {
        guard width > 0, height > 0 else { return nil }
        let r = width / height
        let known: [(Double, String)] = [
            (16.0 / 9, "16:9"), (4.0 / 3, "4:3"), (3.0 / 2, "3:2"), (1, "1:1"), (5.0 / 4, "5:4"),
            (21.0 / 9, "21:9"), (1.85, "1.85:1"), (2.35, "2.35:1"), (2.39, "2.39:1"), (2, "2:1"),
            (256.0 / 135, "1.90:1"), (9.0 / 16, "9:16"), (3.0 / 4, "3:4"), (2.0 / 3, "2:3"),
        ]
        for (value, name) in known where abs(r - value) / value < 0.006 { return name }
        return number(r, maxFraction: 2) + ":1"
    }

    /// «23,976 к/с», «25 к/с». Дробные частоты NTSC — их привычной записью, а не 23,976024.
    static func frameRate(_ fps: Double) -> String? {
        guard fps.isFinite, fps > 0 else { return nil }
        for v in [23.976, 29.97, 47.952, 59.94, 119.88] where abs(fps - v) < 0.005 {
            return String(format: L("mediainfo.unit.fps"), number(v, maxFraction: 3))
        }
        let whole = abs(fps.rounded() - fps) < 0.001
        return String(format: L("mediainfo.unit.fps"), number(fps, maxFraction: whole ? 0 : 3))
    }

    /// Название языка по коду любого вида: «rus», «ru», «ru-RU». «und» — язык не указан.
    static func language(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespaces), !code.isEmpty,
              !["und", "mis", "mul", "zxx", "qaa"].contains(code.lowercased()) else { return nil }
        guard let name = AppLanguage.displayLocale.localizedString(forLanguageCode: code),
              !name.isEmpty else { return code }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func chroma(_ format: Int) -> String? {
        switch format {
        case 0: return "4:0:0"
        case 1: return "4:2:0"
        case 2: return "4:2:2"
        case 3: return "4:4:4"
        default: return nil
        }
    }

    // MARK: - Записи настройки кодеков

    /// Что сказано в записи настройки кодека: профиль с уровнем, разрядность, цветность.
    struct CodecDetails: Equatable {
        var profile: String?
        var bitDepth: Int?
        var chroma: String?
    }

    /// avcC (ISO/IEC 14496-15 §5.3.3.1). У профилей High в хвосте записи ещё формат
    /// цветности и разрядность — их пишут не все кодировщики.
    static func avcDetails(_ avcC: Data) -> CodecDetails? {
        let b = [UInt8](avcC)
        guard b.count >= 4, b[0] == 1 else { return nil }
        let profile = Int(b[1]), level = Int(b[3])
        let name: String
        switch profile {
        case 66: name = b[2] & 0x40 != 0 ? "Constrained Baseline" : "Baseline"
        case 77: name = "Main"
        case 88: name = "Extended"
        case 100: name = "High"
        case 110: name = "High 10"
        case 122: name = "High 4:2:2"
        case 244: name = "High 4:4:4 Predictive"
        case 44: name = "CAVLC 4:4:4 Intra"
        case 118: name = "Multiview High"
        case 128: name = "Stereo High"
        default: name = "\(profile)"
        }
        let levelText = level == 9 ? "1b" : (level % 10 == 0 ? "\(level / 10)" : "\(level / 10).\(level % 10)")
        var details = CodecDetails(profile: "\(name)@L\(levelText)")
        if [100, 110, 122, 244].contains(profile), let tail = avcTail(b) {
            details.chroma = chroma(tail.chroma)
            details.bitDepth = tail.luma
        }
        return details
    }

    private static func avcTail(_ b: [UInt8]) -> (chroma: Int, luma: Int)? {
        guard b.count > 6 else { return nil }
        var i = 6
        for _ in 0..<Int(b[5] & 0x1f) {
            guard i + 2 <= b.count else { return nil }
            i += 2 + (Int(b[i]) << 8 | Int(b[i + 1]))
        }
        guard i < b.count else { return nil }
        let pps = Int(b[i]); i += 1
        for _ in 0..<pps {
            guard i + 2 <= b.count else { return nil }
            i += 2 + (Int(b[i]) << 8 | Int(b[i + 1]))
        }
        // Три байта с занятыми единицами верхних битов — иначе это не хвост, а мусор.
        guard i + 3 <= b.count, b[i] & 0xfc == 0xfc, b[i + 1] & 0xf8 == 0xf8 else { return nil }
        return (Int(b[i] & 0x03), Int(b[i + 1] & 0x07) + 8)
    }

    /// hvcC (ISO/IEC 14496-15 §8.3.3.1). Уровень записан тридцатыми: 153 — это 5.1.
    static func hevcDetails(_ hvcC: Data) -> CodecDetails? {
        let b = [UInt8](hvcC)
        guard b.count >= 23, b[0] == 1 else { return nil }
        let tier = (b[1] >> 5) & 1, idc = Int(b[1] & 0x1f)
        let name: String
        switch idc {
        case 1: name = "Main"
        case 2: name = "Main 10"
        case 3: name = "Main Still Picture"
        case 4: name = "Format Range"
        case 5: name = "High Throughput"
        case 9: name = "Screen Content"
        default: name = "\(idc)"
        }
        let level = Int(b[12])
        let levelText = level % 30 == 0 ? "\(level / 30)" : "\(level / 30).\(level % 30 / 3)"
        return CodecDetails(profile: "\(name)@L\(levelText)@\(tier == 1 ? "High" : "Main")",
                            bitDepth: Int(b[17] & 0x07) + 8,
                            chroma: chroma(Int(b[16] & 0x03)))
    }

    /// av1C (AV1 Codec ISO Media File Format Binding §2.3).
    static func av1Details(_ av1C: Data) -> CodecDetails? {
        let b = [UInt8](av1C)
        guard b.count >= 4, b[0] & 0x80 != 0 else { return nil }
        let profile = Int(b[1] >> 5), levelIndex = Int(b[1] & 0x1f)
        let names = ["Main", "High", "Professional"]
        let name = profile < names.count ? names[profile] : "\(profile)"
        let levelText = levelIndex == 31 ? "max" : "\(2 + levelIndex >> 2).\(levelIndex & 3)"
        let high = b[2] & 0x40 != 0, twelve = b[2] & 0x20 != 0, mono = b[2] & 0x10 != 0
        let sx = b[2] & 0x08 != 0, sy = b[2] & 0x04 != 0
        let chromaText = mono ? "4:0:0" : sx && sy ? "4:2:0" : sx ? "4:2:2" : "4:4:4"
        return CodecDetails(profile: "\(name)@L\(levelText)",
                            bitDepth: high ? (twelve ? 12 : 10) : 8,
                            chroma: chromaText)
    }

    /// vpcC (VP Codec ISO Media File Format Binding): полная коробка — версия и флаги впереди.
    static func vp9Details(_ vpcC: Data) -> CodecDetails? {
        let b = [UInt8](vpcC)
        guard b.count >= 7, b[0] == 1 else { return nil }
        let profile = Int(b[4]), level = Int(b[5])
        let depth = Int(b[6] >> 4), sub = Int(b[6] >> 1 & 0x07)
        let chromaText = sub <= 1 ? "4:2:0" : sub == 2 ? "4:2:2" : "4:4:4"
        let levelText = level % 10 == 0 ? "\(level / 10)" : "\(level / 10).\(level % 10)"
        return CodecDetails(profile: "Profile \(profile)@L\(levelText)",
                            bitDepth: depth > 0 ? depth : nil, chroma: chromaText)
    }

    /// Dolby Vision: профиль, уровень и с чем совместима основа (1 — HDR10, 2 — SDR, 4 — HLG).
    struct DolbyVision: Equatable {
        let profile: String
        let level: Int
        let compatibility: Int
    }

    /// dvcC / dvvC / dvwC — одна раскладка (Dolby Vision Streams Within the ISO BMFF §3.2).
    static func dolbyVision(_ record: Data) -> DolbyVision? {
        let b = [UInt8](record)
        guard b.count >= 5 else { return nil }
        let profile = Int(b[2] >> 1)
        let level = Int(b[2] & 1) << 5 | Int(b[3] >> 3)
        let compatibility = Int(b[4] >> 4)
        let name = compatibility > 0 && [8, 9, 10].contains(profile) ? "\(profile).\(compatibility)" : "\(profile)"
        return DolbyVision(profile: name, level: level, compatibility: compatibility)
    }

    /// Аудио в MPEG-4: тип объекта — первые пять бит AudioSpecificConfig.
    static func aacObjectType(_ asc: Data) -> String? {
        guard let first = asc.first else { return nil }
        switch Int(first >> 3) {
        case 1: return "AAC Main"
        case 2: return "AAC LC"
        case 3: return "AAC SSR"
        case 4: return "AAC LTP"
        case 5: return "HE-AAC"
        case 23: return "AAC LD"
        case 29: return "HE-AAC v2"
        case 39: return "AAC ELD"
        case 42: return "xHE-AAC"
        default: return nil
        }
    }

    // MARK: - Цвет

    enum TransferKind: Equatable { case pq, hlg, other }

    struct Transfer: Equatable {
        let name: String
        let kind: TransferKind
    }

    /// Коды ISO/IEC 23091-4 (CICP) — их пишут и Matroska, и записи кодеков.
    static func primaries(cicp: Int) -> String? {
        switch cicp {
        case 1: return "BT.709"
        case 4: return "BT.470 M"
        case 5: return "BT.601 PAL"
        case 6, 7: return "BT.601 NTSC"
        case 9: return "BT.2020"
        case 10: return "XYZ"
        case 11: return "DCI P3"
        case 12: return "Display P3"
        default: return nil
        }
    }

    static func transfer(cicp: Int) -> Transfer? {
        switch cicp {
        case 1, 6, 14, 15: return Transfer(name: "BT.709", kind: .other)
        case 4: return Transfer(name: "BT.470 M", kind: .other)
        case 5: return Transfer(name: "BT.470 BG", kind: .other)
        case 8: return Transfer(name: L("mediainfo.color.linear"), kind: .other)
        case 13: return Transfer(name: "sRGB", kind: .other)
        case 16: return Transfer(name: "PQ (SMPTE ST 2084)", kind: .pq)
        case 17: return Transfer(name: "SMPTE ST 428", kind: .other)
        case 18: return Transfer(name: "HLG (ARIB STD-B67)", kind: .hlg)
        default: return nil
        }
    }

    static func matrix(cicp: Int) -> String? {
        switch cicp {
        case 0: return "RGB"
        case 1: return "BT.709"
        case 5, 6: return "BT.601"
        case 7: return "SMPTE 240M"
        case 9: return "BT.2020 NCL"
        case 10: return "BT.2020 CL"
        case 14: return "ICtCp"
        default: return nil
        }
    }

    /// Те же сведения в словах Core Media (kCMFormatDescriptionColorPrimaries_… и т. д.).
    static func primaries(coreMedia value: String) -> String? {
        switch value {
        case "ITU_R_709_2": return "BT.709"
        case "ITU_R_2020": return "BT.2020"
        case "P3_D65": return "Display P3"
        case "DCI_P3": return "DCI P3"
        case "SMPTE_C": return "BT.601 NTSC"
        case "EBU_3213": return "BT.601 PAL"
        default: return value
        }
    }

    static func transfer(coreMedia value: String) -> Transfer? {
        switch value {
        case "ITU_R_709_2", "ITU_R_2020": return Transfer(name: "BT.709", kind: .other)
        case "SMPTE_ST_2084_PQ": return Transfer(name: "PQ (SMPTE ST 2084)", kind: .pq)
        case "ITU_R_2100_HLG": return Transfer(name: "HLG (ARIB STD-B67)", kind: .hlg)
        case "IEC_sRGB": return Transfer(name: "sRGB", kind: .other)
        case "Linear": return Transfer(name: L("mediainfo.color.linear"), kind: .other)
        case "SMPTE_ST_428_1": return Transfer(name: "SMPTE ST 428", kind: .other)
        case "SMPTE_240M_1995": return Transfer(name: "SMPTE 240M", kind: .other)
        default: return Transfer(name: value, kind: .other)
        }
    }

    static func matrix(coreMedia value: String) -> String? {
        switch value {
        case "ITU_R_709_2": return "BT.709"
        case "ITU_R_601_4": return "BT.601"
        case "ITU_R_2020": return "BT.2020 NCL"
        case "SMPTE_240M_1995": return "SMPTE 240M"
        default: return value
        }
    }

    /// Строка «HDR»: что за HDR в файле. Обычная картинка (SDR) строки не получает.
    static func hdr(transfer: TransferKind?, dolbyVision: DolbyVision?) -> String? {
        if let dv = dolbyVision {
            let base = "Dolby Vision \(dv.profile)"
            switch dv.compatibility {
            case 1: return base + ", " + L("mediainfo.hdr.compatible.hdr10")
            case 2: return base + ", " + L("mediainfo.hdr.compatible.sdr")
            case 4: return base + ", " + L("mediainfo.hdr.compatible.hlg")
            default: return base
            }
        }
        switch transfer {
        case .pq: return "HDR10"
        case .hlg: return "HLG"
        default: return nil
        }
    }

    // MARK: - Имена кодеков

    static func videoCodec(fourCC: String) -> String {
        switch fourCC {
        case "avc1", "avc3": return "AVC (H.264)"
        case "hvc1", "hev1": return "HEVC (H.265)"
        case "dvh1", "dvhe": return "HEVC (H.265), Dolby Vision"
        case "dva1", "dvav": return "AVC (H.264), Dolby Vision"
        case "av01": return "AV1"
        case "dav1": return "AV1, Dolby Vision"
        case "vp09": return "VP9"
        case "vp08": return "VP8"
        case "apch": return "Apple ProRes 422 HQ"
        case "apcn": return "Apple ProRes 422"
        case "apcs": return "Apple ProRes 422 LT"
        case "apco": return "Apple ProRes 422 Proxy"
        case "ap4h": return "Apple ProRes 4444"
        case "ap4x": return "Apple ProRes 4444 XQ"
        case "aprn": return "Apple ProRes RAW"
        case "aprh": return "Apple ProRes RAW HQ"
        case "jpeg", "mjpa", "mjpb", "AVDJ", "dmb1": return "Motion JPEG"
        case "mjp2": return "Motion JPEG 2000"
        case "mp4v": return "MPEG-4 Visual"
        case "mp1v": return "MPEG-1 Video"
        case "mp2v", "xdv1", "xdv2", "xdv3", "xdv4", "xdv5", "xdvc", "xd51", "xd54", "xd55", "xd59", "xd5a",
             "xd5b", "xd5c", "xd5d", "xd5e", "xd5f", "mx3p", "mx4p", "mx5p", "mx3n", "mx4n", "mx5n":
            return "MPEG-2 Video"
        case "h263", "s263": return "H.263"
        case "dvc ", "dvcp", "dvpp", "dv5n", "dv5p", "dvh5", "dvh6", "dvhq", "dvhp": return "DV"
        case "png ": return "PNG"
        case "rle ": return "Apple Animation"
        case "raw ": return L("mediainfo.codec.rawRGB")
        case "2vuy", "yuv2", "v210", "v216", "v410", "yuvs": return L("mediainfo.codec.rawYUV")
        case "cvid": return "Cinepak"
        case "SVQ1": return "Sorenson Video"
        case "SVQ3": return "Sorenson Video 3"
        case "hap1", "hap5", "hapy", "hapm", "hapa": return "HAP"
        default: return fourCC.trimmingCharacters(in: .whitespaces)
        }
    }

    static func audioCodec(formatID: String) -> String {
        switch formatID {
        case "aac ": return "AAC LC"
        case "aach": return "HE-AAC"
        case "aacp": return "HE-AAC v2"
        case "aacl": return "AAC LD"
        case "aace": return "AAC ELD"
        case "aacf": return "AAC ELD SBR"
        case "aacg": return "AAC ELD v2"
        case "usac", "xhe ": return "xHE-AAC"
        case ".mp3": return "MP3"
        case ".mp2": return "MPEG Audio Layer 2"
        case ".mp1": return "MPEG Audio Layer 1"
        case "alac": return "ALAC (Apple Lossless)"
        case "ac-3": return "AC-3 (Dolby Digital)"
        case "ec-3": return "E-AC-3 (Dolby Digital Plus)"
        case "ac-4": return "AC-4"
        case "opus": return "Opus"
        case "flac", "fLaC": return "FLAC"
        case "lpcm", "sowt", "twos", "in24", "in32", "fl32", "fl64", "raw ": return "PCM"
        case "ulaw": return "μ-law"
        case "alaw": return "A-law"
        case "ima4": return "IMA ADPCM"
        case "samr": return "AMR-NB"
        case "sawb": return "AMR-WB"
        case "dtsc": return "DTS"
        case "dtsh": return "DTS-HD"
        case "dtsl": return "DTS-HD Master Audio"
        case "dtse": return "DTS Express"
        case "mlpa": return "Dolby TrueHD"
        case "apac": return "APAC (Apple Positional Audio)"
        case "QDM2": return "QDesign Music 2"
        case "Qclp": return "QCELP"
        default: return formatID.trimmingCharacters(in: .whitespaces)
        }
    }

    static func textCodec(fourCC: String) -> String {
        switch fourCC {
        case "tx3g": return "Timed Text (tx3g)"
        case "wvtt": return "WebVTT"
        case "c608": return "CEA-608"
        case "c708": return "CEA-708"
        case "text": return "QuickTime Text"
        case "stpp": return "TTML"
        case "sbtt": return "Timed Text"
        default: return fourCC.trimmingCharacters(in: .whitespaces)
        }
    }

    /// CodecID дорожки Matroska (matroska.org/technical/codec_specs).
    static func matroskaCodec(_ id: String) -> String {
        let exact: [String: String] = [
            "V_MPEG4/ISO/AVC": "AVC (H.264)", "V_MPEGH/ISO/HEVC": "HEVC (H.265)",
            "V_MPEGI/ISO/VVC": "VVC (H.266)",
            "V_AV1": "AV1", "V_VP9": "VP9", "V_VP8": "VP8", "V_MPEG2": "MPEG-2 Video",
            "V_MPEG1": "MPEG-1 Video", "V_MPEG4/ISO/ASP": "MPEG-4 Visual", "V_MPEG4/ISO/SP": "MPEG-4 Visual",
            "V_MPEG4/ISO/AP": "MPEG-4 Visual", "V_MPEG4/MS/V3": "MS MPEG-4 v3", "V_THEORA": "Theora",
            "V_PRORES": "Apple ProRes", "V_FFV1": "FFV1", "V_UNCOMPRESSED": L("mediainfo.codec.rawYUV"),
            "V_MJPEG": "Motion JPEG", "V_REAL/RV40": "RealVideo 4", "V_REAL/RV30": "RealVideo 3",
            "A_AC3": "AC-3 (Dolby Digital)", "A_EAC3": "E-AC-3 (Dolby Digital Plus)", "A_AC4": "AC-4",
            "A_DTS": "DTS", "A_DTS/EXPRESS": "DTS Express", "A_DTS/LOSSLESS": "DTS-HD Master Audio",
            "A_TRUEHD": "Dolby TrueHD", "A_MLP": "MLP", "A_OPUS": "Opus", "A_VORBIS": "Vorbis",
            "A_FLAC": "FLAC", "A_MPEG/L3": "MP3", "A_MPEG/L2": "MPEG Audio Layer 2",
            "A_MPEG/L1": "MPEG Audio Layer 1", "A_PCM/INT/LIT": "PCM", "A_PCM/INT/BIG": "PCM",
            "A_PCM/FLOAT/IEEE": "PCM", "A_ALAC": "ALAC (Apple Lossless)", "A_WAVPACK4": "WavPack",
            "A_TTA1": "TTA", "A_MS/ACM": "ACM", "A_QUICKTIME": "QuickTime Audio",
            "A_AAC/MPEG4/LC": "AAC LC", "A_AAC/MPEG2/LC": "AAC LC", "A_AAC/MPEG4/MAIN": "AAC Main",
            "A_AAC/MPEG2/MAIN": "AAC Main", "A_AAC/MPEG4/LC/SBR": "HE-AAC", "A_AAC/MPEG2/LC/SBR": "HE-AAC",
            "A_AAC/MPEG4/LTP": "AAC LTP", "A_AAC/MPEG4/SSR": "AAC SSR", "A_AAC": "AAC",
            "S_TEXT/UTF8": "SubRip (SRT)", "S_TEXT/ASCII": "SubRip (SRT)", "S_TEXT/ASS": "ASS",
            "S_TEXT/SSA": "SSA", "S_ASS": "ASS", "S_SSA": "SSA", "S_TEXT/WEBVTT": "WebVTT",
            "S_TEXT/USF": "USF", "S_HDMV/PGS": "PGS (Blu-ray)", "S_HDMV/TEXTST": "TextST (Blu-ray)",
            "S_VOBSUB": "VobSub (DVD)", "S_DVBSUB": "DVB", "S_KATE": "Kate", "S_ARIBSUB": "ARIB",
            "D_WEBVTT/SUBTITLES": "WebVTT",
        ]
        if let name = exact[id] { return name }
        if id.hasPrefix("V_MS/VFW/") { return "Video for Windows" }
        return id
    }

    // MARK: - Место

    /// ISO 6709 в метках видео: «+55.7558+037.6173+150.000/» — широта, долгота, высота.
    static func coordinate(iso6709: String) -> CLLocationCoordinate2D? {
        let pattern = #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: iso6709, range: NSRange(iso6709.startIndex..., in: iso6709)),
              let latRange = Range(match.range(at: 1), in: iso6709),
              let lonRange = Range(match.range(at: 2), in: iso6709),
              let lat = Double(iso6709[latRange]), let lon = Double(iso6709[lonRange]),
              abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    // MARK: - Четыре буквы

    static func fourCC(_ code: UInt32) -> String {
        let bytes = [UInt8(code >> 24 & 0xff), UInt8(code >> 16 & 0xff), UInt8(code >> 8 & 0xff), UInt8(code & 0xff)]
        return String(bytes: bytes, encoding: .macOSRoman) ?? String(format: "%08x", code)
    }
}
