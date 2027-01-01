import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Turning a pile of pictures into another pile: another format, another size, or both.
///
/// The arithmetic and the naming are separated from the writing on purpose. What size a picture
/// becomes and what it is called are the two things that go wrong quietly — a batch that
/// overwrites an original or stretches a photograph to twice its size is noticed far too late —
/// so both are decided by the pure functions below and checked without touching a disk.
enum ImageConversionService {

    // MARK: - What to make

    enum Format: String, CaseIterable, Codable {
        case jpeg, png, heic, tiff
        /// Leave the format alone — only the size changes.
        case same

        var utType: UTType? {
            switch self {
            case .jpeg: return .jpeg
            case .png:  return .png
            case .heic: return UTType("public.heic")
            case .tiff: return .tiff
            case .same: return nil
            }
        }

        var fileExtension: String? {
            switch self {
            case .jpeg: return "jpg"
            case .png:  return "png"
            case .heic: return "heic"
            case .tiff: return "tiff"
            case .same: return nil
            }
        }

        /// Does the quality setting mean anything for this format? PNG and TIFF are lossless —
        /// a quality slider over them promises something it cannot do.
        var usesQuality: Bool { self == .jpeg || self == .heic }

        var localizedName: String { L("convert.format.\(rawValue)") }
    }

    /// How the size is decided.
    enum Resize: String, CaseIterable, Codable {
        case none
        /// Fit inside a box of the given side, keeping the proportions.
        case fit
        /// A share of the original, in per cent.
        case percent
        /// Exactly this wide and this high; one of the two may be left to the proportions.
        case exact

        var localizedName: String { L("convert.resize.\(rawValue)") }
    }

    /// What to do when the exact size has other proportions than the picture.
    enum Mismatch: String, CaseIterable, Codable {
        /// Fill the size and cut what sticks out, evenly from both sides.
        case crop
        /// Show the whole picture and fill the rest with a margin.
        case pad
        case stretch

        var localizedName: String { L("convert.mismatch.\(rawValue)") }
    }

    /// How many colours the result may hold.
    enum Depth: String, CaseIterable, Codable {
        /// Whatever the original had, as far as the format can hold it.
        case same
        case sixteen, eight
        /// A palette of 256 colours of the picture's own — a PNG several times smaller.
        case palette
        case gray

        var localizedName: String { L("convert.depth.\(rawValue)") }

        /// What the format can actually hold. A choice it would quietly drop is not offered.
        /// `sourceTypes` matter only when the format is left alone: a pile of PNGs and JPEGs is
        /// offered what both of them hold.
        static func available(for format: Format, sourceTypes: Set<String>) -> [Depth] {
            let types = format.utType.map { [$0.identifier] } ?? sourceTypes
            guard !types.isEmpty else { return [.same] }
            return allCases.filter { depth in types.allSatisfy { held(by: $0).contains(depth) } }
        }

        private static func held(by type: String) -> [Depth] {
            switch type {
            case UTType.png.identifier:  return allCases
            case UTType.tiff.identifier: return [.same, .sixteen, .eight, .gray]
            case UTType.heic.identifier: return [.same, .eight, .gray]
            case UTType.jpeg.identifier: return [.same, .gray]
            default: return [.same]
            }
        }
    }

    /// Where the results go.
    enum Destination: String, CaseIterable, Codable {
        /// Beside the original, with a suffix in the name.
        case beside
        /// Into a subfolder of the original's folder.
        case subfolder
        /// Into the folder the other panel shows.
        case otherPanel
        /// Into a folder chosen by hand.
        case folder
        /// Over the original. Only offered when something actually changes.
        case replace

        var localizedName: String { L("convert.where.\(rawValue)") }
    }

    /// Turning and mirroring the whole pile at once — what the viewer's buttons do to one picture.
    enum Turn: String, CaseIterable, Equatable {
        case none, right, left, half, mirror, upsideDown

        var localizedName: String { L("convert.turn.\(rawValue)") }

        /// Width and height trade places.
        var swapsSides: Bool { self == .right || self == .left }

        /// The same turn, said the way a photograph's own orientation tag says it.
        var orientation: CGImagePropertyOrientation {
            switch self {
            case .none: return .up
            case .right: return .right
            case .left: return .left
            case .half: return .down
            case .mirror: return .upMirrored
            case .upsideDown: return .downMirrored
            }
        }
    }

    struct Options: Equatable {
        var format: Format = .jpeg
        /// 0…1 for the lossy formats.
        var quality: Double = 0.85
        var resize: Resize = .none
        var turn: Turn = .none
        /// The longest side, for `.fit`.
        var side: Int = 2000
        /// The share, for `.percent`.
        var percent: Int = 50
        /// For `.exact`; zero means "by the proportions".
        var width: Int = 0
        var height: Int = 0
        var mismatch: Mismatch = .crop
        /// Dots per inch written into the file; zero keeps the original's. The pixels stay.
        var dpi: Int = 0
        var depth: Depth = .same
        /// Never make a picture bigger than it was: blowing a photograph up adds nothing that
        /// was not there and costs a great deal of disk.
        var allowsUpscale = false
        var destination: Destination = .beside
        var suffix: String = ""
        var subfolderName: String = ""
        /// For `.folder`.
        var folder: String = ""
        /// For `.otherPanel` — where it stands now; nil when it shows no folder of this Mac.
        var otherPanelFolder: String?
        /// Keep the camera, the date and the place. Off means the copy carries nothing —
        /// which is what a picture bound for a website usually wants.
        var keepsMetadata = true
    }

    /// One line of the plan: what will be made out of what.
    struct Step: Equatable, Identifiable {
        var id: String { source }
        let source: String
        let target: String
        /// Nil when the size is left alone.
        let newSize: CGSize?
        let originalSize: CGSize?
        /// The pictures after the first that a copy in the same format carries too — the pages
        /// of a scan. The rule for the size is applied to each of them on its own.
        var laterSizes: [CGSize] = []
    }

    // MARK: - The arithmetic

    /// The size a picture becomes. Nil means "leave it as it is" — including the case where the
    /// rule would only make it bigger and upscaling is not allowed.
    static func newSize(for size: CGSize, options: Options) -> CGSize? {
        guard size.width > 0, size.height > 0 else { return nil }
        switch options.resize {
        case .none:
            return nil
        case .fit:
            let side = CGFloat(max(1, options.side))
            let longest = max(size.width, size.height)
            let scale = side / longest
            if scale >= 1, !options.allowsUpscale { return nil }
            return rounded(size, by: scale)
        case .exact:
            // What is typed is the finished picture; the plan's size is the one before the turn.
            let typed = options.turn.swapsSides
                ? CGSize(width: options.height, height: options.width)
                : CGSize(width: options.width, height: options.height)
            guard typed.width > 0 || typed.height > 0 else { return nil }
            var wanted = typed
            if typed.width <= 0 { wanted.width = size.width * typed.height / size.height }
            if typed.height <= 0 { wanted.height = size.height * typed.width / size.width }
            wanted = CGSize(width: min(largestSide, max(1, wanted.width.rounded())),
                            height: min(largestSide, max(1, wanted.height.rounded())))
            return wanted == size ? nil : wanted
        case .percent:
            let scale = CGFloat(max(1, options.percent)) / 100
            if scale >= 1, !options.allowsUpscale { return nil }
            return rounded(size, by: scale)
        }
    }

    /// A slip of the finger ("19200000") must not ask the Mac for a picture it cannot hold.
    static let largestSide: CGFloat = 30_000

    /// At least one pixel each way: a picture that rounds to zero is not a picture.
    private static func rounded(_ size: CGSize, by scale: CGFloat) -> CGSize {
        CGSize(width: max(1, (size.width * scale).rounded()),
               height: max(1, (size.height * scale).rounded()))
    }

    // MARK: - The naming

    /// Where one picture's result goes.
    ///
    /// `taken` holds the targets already claimed by earlier files of the same batch: two source
    /// files can easily want the same name (photo.png and photo.jpg both becoming photo.jpg),
    /// and the second must not silently eat the first.
    static func target(for path: String, options: Options,
                       taken: Set<String> = [], fileExists: (String) -> Bool = {
                           FileManager.default.fileExists(atPath: $0)
                       }) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let ext = options.format.fileExtension ?? (path as NSString).pathExtension

        var directory = folder
        var name = stem
        switch options.destination {
        case .replace:
            // "jpeg" and "jpg" are one format: that is the original itself, not a second file.
            let own = UTType(filenameExtension: (path as NSString).pathExtension)
            if options.format == .same || (own != nil && own == options.format.utType) { return path }
        case .subfolder:
            let sub = options.subfolderName.trimmingCharacters(in: .whitespaces)
            directory = (folder as NSString)
                .appendingPathComponent(sub.isEmpty ? L("convert.subfolder.default") : sub)
        case .otherPanel:
            directory = options.otherPanelFolder ?? folder
        case .folder:
            if !options.folder.isEmpty { directory = options.folder }
        case .beside:
            let suffix = options.suffix.trimmingCharacters(in: .whitespaces)
            name = stem + (suffix.isEmpty ? L("convert.suffix.default") : suffix)
        }

        var candidate = (directory as NSString).appendingPathComponent("\(name).\(ext)")
        // Never over something that is already there — the original included — and never over
        // another result of the same batch.
        var index = 2
        while candidate == path || taken.contains(claim(candidate)) || fileExists(candidate) {
            candidate = (directory as NSString).appendingPathComponent("\(name) \(index).\(ext)")
            index += 1
        }
        return candidate
    }

    /// Mac's disks do not tell "Фото.jpg" from "фото.jpg", and neither may the batch.
    private static func claim(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// The whole plan, in the order the files were given.
    static func plan(paths: [String], options: Options,
                     sizeOf: (String) -> CGSize? = { pixelSize(of: $0) },
                     laterSizesOf: (String) -> [CGSize] = { laterSizes(of: $0) },
                     fileExists: (String) -> Bool = {
                         FileManager.default.fileExists(atPath: $0)
                     }) -> [Step] {
        var taken: Set<String> = []
        var steps: [Step] = []
        for path in paths {
            let target = target(for: path, options: options, taken: taken, fileExists: fileExists)
            taken.insert(claim(target))
            let original = sizeOf(path)
            steps.append(Step(source: path, target: target,
                              newSize: original.flatMap { newSize(for: $0, options: options) },
                              originalSize: original, laterSizes: laterSizesOf(path)))
        }
        return steps
    }

    /// The picture's size in pixels as it LOOKS — a photograph taken sideways has its sides
    /// swapped — read from the file's header without decoding it.
    static func pixelSize(of path: String) -> CGSize? {
        CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { pixelSize(of: $0, at: 0) }
    }

    /// The sizes of the pictures after the first, for a file whose copy keeps them all.
    static func laterSizes(of path: String) -> [CGSize] {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?, severalPictures.contains(type) else { return [] }
        return (1..<max(1, CGImageSourceGetCount(source))).compactMap { pixelSize(of: source, at: $0) }
    }

    private static func pixelSize(of source: CGImageSource, at index: Int) -> CGSize? {
        guard let raw = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = raw[kCGImagePropertyPixelWidth] as? Int,
              let height = raw[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let turned = (raw[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    /// What the file really is, whatever its name says.
    static func type(of path: String) -> String? {
        CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)
            .flatMap(CGImageSourceGetType) as String?
    }

    /// Where the picture lies inside the new size.
    static func placement(of size: CGSize, in frame: CGSize, _ mismatch: Mismatch) -> CGRect {
        let across = frame.width / size.width, down = frame.height / size.height
        let scale: CGFloat
        switch mismatch {
        case .stretch: return CGRect(origin: .zero, size: frame)
        case .crop: scale = max(across, down)
        case .pad: scale = min(across, down)
        }
        // Whole pixels: a margin that starts half-way through one leaves a blurred edge.
        let width = max(1, (size.width * scale).rounded()), height = max(1, (size.height * scale).rounded())
        return CGRect(x: ((frame.width - width) / 2).rounded(.down),
                      y: ((frame.height - height) / 2).rounded(.down), width: width, height: height)
    }
}

// MARK: - The writing

extension ImageConversionService {

    enum ConversionError: LocalizedError {
        case unreadable(String)
        case unwritable(String)
        case severalPictures(String)
        case cannotWrite(String)
        case tooLarge(String)
        case losesColours(String)
        case nothingToDo

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return String(format: L("convert.error.unreadable"), name)
            case .unwritable(let name): return String(format: L("convert.error.unwritable"), name)
            case .severalPictures(let name): return String(format: L("convert.error.several"), name)
            case .cannotWrite(let name): return String(format: L("convert.error.cannotWrite"), name)
            case .tooLarge(let name): return String(format: L("convert.error.tooLarge"), name)
            case .losesColours(let name): return String(format: L("convert.error.losesColours"), name)
            case .nothingToDo: return L("convert.error.nothing")
            }
        }
    }

    /// Formats that hold several pictures — pages, frames of an animation — and are written back
    /// with all of them.
    static let severalPictures: Set<String> = [
        UTType.tiff.identifier, UTType.gif.identifier, UTType.png.identifier, "public.heic", "public.heics",
    ]

    /// How many pictures of the file go into the result. Another format takes the first one; the
    /// same format takes them all, or a scan would lose its pages and an animation its frames.
    private static func pictureCount(_ source: CGImageSource, from sourceType: String?, to type: String,
                                     step: Step) throws -> Int {
        let count = CGImageSourceGetCount(source)
        // What a JPEG carries besides the photograph are its own small previews.
        guard count > 1, sourceType != UTType.jpeg.identifier else { return 1 }
        if type == sourceType, severalPictures.contains(type) { return count }
        // The sizes of an icon, say: one rule for all of them would ruin it, and the first one
        // alone must not take the place of the whole file. Nor may it when the name only SAYS
        // the format is the same: an animation called "мем.png" is still an animation.
        if step.target == step.source {
            throw ConversionError.severalPictures((step.source as NSString).lastPathComponent)
        }
        return 1
    }

    /// Make one file. Answers the path actually written.
    ///
    /// ImageIO keeps every picture of the file in memory until the file is finished — writing
    /// them out one at a time does not help — so a file that would not fit into `memoryLimit`
    /// is refused before anything is read, and the work can be called off between two pages.
    @discardableResult
    static func convert(_ step: Step, options: Options,
                        memoryLimit: UInt64 = ProcessInfo.processInfo.physicalMemory,
                        isCancelled: () -> Bool = { false },
                        pageDone: (_ done: Int, _ of: Int) -> Void = { _, _ in }) throws -> String {
        let name = (step.source as NSString).lastPathComponent
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: step.source) as CFURL, nil) else {
            throw ConversionError.unreadable(name)
        }
        let sourceType = CGImageSourceGetType(source) as String?
        let type = options.format.utType?.identifier ?? sourceType ?? UTType.jpeg.identifier
        // A WebP, say: read, but never written. Better said so than "could not be written".
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(type) else {
            throw ConversionError.cannotWrite(name)
        }
        let count = try pictureCount(source, from: sourceType, to: type, step: step)
        let offered = Depth.available(for: options.format, sourceTypes: Set([sourceType].compactMap { $0 }))
        let first = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]

        let sizes = (0..<count).map { index -> CGSize in
            let original = index == 0 ? step.originalSize ?? pixelSize(of: source, at: 0) : pixelSize(of: source, at: index)
            let made = index == 0 ? step.newSize : original.flatMap { newSize(for: $0, options: options) }
            return made ?? original ?? .zero
        }
        // An animated PNG never says of itself that it has a palette; its header does.
        let isIndexed = first[kCGImagePropertyIsIndexed] as? Bool == true
            || (count > 1 && sourceType == UTType.png.identifier && pngColourType(step.source) == 3)
        // A PNG has one palette for all its frames, so they are given it together, once they
        // are all drawn — which takes frames of one size.
        let sharesPalette = count > 1 && type == UTType.png.identifier && Set(sizes).count == 1
            && wantsPalette(isIndexed: isIndexed, options: options, offered: offered)
        // ImageIO holds every page until the file is closed. A grey page is a byte a point, not
        // four; frames waiting for their common palette are held three times over and more.
        let needed = sizes.enumerated().reduce(0.0) { sum, page in
            let info = page.offset == 0 ? first
                : CGImageSourceCopyPropertiesAtIndex(source, page.offset, nil) as? [CFString: Any] ?? [:]
            return sum + Double(page.element.width) * Double(page.element.height) * bytesPerPoint(info, options: options)
        } * (sharesPalette ? 3.5 : 1)
        guard needed <= Double(memoryLimit) else { throw ConversionError.tooLarge(name) }

        let folder = (step.target as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: folder) {
            try FileManager.default.createDirectory(atPath: folder,
                                                    withIntermediateDirectories: true)
        }

        // Written beside the target and moved into place, so a picture is never half-written —
        // which matters most when the target IS the original.
        let temporary = (folder as NSString)
            .appendingPathComponent(".fcxl-convert-\(UUID().uuidString)")
        guard let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: temporary) as CFURL, type as CFString, count, nil) else {
            throw ConversionError.unwritable(name)
        }
        var isInPlace = false
        defer {
            if !isInPlace {
                // ImageIO writes under a name of its own made out of ours, and leaves that file
                // behind when the work is dropped half-way.
                let own = (temporary as NSString).lastPathComponent
                for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
                where name == own || name.hasPrefix("." + own) {
                    try? FileManager.default.removeItem(atPath: (folder as NSString).appendingPathComponent(name))
                }
            }
        }

        if count > 1, let whole = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] {
            CGImageDestinationSetProperties(destination, repeats(of: whole) as CFDictionary)
        }
        var waiting: [(image: CGImage, properties: [CFString: Any], notes: CGImageMetadata?)] = []
        var alphas: [UInt8] = []
        // Drawn anew, a picture can come out poorer than it was: there is no canvas for CMYK, for
        // floating point, for deep grey with transparency. Asked for by name, that is a choice;
        // "as in the original" over the original itself, it is a loss nobody agreed to.
        let guardsColours = step.target == step.source && options.depth == .same && type == sourceType
        var isPoorer = false
        for index in 0..<count {
            if isCancelled() { throw CocoaError(.userCancelled) }
            let isMade = autoreleasepool { () -> Bool in
                guard let page = page(index, of: source, to: type, isAlone: count == 1, sharesPalette: sharesPalette,
                                      step: step, options: options, offered: offered) else { return false }
                if guardsColours, losesColours(page.image, of: source, at: index) {
                    isPoorer = true
                    return true
                }
                // What the picture is FOR — a wallpaper's timetable — goes with every picture
                // of a whole copy, the way the speed of an animation does.
                let notes = count > 1 ? purpose(of: source, at: index) : nil
                if sharesPalette {
                    waiting.append((page.image, page.properties, notes))
                } else {
                    add(page.image, page.properties, notes, to: destination)
                    alphas = page.alphas
                }
                return true
            }
            guard isMade else { throw ConversionError.unreadable(name) }
            if isPoorer { throw ConversionError.losesColours(name) }
            pageDone(index + 1, count)
        }
        if sharesPalette {
            guard let reduced = onePalette(waiting.map(\.image)) else { throw ConversionError.unwritable(name) }
            for (frame, page) in zip(reduced.frames, waiting) {
                add(frame, page.properties, page.notes, to: destination)
            }
            alphas = reduced.alphas
            waiting = []
        }
        if isCancelled() { throw CocoaError(.userCancelled) }
        guard CGImageDestinationFinalize(destination) else { throw ConversionError.unwritable(name) }
        if count > 1, CGImageSourceCreateWithURL(URL(fileURLWithPath: temporary) as CFURL, nil)
            .map(CGImageSourceGetCount) != count {
            // The original is about to be replaced: a file short of pages must not do it.
            throw ConversionError.unwritable(name)
        }
        if !alphas.isEmpty {
            // Without this the see-through parts would turn black, so no file is better.
            let url = URL(fileURLWithPath: temporary)
            guard let whole = (try? Data(contentsOf: url)).flatMap({
                ImagePalette.addingTransparency(alphas, toPNG: $0)
            }), (try? whole.write(to: url)) != nil else {
                throw ConversionError.unwritable(name)
            }
        }

        if FileManager.default.fileExists(atPath: step.target) {
            _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: step.target),
                                                      withItemAt: URL(fileURLWithPath: temporary))
        } else {
            try FileManager.default.moveItem(atPath: temporary, toPath: step.target)
        }
        isInPlace = true
        return step.target
    }

    /// How many bytes one point of a finished page takes while ImageIO holds it.
    static func bytesPerPoint(_ info: [CFString: Any], options: Options) -> Double {
        let depth = info[kCGImagePropertyDepth] as? Int ?? 8
        let isDeep = options.depth == .sixteen || ((options.depth == .same || options.depth == .gray) && depth > 8)
        let isGray = options.depth == .gray || (options.depth == .same
            && info[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelGray as String)
        let channels: Double = !isGray ? 4 : info[kCGImagePropertyHasAlpha] as? Bool == true ? 2 : 1
        return channels * (isDeep ? 2 : 1)
    }

    /// The colour type in a PNG's header: 3 is a palette. Nil when the file is not a PNG.
    static func pngColourType(_ path: String) -> UInt8? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 26), head.count == 26,
              head.prefix(8).elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { return nil }
        return head[head.startIndex + 25]
    }

    /// Has the picture, drawn anew, lost what the original held — its depth, its floating point,
    /// its CMYK? A palette is not "shallower": its depth is counted in colours, not in bits.
    static func losesColours(_ image: CGImage, of source: CGImageSource, at index: Int) -> Bool {
        let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        if info[kCGImagePropertyIsFloat] as? Bool == true, !image.bitmapInfo.contains(.floatComponents) { return true }
        if image.colorSpace?.model != .indexed, let depth = info[kCGImagePropertyDepth] as? Int,
           depth > image.bitsPerComponent { return true }
        let model = info[kCGImagePropertyColorModel] as? String
        if model == kCGImagePropertyColorModelCMYK as String { return image.colorSpace?.model != .cmyk }
        if model == kCGImagePropertyColorModelLab as String { return image.colorSpace?.model != .lab }
        return false
    }

    /// How the file is laid out inside is decided anew. The original's tiles describe another
    /// picture — an animated HEIC is not written at all with them — and a compressed scan
    /// must not come back uncompressed, many times its size.
    static func setLayout(_ properties: inout [CFString: Any], from info: [CFString: Any], type: String,
                          image: CGImage) {
        var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        tiff.removeValue(forKey: kCGImagePropertyTIFFTileWidth)
        tiff.removeValue(forKey: kCGImagePropertyTIFFTileLength)
        tiff.removeValue(forKey: kCGImagePropertyTIFFCompression)
        let old = (info[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFCompression] as? Int
        if type == UTType.tiff.identifier, let old, old > 1 {
            // ImageIO writes these four; a fax's own packing it only reads, so that one becomes
            // the lossless kind. A JPEG inside holds eight bits and no more.
            // — and only in RGB or grey: a CMYK page asked for it gets no packing at all.
            let model = image.colorSpace?.model
            let written = [5, 8, 32773].contains(old)
                || (old == 7 && image.bitsPerComponent == 8 && (model == .rgb || model == .monochrome))
            tiff[kCGImagePropertyTIFFCompression] = written ? old : 8
        }
        if tiff.isEmpty {
            properties.removeValue(forKey: kCGImagePropertyTIFFDictionary)
        } else {
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
    }

    /// Does this plan actually change anything? A batch that converts JPEGs to JPEGs at full
    /// size and the same quality only rewrites them for nothing.
    static func changesAnything(_ options: Options, steps: [Step]) -> Bool {
        if options.format != .same || options.turn != .none { return true }
        if options.depth != .same || options.dpi > 0 { return true }
        if options.resize != .none, steps.contains(where: { step in
            // A small first page says nothing about the large ones after it.
            step.newSize != nil || step.laterSizes.contains { newSize(for: $0, options: options) != nil }
        }) { return true }
        if !options.keepsMetadata { return true }
        return false
    }
}

// MARK: - The drawing

private extension ImageConversionService {

    /// One picture of the file, made anew: its pixels, the transparency of its palette, its notes.
    /// With `sharesPalette` the colours are left as drawn: the palette comes later, for all at once.
    static func page(_ index: Int, of source: CGImageSource, to type: String, isAlone: Bool, sharesPalette: Bool,
                     step: Step, options: Options, offered: [Depth])
        -> (image: CGImage, alphas: [UInt8], properties: [CFString: Any])? {
        let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        guard let drawn = picture(at: index, from: source, step: step, options: options) else { return nil }
        var image = drawn
        var alphas: [UInt8] = []
        if !sharesPalette {
            var depth = offered.contains(options.depth) ? options.depth : .same
            // Drawing a picture anew always comes out in full colour; "as in the original" has to
            // be put back.
            if depth == .same, drawn.colorSpace?.model == .rgb {
                if info[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelGray as String {
                    depth = .gray
                } else if info[kCGImagePropertyIsIndexed] as? Bool == true, offered.contains(.palette) {
                    depth = .palette
                }
            }
            // Frames of different sizes cannot share a palette, and each one's own is no palette
            // of the file.
            if depth == .palette, !isAlone { depth = .eight }
            guard let made = recoloured(drawn, depth) else { return nil }
            (image, alphas) = made
        }

        // The picture is already the right way up, so the old orientation tag would turn it
        // again — sideways, and this time for good.
        var properties = options.keepsMetadata ? ImageEditor.cleaned(info) : [:]
        // Nor do the original's colours describe the new picture: a note saying "8 bits" makes
        // ImageIO throw half of a 16-bit picture away.
        for key in [kCGImagePropertyDepth, kCGImagePropertyColorModel, kCGImagePropertyHasAlpha,
                    kCGImagePropertyIsIndexed, kCGImagePropertyProfileName] {
            properties.removeValue(forKey: key)
        }
        setLayout(&properties, from: info, type: type, image: image)
        setDensity(&properties, from: info, options: options)
        if !isAlone {
            setDelay(&properties, from: info)
            if type == UTType.gif.identifier {
                // One table for the whole file would leave each frame a share of its colours.
                let kept = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] ?? [:]
                properties[kCGImagePropertyGIFDictionary] =
                    kept.merging([kCGImagePropertyGIFHasGlobalColorMap: false]) { $1 }
            }
        }
        if options.format.usesQuality {
            properties[kCGImageDestinationLossyCompressionQuality] =
                max(0.1, min(1, options.quality))
        }
        return (image, alphas, properties)
    }

    /// Would the result be a picture of 256 colours?
    static func wantsPalette(isIndexed: Bool, options: Options, offered: [Depth]) -> Bool {
        guard offered.contains(.palette) else { return false }
        return options.depth == .palette || (options.depth == .same && isIndexed)
    }

    /// The frames of one size, given one palette: drawn into a single strip, reduced together
    /// and cut apart again.
    static func onePalette(_ frames: [CGImage]) -> (frames: [CGImage], alphas: [UInt8])? {
        guard let first = frames.first, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = first.width, height = first.height, clear = frames.contains { $0.hasAlphaChannel }
        guard frames.allSatisfy({ $0.width == width && $0.height == height }),
              let strip = CGContext(
                data: nil, width: width, height: height * frames.count, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast
                                                 : CGImageAlphaInfo.noneSkipLast).rawValue) else { return nil }
        for (index, frame) in frames.enumerated() {
            // A canvas counts from the bottom, a picture from the top.
            strip.draw(frame, in: CGRect(x: 0, y: (frames.count - 1 - index) * height, width: width, height: height))
        }
        guard let whole = strip.makeImage(), let reduced = ImagePalette.reduce(whole) else { return nil }
        let cut = frames.indices.compactMap {
            reduced.image.cropping(to: CGRect(x: 0, y: $0 * height, width: width, height: height))
        }
        return cut.count == frames.count ? (cut, reduced.alphas) : nil
    }

    /// The notes that say what a picture is for rather than where it came from: the timetable
    /// of a wallpaper that changes with the time of day.
    static func purpose(of source: CGImageSource, at index: Int) -> CGImageMetadata? {
        guard let all = CGImageSourceCopyMetadataAtIndex(source, index, nil) else { return nil }
        let kept = CGImageMetadataCreateMutable()
        var isFound = false
        CGImageMetadataEnumerateTagsUsingBlock(all, nil, nil) { path, tag in
            guard let prefix = CGImageMetadataTagCopyPrefix(tag), prefix as String == "apple_desktop",
                  let space = CGImageMetadataTagCopyNamespace(tag) else { return true }
            CGImageMetadataRegisterNamespaceForPrefix(kept, space, prefix, nil)
            isFound = CGImageMetadataSetTagWithPath(kept, nil, path, tag) || isFound
            return true
        }
        return isFound ? kept : nil
    }

    static func add(_ image: CGImage, _ properties: [CFString: Any], _ notes: CGImageMetadata?,
                    to destination: CGImageDestination) {
        if let notes {
            CGImageDestinationAddImageAndMetadata(destination, image, notes, properties as CFDictionary)
        } else {
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
    }

    /// Where each animated format keeps how long a frame is shown and how many times it all plays.
    static let animations: [(dictionary: CFString, delay: CFString, exactDelay: CFString, loop: CFString)] = [
        (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFDelayTime,
         kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFLoopCount),
        (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGDelayTime,
         kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGLoopCount),
        (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSDelayTime,
         kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSLoopCount),
    ]

    static func repeats(of whole: [CFString: Any]) -> [CFString: Any] {
        var result: [CFString: Any] = [:]
        for kind in animations {
            if let loop = (whole[kind.dictionary] as? [CFString: Any])?[kind.loop] {
                result[kind.dictionary] = [kind.loop: loop]
            }
        }
        return result
    }

    /// The speed belongs to the animation itself, so it stays in a copy stripped of its notes too.
    static func setDelay(_ properties: inout [CFString: Any], from info: [CFString: Any]) {
        for kind in animations {
            guard let old = info[kind.dictionary] as? [CFString: Any],
                  // ImageIO reports a quick frame as a tenth of a second and keeps the truth beside it.
                  let delay = old[kind.exactDelay] ?? old[kind.delay] else { continue }
            let kept = properties[kind.dictionary] as? [CFString: Any] ?? [:]
            properties[kind.dictionary] = kept.merging([kind.delay: delay, kind.exactDelay: delay]) { $1 }
        }
    }

    /// The picture the right way up, at its new size and turned — but in its own colours.
    static func picture(at index: Int, from source: CGImageSource, step: Step, options: Options) -> CGImage? {
        let orientation = ImageEditor.orientation(of: source, at: index) ?? .up
        var image: CGImage?
        // The plan speaks of the first picture; the pages after it may be of other sizes.
        let original = index == 0 ? step.originalSize : pixelSize(of: source, at: index)
        let newSize = index == 0 ? step.newSize : original.flatMap { newSize(for: $0, options: options) }
        if let wanted = newSize, let size = original, size.width > 0, size.height > 0 {
            // The proportions can only disagree when both sides were typed in.
            let typed = options.resize == .exact && options.width > 0 && options.height > 0
            let place = placement(of: size, in: wanted, typed ? options.mismatch : .stretch)
            let scale = max(place.width / size.width, place.height / size.height)
            if scale < 1 {
                // ImageIO scales while decoding, rather than decoding a hundred megapixels first.
                image = CGImageSourceCreateThumbnailAtIndex(source, index, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize:
                        Int((max(size.width, size.height) * scale - 0.01).rounded(.up)),
                ] as CFDictionary)
            } else {
                image = CGImageSourceCreateImageAtIndex(source, index, nil).flatMap { oriented($0, orientation) }
            }
            let frame = CGRect(origin: .zero, size: wanted)
            if let ready = image,
               place != frame || ready.width != Int(wanted.width) || ready.height != Int(wanted.height) {
                image = redrawn(ready, size: wanted, in: place)
            }
        } else {
            image = CGImageSourceCreateImageAtIndex(source, index, nil).flatMap { oriented($0, orientation) }
        }
        return image.flatMap { oriented($0, options.turn.orientation) }
    }

    /// A canvas that loses nothing of the picture: its own colours, its own depth, and
    /// transparency only where the picture has it.
    static func canvas(_ width: Int, _ height: Int, like image: CGImage, bits: Int? = nil) -> CGContext? {
        let clear = image.hasAlphaChannel
        var spaces = [CGColorSpace(name: CGColorSpace.sRGB)].compactMap { $0 }
        if let own = image.colorSpace, own.supportsOutput,
           own.model == .rgb || (own.model == .monochrome && !clear) { spaces.insert(own, at: 0) }
        for deep in (bits ?? image.bitsPerComponent) > 8 ? [true, false] : [false] {
            for space in spaces {
                let alpha: CGImageAlphaInfo = space.model == .monochrome ? .none
                    : clear ? .premultipliedLast : .noneSkipLast
                let order = deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0
                if let context = CGContext(data: nil, width: width, height: height,
                                           bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0,
                                           space: space, bitmapInfo: alpha.rawValue | order) {
                    context.interpolationQuality = .high
                    return context
                }
            }
        }
        return nil
    }

    /// The margins, if any, are white — or see-through, when the picture itself is.
    static func redrawn(_ image: CGImage, size: CGSize, in place: CGRect, bits: Int? = nil) -> CGImage? {
        guard let context = canvas(Int(size.width), Int(size.height), like: image, bits: bits) else { return nil }
        if !image.hasAlphaChannel {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
        }
        context.draw(image, in: place)
        return context.makeImage()
    }

    /// Stand the picture the way the tag says it should be looked at.
    static func oriented(_ image: CGImage, _ orientation: CGImagePropertyOrientation) -> CGImage? {
        guard orientation != .up else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let turn: CGAffineTransform, swaps: Bool
        switch orientation {
        case .up: return image
        case .upMirrored:    (turn, swaps) = (CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0), false)
        case .down:          (turn, swaps) = (CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h), false)
        case .downMirrored:  (turn, swaps) = (CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h), false)
        case .leftMirrored:  (turn, swaps) = (CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w), true)
        case .right:         (turn, swaps) = (CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w), true)
        case .rightMirrored: (turn, swaps) = (CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0), true)
        case .left:          (turn, swaps) = (CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0), true)
        }
        guard let context = canvas(Int(swaps ? h : w), Int(swaps ? w : h), like: image) else { return nil }
        context.interpolationQuality = .none
        context.concatenate(turn)
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    /// The colours asked for. The second value is the transparency of a palette, which has to
    /// be put into the file separately; empty for everything else.
    static func recoloured(_ image: CGImage, _ depth: Depth) -> (CGImage, [UInt8])? {
        let size = CGSize(width: image.width, height: image.height)
        let whole = CGRect(origin: .zero, size: size)
        let indexed = image.colorSpace?.model == .indexed
        switch depth {
        case .same:
            return (image, [])
        case .sixteen:
            if image.bitsPerComponent == 16, !indexed { return (image, []) }
            return redrawn(image, size: size, in: whole, bits: 16).map { ($0, []) }
        case .eight:
            if image.bitsPerComponent == 8, !indexed { return (image, []) }
            return redrawn(image, size: size, in: whole, bits: 8).map { ($0, []) }
        case .gray:
            return gray(image).map { ($0, []) }
        case .palette:
            return ImagePalette.reduce(image).map { ($0.image, $0.alphas) }
        }
    }

    static func gray(_ image: CGImage) -> CGImage? {
        if image.colorSpace?.model == .monochrome { return image }
        let width = image.width, height = image.height
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let clear = image.hasAlphaChannel
        let deep = image.bitsPerComponent > 8 && !clear
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let shades = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: deep ? 16 : 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue
                    | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)) else { return nil }
        shades.draw(image, in: whole)
        guard clear else { return shades.makeImage() }

        // There is no canvas for grey with transparency, so the two are drawn apart and put
        // together. Over black a shade comes out already multiplied by its own opacity.
        guard let holes = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue),
              let shade = shades.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        holes.draw(image, in: whole)
        guard let opacity = holes.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var both = Data(count: width * height * 2)
        both.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self)
            for y in 0..<height {
                let from = shade + y * shades.bytesPerRow, mask = opacity + y * holes.bytesPerRow
                for x in 0..<width {
                    let a = Int(mask[x]), i = (y * width + x) * 2
                    out[i] = a == 0 ? 0 : UInt8(min(255, (Int(from[x]) * 255 + a / 2) / a))
                    out[i + 1] = mask[x]
                }
            }
        }
        guard let provider = CGDataProvider(data: both as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 16,
                       bytesPerRow: width * 2, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Dots per inch: what was asked for, otherwise the original's own — it says how large to
    /// print the picture, not who took it, so it stays even in a copy stripped of its history.
    static func setDensity(_ properties: inout [CFString: Any], from info: [CFString: Any], options: Options) {
        let typed = options.dpi > 0 ? Double(options.dpi) : nil
        guard let across = typed ?? info[kCGImagePropertyDPIWidth] as? Double, across > 0 else { return }
        let down = typed ?? info[kCGImagePropertyDPIHeight] as? Double ?? across
        properties[kCGImagePropertyDPIWidth] = across
        properties[kCGImagePropertyDPIHeight] = down
        // Every format keeps the number in a place of its own, and ImageIO fills it in only when
        // the file carries no other notes: a JPEG with its shooting information would come out
        // with no density at all.
        func set(_ dictionary: CFString, _ values: [CFString: Any]) {
            let old = properties[dictionary] as? [CFString: Any] ?? [:]
            properties[dictionary] = old.merging(values) { $1 }
        }
        set(kCGImagePropertyTIFFDictionary, [kCGImagePropertyTIFFXResolution: across,
                                             kCGImagePropertyTIFFYResolution: down,
                                             kCGImagePropertyTIFFResolutionUnit: 2])   // inches
        set(kCGImagePropertyJFIFDictionary, [kCGImagePropertyJFIFXDensity: across,
                                             kCGImagePropertyJFIFYDensity: down,
                                             kCGImagePropertyJFIFDensityUnit: 1])      // inches
        set(kCGImagePropertyPNGDictionary, [kCGImagePropertyPNGXPixelsPerMeter: Int((across / 0.0254).rounded()),
                                            kCGImagePropertyPNGYPixelsPerMeter: Int((down / 0.0254).rounded())])
    }
}

// MARK: - The memory

extension ImageConversionService.Options: Codable {
    /// Not here on purpose: the turn, and the other panel's folder, which is wherever that
    /// panel stands at the moment.
    private enum CodingKeys: String, CodingKey {
        case format, quality, resize, side, percent, width, height, mismatch, dpi, depth
        case allowsUpscale, destination, suffix, subfolderName, folder, keepsMetadata
    }

    /// Whatever cannot be read — another build's format, say — stays at its usual value and
    /// does not take the rest down with it.
    init(from decoder: Decoder) throws {
        self.init()
        let box = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) {
            if let stored = try? box.decode(T.self, forKey: key) { value = stored }
        }
        read(.format, &format); read(.quality, &quality); read(.resize, &resize)
        read(.side, &side); read(.percent, &percent); read(.width, &width); read(.height, &height)
        read(.mismatch, &mismatch); read(.dpi, &dpi); read(.depth, &depth)
        read(.allowsUpscale, &allowsUpscale); read(.destination, &destination); read(.suffix, &suffix)
        read(.subfolderName, &subfolderName); read(.folder, &folder); read(.keepsMetadata, &keepsMetadata)
    }
}

/// The last choices of the "Convert the images" window — one memory for Totum and its drawer.
enum ImageConvertMemory {
    static let key = "fcxl.imageConvert"

    static func load(from defaults: UserDefaults = SharedDefaults.host) -> ImageConversionService.Options {
        defaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(ImageConversionService.Options.self, from: $0) }
            ?? ImageConversionService.Options()
    }

    static func save(_ options: ImageConversionService.Options,
                     to defaults: UserDefaults = SharedDefaults.host) {
        var kept = options
        // Remembered, this one would write over the next pile of originals unasked.
        if kept.destination == .replace { kept.destination = .beside }
        guard let data = try? JSONEncoder().encode(kept) else { return }
        defaults.set(data, forKey: key)
    }

    /// What the window opens with: the remembered choices, minus a place that is not there now
    /// — the other panel shows a server, the chosen folder is gone or its disk is unplugged.
    static func opening(otherPanel: String?, from defaults: UserDefaults = SharedDefaults.host,
                        folderExists: (String) -> Bool = { path in
                            var isFolder: ObjCBool = false
                            return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
                                && isFolder.boolValue
                        }) -> ImageConversionService.Options {
        var options = load(from: defaults)
        options.otherPanelFolder = otherPanel
        if options.destination == .otherPanel, otherPanel == nil { options.destination = .beside }
        if options.destination == .folder, !folderExists(options.folder) { options.destination = .beside }
        return options
    }
}
