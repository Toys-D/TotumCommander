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
                              originalSize: original))
        }
        return steps
    }

    /// The picture's size in pixels as it LOOKS — a photograph taken sideways has its sides
    /// swapped — read from the file's header without decoding it.
    static func pixelSize(of path: String) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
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
        case nothingToDo

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return String(format: L("convert.error.unreadable"), name)
            case .unwritable(let name): return String(format: L("convert.error.unwritable"), name)
            case .nothingToDo: return L("convert.error.nothing")
            }
        }
    }

    /// Make one picture. Answers the path actually written.
    @discardableResult
    static func convert(_ step: Step, options: Options) throws -> String {
        let name = (step.source as NSString).lastPathComponent
        guard let source = CGImageSourceCreateWithURL(
            URL(fileURLWithPath: step.source) as CFURL, nil) else {
            throw ConversionError.unreadable(name)
        }
        let sourceType = CGImageSourceGetType(source) as String?
        let type = options.format.utType?.identifier ?? sourceType ?? UTType.jpeg.identifier
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]

        guard let drawn = picture(from: source, step: step, options: options) else {
            throw ConversionError.unreadable(name)
        }
        let offered = Depth.available(for: options.format, sourceTypes: Set([sourceType].compactMap { $0 }))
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
        guard let (image, alphas) = recoloured(drawn, depth) else { throw ConversionError.unreadable(name) }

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
            URL(fileURLWithPath: temporary) as CFURL, type as CFString, 1, nil) else {
            throw ConversionError.unwritable(name)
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
        setDensity(&properties, from: info, options: options)
        if options.format.usesQuality {
            properties[kCGImageDestinationLossyCompressionQuality] =
                max(0.1, min(1, options.quality))
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(atPath: temporary)
            throw ConversionError.unwritable(name)
        }
        if !alphas.isEmpty {
            // Without this the see-through parts would turn black, so no file is better.
            let url = URL(fileURLWithPath: temporary)
            guard let whole = (try? Data(contentsOf: url)).flatMap({
                ImagePalette.addingTransparency(alphas, toPNG: $0)
            }), (try? whole.write(to: url)) != nil else {
                try? FileManager.default.removeItem(atPath: temporary)
                throw ConversionError.unwritable(name)
            }
        }

        if FileManager.default.fileExists(atPath: step.target) {
            _ = try FileManager.default.replaceItemAt(URL(fileURLWithPath: step.target),
                                                      withItemAt: URL(fileURLWithPath: temporary))
        } else {
            try FileManager.default.moveItem(atPath: temporary, toPath: step.target)
        }
        return step.target
    }

    /// Does this plan actually change anything? A batch that converts JPEGs to JPEGs at full
    /// size and the same quality only rewrites them for nothing.
    static func changesAnything(_ options: Options, steps: [Step]) -> Bool {
        if options.format != .same || options.turn != .none { return true }
        if options.depth != .same || options.dpi > 0 { return true }
        if options.resize != .none, steps.contains(where: { $0.newSize != nil }) { return true }
        if !options.keepsMetadata { return true }
        return false
    }
}

// MARK: - The drawing

private extension ImageConversionService {

    /// The picture the right way up, at its new size and turned — but in its own colours.
    static func picture(from source: CGImageSource, step: Step, options: Options) -> CGImage? {
        let orientation = ImageEditor.orientation(of: source) ?? .up
        var image: CGImage?
        if let wanted = step.newSize, let size = step.originalSize, size.width > 0, size.height > 0 {
            // The proportions can only disagree when both sides were typed in.
            let typed = options.resize == .exact && options.width > 0 && options.height > 0
            let place = placement(of: size, in: wanted, typed ? options.mismatch : .stretch)
            let scale = max(place.width / size.width, place.height / size.height)
            if scale < 1 {
                // ImageIO scales while decoding, rather than decoding a hundred megapixels first.
                image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize:
                        Int((max(size.width, size.height) * scale - 0.01).rounded(.up)),
                ] as CFDictionary)
            } else {
                image = CGImageSourceCreateImageAtIndex(source, 0, nil).flatMap { oriented($0, orientation) }
            }
            let frame = CGRect(origin: .zero, size: wanted)
            if let ready = image,
               place != frame || ready.width != Int(wanted.width) || ready.height != Int(wanted.height) {
                image = redrawn(ready, size: wanted, in: place)
            }
        } else {
            image = CGImageSourceCreateImageAtIndex(source, 0, nil).flatMap { oriented($0, orientation) }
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
