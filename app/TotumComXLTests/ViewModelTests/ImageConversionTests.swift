import AppKit
import ImageIO
import XCTest

@testable import TotumComXLApp

/// Converting a pile of pictures. The two things that go wrong quietly — what size a picture
/// becomes and what it is called — are decided by pure functions, so they are checked here in
/// full; the writing itself is checked once, end to end, on real files.
final class ImageConversionTests: XCTestCase {

    private typealias Service = ImageConversionService

    // MARK: - The arithmetic

    func testFittingWithinASideKeepsTheProportions() {
        var options = Service.Options()
        options.resize = .fit
        options.side = 1000
        let landscape = Service.newSize(for: CGSize(width: 4000, height: 3000), options: options)
        XCTAssertEqual(landscape, CGSize(width: 1000, height: 750))
        let portrait = Service.newSize(for: CGSize(width: 3000, height: 4000), options: options)
        XCTAssertEqual(portrait, CGSize(width: 750, height: 1000), "длинная сторона — та, что длиннее")
    }

    /// Blowing a photograph up adds nothing that was not there and costs a great deal of disk.
    func testAPictureIsNeverMadeBiggerUnlessAsked() {
        var options = Service.Options()
        options.resize = .fit
        options.side = 4000
        XCTAssertNil(Service.newSize(for: CGSize(width: 800, height: 600), options: options),
                     "меньше требуемого — оставляем как есть")
        options.allowsUpscale = true
        XCTAssertEqual(Service.newSize(for: CGSize(width: 800, height: 600), options: options),
                       CGSize(width: 4000, height: 3000), "но если попросили — растянем")
    }

    func testAShareOfTheOriginal() {
        var options = Service.Options()
        options.resize = .percent
        options.percent = 25
        XCTAssertEqual(Service.newSize(for: CGSize(width: 4000, height: 3000), options: options),
                       CGSize(width: 1000, height: 750))
        options.percent = 100
        XCTAssertNil(Service.newSize(for: CGSize(width: 4000, height: 3000), options: options),
                     "сто процентов — это ничего не менять")
    }

    /// A picture that rounds to nothing is not a picture.
    func testATinyShareStillLeavesAPicture() {
        var options = Service.Options()
        options.resize = .percent
        options.percent = 1
        let size = Service.newSize(for: CGSize(width: 20, height: 8), options: options)
        XCTAssertEqual(size, CGSize(width: 1, height: 1))
        XCTAssertNil(Service.newSize(for: .zero, options: options), "у пустого размера нет доли")
    }

    // MARK: - The naming

    func testBesideTheOriginalGetsASuffix() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .beside
        options.suffix = "-web"
        let target = Service.target(for: "/дом/Снимки/причал.png", options: options,
                                    fileExists: { _ in false })
        XCTAssertEqual(target, "/дом/Снимки/причал-web.jpg")
    }

    func testASubfolderIsUsedWhenAskedFor() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .subfolder
        options.subfolderName = "Для сайта"
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options,
                                      fileExists: { _ in false }),
                       "/дом/Для сайта/причал.jpg")
    }

    /// Replacing keeps the very same path when the format does not change, and only then.
    func testReplacingTheOriginal() {
        var options = Service.Options()
        options.destination = .replace
        options.format = .same
        XCTAssertEqual(Service.target(for: "/дом/причал.jpg", options: options,
                                      fileExists: { _ in true }),
                       "/дом/причал.jpg")
        options.format = .jpeg
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options,
                                      fileExists: { _ in false }),
                       "/дом/причал.jpg", "другой формат — другое имя, рядом")
    }

    /// Two sources easily want one name — photo.png and photo.jpg both becoming photo.jpg — and
    /// the second must not silently eat the first.
    func testTwoSourcesNeverGetTheSameName() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .subfolder
        options.subfolderName = "Готовые"
        let steps = Service.plan(paths: ["/дом/причал.png", "/дом/причал.tiff"],
                                 options: options,
                                 sizeOf: { _ in CGSize(width: 100, height: 100) },
                                 fileExists: { _ in false })
        XCTAssertEqual(steps.map(\.target),
                       ["/дом/Готовые/причал.jpg", "/дом/Готовые/причал 2.jpg"])
    }

    func testAnExistingFileIsNotOverwritten() {
        var options = Service.Options()
        options.format = .png
        options.destination = .beside
        options.suffix = "-копия"
        let taken = "/дом/причал-копия.png"
        let target = Service.target(for: "/дом/причал.jpg", options: options,
                                    fileExists: { $0 == taken })
        XCTAssertEqual(target, "/дом/причал-копия 2.png")
    }

    /// A batch that rewrites JPEGs as the same JPEGs is work for nothing, and the dialog must
    /// be able to say so.
    func testAPlanThatChangesNothingIsRecognised() {
        var options = Service.Options()
        options.format = .same
        options.resize = .none
        options.keepsMetadata = true
        let steps = [Service.Step(source: "/a.jpg", target: "/a.jpg", newSize: nil,
                                  originalSize: CGSize(width: 10, height: 10))]
        XCTAssertFalse(Service.changesAnything(options, steps: steps))
        options.keepsMetadata = false
        XCTAssertTrue(Service.changesAnything(options, steps: steps), "вычистка сведений — тоже дело")
    }

    func testQualityOnlyMeansSomethingForTheLossyFormats() {
        XCTAssertTrue(Service.Format.jpeg.usesQuality)
        XCTAssertTrue(Service.Format.heic.usesQuality)
        XCTAssertFalse(Service.Format.png.usesQuality, "PNG без потерь — ползунок там лжёт")
        XCTAssertFalse(Service.Format.tiff.usesQuality)
    }

    // MARK: - Real files

    /// A PNG of EXACTLY the given pixels.
    ///
    /// Built from a bitmap rather than by drawing into an NSImage: on a Retina machine an
    /// NSImage hands back twice the pixels it was asked for, and a test whose fixture is not
    /// the size it claims proves nothing about the resizing.
    private func makePNG(_ path: String, width: Int, height: Int) throws {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw XCTSkip("не создался растр")
        }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemOrange.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        // Something to see besides one flat colour, so the file has a size worth comparing.
        NSColor.black.setFill()
        for x in stride(from: 0, to: width, by: 7) {
            NSRect(x: CGFloat(x), y: 0, width: 3, height: CGFloat(height)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw XCTSkip("не вышел PNG")
        }
        try data.write(to: URL(fileURLWithPath: path))
        XCTAssertEqual(Service.pixelSize(of: path), CGSize(width: width, height: height),
                       "подопытный файл ровно того размера, о котором говорит тест")
    }

    func testAWholeBatchIsConvertedAndResized() throws {
        let root = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fcxl-convert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }

        let first = (root as NSString).appendingPathComponent("первый.png")
        let second = (root as NSString).appendingPathComponent("второй.png")
        try makePNG(first, width: 1200, height: 600)
        try makePNG(second, width: 400, height: 400)

        var options = Service.Options()
        options.format = .jpeg
        options.quality = 0.7
        options.resize = .fit
        options.side = 600
        options.destination = .subfolder
        options.subfolderName = "Готовые"

        let steps = Service.plan(paths: [first, second], options: options)
        XCTAssertEqual(steps.first?.newSize, CGSize(width: 600, height: 300))
        XCTAssertNil(steps.last?.newSize, "четыреста меньше шестисот — размер не трогаем")

        for step in steps { _ = try Service.convert(step, options: options) }

        let madeFirst = (root as NSString).appendingPathComponent("Готовые/первый.jpg")
        let madeSecond = (root as NSString).appendingPathComponent("Готовые/второй.jpg")
        XCTAssertEqual(Service.pixelSize(of: madeFirst), CGSize(width: 600, height: 300))
        XCTAssertEqual(Service.pixelSize(of: madeSecond), CGSize(width: 400, height: 400))
        // Smaller in bytes as well as in pixels — compared LIKE FOR LIKE, against the same
        // picture in the same format at full size. Against the source PNG it would prove
        // nothing: a synthetic picture of flat stripes compresses better as PNG than as JPEG,
        // whatever the size.
        var fullSize = options
        fullSize.resize = .none
        fullSize.suffix = "-полный"
        fullSize.destination = .beside
        let untouched = Service.plan(paths: [first], options: fullSize)[0]
        _ = try Service.convert(untouched, options: fullSize)
        let big = try FileManager.default
            .attributesOfItem(atPath: untouched.target)[.size] as? Int ?? 0
        let small = try FileManager.default
            .attributesOfItem(atPath: madeFirst)[.size] as? Int ?? 0
        XCTAssertLessThan(small, big, "уменьшённый снимок весит меньше того же снимка целиком")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first), "оригинал на месте")
    }

    /// Replacing writes over the original — and leaves a whole picture there, not half of one.
    func testReplacingLeavesAWholePicture() throws {
        let root = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fcxl-replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = (root as NSString).appendingPathComponent("снимок.png")
        try makePNG(path, width: 800, height: 400)

        var options = Service.Options()
        options.format = .same
        options.resize = .percent
        options.percent = 50
        options.destination = .replace

        let steps = Service.plan(paths: [path], options: options)
        XCTAssertEqual(steps.first?.target, path)
        _ = try Service.convert(steps[0], options: options)
        XCTAssertEqual(Service.pixelSize(of: path), CGSize(width: 400, height: 200))
        XCTAssertNotNil(NSImage(contentsOfFile: path), "файл читается как картинка")
    }

    func testABatchTurnSwapsTheSidesAndCountsAsAChange() throws {
        let root = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fcxl-turn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = (root as NSString).appendingPathComponent("снимок.png")
        try makePNG(path, width: 800, height: 400)

        var options = Service.Options()
        options.format = .same
        options.destination = .subfolder
        options.subfolderName = "Повёрнутые"
        XCTAssertFalse(Service.changesAnything(options, steps: Service.plan(paths: [path], options: options)))

        for (turn, size) in [(Service.Turn.right, CGSize(width: 400, height: 800)),
                             (.left, CGSize(width: 400, height: 800)),
                             (.half, CGSize(width: 800, height: 400)),
                             (.mirror, CGSize(width: 800, height: 400))] {
            options.turn = turn
            let steps = Service.plan(paths: [path], options: options)
            XCTAssertTrue(Service.changesAnything(options, steps: steps), "\(turn)")
            let made = try Service.convert(steps[0], options: options)
            XCTAssertEqual(Service.pixelSize(of: made), size, "\(turn)")
            try FileManager.default.removeItem(atPath: made)
        }

        // Поворот вместе с уменьшением: сначала размер, потом поворот.
        options.turn = .right
        options.resize = .percent
        options.percent = 50
        let steps = Service.plan(paths: [path], options: options)
        let made = try Service.convert(steps[0], options: options)
        XCTAssertEqual(Service.pixelSize(of: made), CGSize(width: 200, height: 400))
    }

    func testConvertingSomethingThatIsNotAPictureComplains() throws {
        let path = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("fcxl-nope-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(atPath: path) }
        try Data("вовсе не картинка".utf8).write(to: URL(fileURLWithPath: path))
        let step = Service.Step(source: path, target: path + ".jpg", newSize: nil,
                                originalSize: nil)
        XCTAssertThrowsError(try Service.convert(step, options: Service.Options()))
    }

    // MARK: - More than one picture in a file

    /// A file of several pictures: pages of a TIFF, frames of an animation, sizes of an icon.
    private func makePictures(_ path: String, type: String, colors: [NSColor], sizes: [CGSize],
                              file: [CFString: Any] = [:], each: (Int) -> [CFString: Any] = { _ in [:] }) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, type as CFString, colors.count, nil))
        CGImageDestinationSetProperties(destination, file as CFDictionary)
        for (index, color) in colors.enumerated() {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: Int(sizes[index].width), height: Int(sizes[index].height),
                bitsPerComponent: 8, bytesPerRow: 0, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(color.cgColor)
            context.fill(CGRect(origin: .zero, size: sizes[index]))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), each(index) as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    /// "50×25 red", one for each picture of the file.
    private func pictures(in path: String) throws -> [String] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image)
                .colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
            let parts = [("red", color.redComponent), ("green", color.greenComponent), ("blue", color.blueComponent)]
            let name = try XCTUnwrap(parts.max { $0.1 < $1.1 }).0
            return "\(image.width)×\(image.height) \(name)"
        }
    }

    private func timing(of path: String, _ dictionary: CFString, delay: CFString, loop: CFString)
        throws -> (delays: [Double], loop: Int?) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let whole = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        return ((0..<CGImageSourceGetCount(source)).map { index in
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return ((info?[dictionary] as? [CFString: Any])?[delay] as? Double) ?? -1
        }, (whole?[dictionary] as? [CFString: Any])?[loop] as? Int)
    }

    private func folder() throws -> String {
        let path = NSTemporaryDirectory() + "fcxl-convert-pages-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: path) }
        return path
    }

    private func convert(_ path: String, _ options: Service.Options) throws -> String {
        let step = try XCTUnwrap(Service.plan(paths: [path], options: options).first)
        return try Service.convert(step, options: options)
    }

    /// The other pages of a scan used to be thrown away together with the original.
    func testReplacingKeepsEveryPage() throws {
        for (type, ext) in [("public.tiff", "tiff"), ("public.heic", "heic")] {
            let path = try folder() + "/договор.\(ext)"
            // The second page lies on its side: its own tag stands it up, not the first page's.
            try makePictures(path, type: type, colors: [.red, .green, .blue],
                             sizes: [CGSize(width: 200, height: 100), CGSize(width: 160, height: 80),
                                     CGSize(width: 120, height: 120)],
                             each: { $0 == 1 ? [kCGImagePropertyOrientation: 6] : [:] })
            var options = Service.Options()
            options.format = .same
            options.destination = .replace
            options.resize = .percent
            options.percent = 50
            XCTAssertEqual(try convert(path, options), path)
            XCTAssertEqual(try pictures(in: path), ["100×50 red", "40×80 green", "60×60 blue"], ext)
        }
    }

    /// An animation stays one, at the speed it had — with the notes kept or without.
    func testReplacingKeepsAnAnimation() throws {
        let kinds: [(type: String, ext: String, dictionary: CFString, delay: CFString, unclamped: CFString, loop: CFString)] = [
            ("com.compuserve.gif", "gif", kCGImagePropertyGIFDictionary, kCGImagePropertyGIFDelayTime,
             kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFLoopCount),
            ("public.png", "png", kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGDelayTime,
             kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGLoopCount),
            ("public.heics", "heics", kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSDelayTime,
             kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSLoopCount),
        ]
        let delays = [0.25, 0.5, 0.03]
        for kind in kinds {
            for keepsMetadata in [true, false] {
                let path = try folder() + "/ролик.\(kind.ext)"
                try makePictures(path, type: kind.type, colors: [.red, .green, .blue],
                                 sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3),
                                 file: [kind.dictionary: [kind.loop: 3]],
                                 each: { [kind.dictionary: [kind.delay: delays[$0]]] })
                let before = try timing(of: path, kind.dictionary, delay: kind.unclamped, loop: kind.loop)
                // В HEIC у последнего кадра своей длительности нет: он берёт предыдущую.
                let kept: [Double] = kind.ext == "heics" ? [25, 50, 50] : [25, 50, 3]
                XCTAssertEqual(before.delays.map { ($0 * 100).rounded() }, kept, kind.ext)

                var options = Service.Options()
                options.format = .same
                options.destination = .replace
                options.resize = .percent
                options.percent = 50
                options.keepsMetadata = keepsMetadata
                XCTAssertEqual(try convert(path, options), path)
                let label = "\(kind.ext), сведения \(keepsMetadata)"
                XCTAssertEqual(try pictures(in: path), ["40×20 red", "40×20 green", "40×20 blue"], label)
                let after = try timing(of: path, kind.dictionary, delay: kind.unclamped, loop: kind.loop)
                XCTAssertEqual(after.delays.map { ($0 * 100).rounded() }, kept, label)
                XCTAssertEqual(after.loop, before.loop, label)
            }
        }
    }

    /// A palette is one for the whole file, so an animated PNG keeps its frames and its colours.
    func testAnAnimatedPNGSurvivesAPalette() throws {
        let path = try folder() + "/ролик.png"
        try makePictures(path, type: "public.png", colors: [.red, .green, .blue],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3),
                         each: { _ in [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2]] })
        var options = Service.Options()
        options.format = .png
        options.destination = .replace
        options.depth = .palette
        _ = try convert(path, options)
        XCTAssertEqual(try pictures(in: path), ["80×40 red", "80×40 green", "80×40 blue"])
        // «256 цветов» — это палитра в самом файле, а не молчаливый полный цвет.
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[25], 3, "вид цвета в заголовке PNG")
    }

    /// Наклейки прозрачны: общая палитра не должна залить их чёрным.
    func testAnAnimatedPNGKeepsItsHolesUnderAPalette() throws {
        let path = try folder() + "/наклейка.png"
        try makePictures(path, type: "public.png", colors: [.red, .clear, .blue],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3),
                         each: { _ in [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2]] })
        var options = Service.Options()
        options.format = .png
        options.destination = .replace
        options.depth = .palette
        _ = try convert(path, options)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[25], 3)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let opacity = try (0..<CGImageSourceGetCount(source)).map { index -> Double in
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            return Double(try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 40, y: 20)).alphaComponent)
        }
        XCTAssertEqual(opacity, [1, 0, 1])
    }

    /// The copy beside the original is a copy of the whole file as well.
    func testACopyInTheSameFormatKeepsEveryPage() throws {
        let path = try folder() + "/договор.tiff"
        try makePictures(path, type: "public.tiff", colors: [.red, .green],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 2))
        var options = Service.Options()
        options.format = .tiff
        options.destination = .beside
        options.turn = .right
        let made = try convert(path, options)
        XCTAssertNotEqual(made, path)
        XCTAssertEqual(try pictures(in: made), ["40×80 red", "40×80 green"])
        XCTAssertEqual(try pictures(in: path), ["80×40 red", "80×40 green"])
    }

    /// An icon holds the same drawing in several sizes; one rule for all of them would ruin it.
    func testAnIconIsNotReplacedByOneOfItsSizes() throws {
        let path = try folder() + "/значок.ico"
        try makePictures(path, type: "com.microsoft.ico", colors: [.red, .green],
                         sizes: [CGSize(width: 32, height: 32), CGSize(width: 16, height: 16)])
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .half
        XCTAssertThrowsError(try convert(path, options))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            atPath: (path as NSString).deletingLastPathComponent), ["значок.ico"])
    }

    // MARK: - То, что нашла проверка исправления

    private func only(_ path: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: (path as NSString).deletingLastPathComponent)
    }

    /// Имя говорит «PNG», а внутри анимация GIF; «JPEG» — а внутри три страницы скана. Заменить
    /// такой файл одной картинкой — потерять остальные.
    func testAMisnamedFileIsNotReplacedByOnePicture() throws {
        let cases: [(type: String, name: String, format: Service.Format)] = [
            ("com.compuserve.gif", "мем.png", .png), ("public.tiff", "скан.jpg", .jpeg),
        ]
        for kind in cases {
            let path = try folder() + "/" + kind.name
            try makePictures(path, type: kind.type, colors: [.red, .green, .blue],
                             sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3))
            let before = try Data(contentsOf: URL(fileURLWithPath: path))
            var options = Service.Options()
            options.format = kind.format
            options.destination = .replace
            options.turn = .half
            XCTAssertThrowsError(try convert(path, options), kind.name)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before, kind.name)
            XCTAssertEqual(try only(path), [kind.name])
        }
    }

    private func compression(of path: String) throws -> [Int] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        return (0..<CGImageSourceGetCount(source)).map { index in
            let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return (info?[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFCompression] as? Int ?? 1
        }
    }

    /// Сжатый скан не должен вернуться несжатым — в десятки раз больше прежнего.
    func testATIFFStaysCompressed() throws {
        for keepsMetadata in [true, false] {
            let path = try folder() + "/договор.tiff"
            try makePictures(path, type: "public.tiff", colors: [.red, .green],
                             sizes: Array(repeating: CGSize(width: 300, height: 200), count: 2),
                             each: { _ in [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]] })
            XCTAssertEqual(try compression(of: path), [5, 5])
            var options = Service.Options()
            options.format = .same
            options.destination = .replace
            options.turn = .half
            options.keepsMetadata = keepsMetadata
            _ = try convert(path, options)
            XCTAssertEqual(try compression(of: path), [5, 5], "сведения \(keepsMetadata)")
        }
        // Факсовое сжатие ImageIO читает, но не пишет: вместо него — сжатие без потерь.
        let fax = try folder() + "/факс.tiff"
        let page = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 300, bitsPerSample: 1, samplesPerPixel: 1,
            hasAlpha: false, isPlanar: false, colorSpaceName: .calibratedWhite, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(page.representation(using: .tiff, properties: [
            .compressionMethod: NSBitmapImageRep.TIFFCompression.ccittfax4.rawValue,
        ])).write(to: URL(fileURLWithPath: fax))
        XCTAssertEqual(try compression(of: fax), [4])
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .half
        _ = try convert(fax, options)
        XCTAssertEqual(try compression(of: fax), [8])
    }

    /// Сколько разных цветов в каждом кадре.
    private func colorCounts(in path: String) throws -> [Int] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        return try (0..<CGImageSourceGetCount(source)).map { index in
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, index, nil))
            let rep = NSBitmapImageRep(cgImage: image)
            var seen: Set<Int> = []
            for y in 0..<image.height {
                for x in 0..<image.width {
                    var pixel = [Int](repeating: 0, count: 4)
                    rep.getPixel(&pixel, atX: x, y: y)
                    seen.insert(pixel[0] << 16 | pixel[1] << 8 | pixel[2])
                }
            }
            return seen.count
        }
    }

    /// У каждого кадра GIF своя палитра. Одна общая на все кадры оставляла каждому треть цветов.
    func testEachFrameOfAGIFKeepsItsOwnColours() throws {
        let path = try folder() + "/переливы.gif"
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, "com.compuserve.gif" as CFString, 3, nil))
        for plane in 0..<3 {
            // Плавный переход по двум цветам из трёх: тысяча оттенков на кадр, у каждого кадра свои.
            var bytes = [UInt8](repeating: 255, count: 32 * 32 * 4)
            for y in 0..<32 {
                for x in 0..<32 {
                    let at = (y * 32 + x) * 4, across = UInt8(x * 8), down = UInt8(y * 8)
                    bytes[at + plane] = across
                    bytes[at + (plane + 1) % 3] = down
                    bytes[at + (plane + 2) % 3] = 0
                }
            }
            let image = try XCTUnwrap(CGImage(
                width: 32, height: 32, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 128,
                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData)),
                decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: 0.2, kCGImagePropertyGIFHasGlobalColorMap: false,
            ]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        for count in try colorCounts(in: path) { XCTAssertGreaterThan(count, 240) }

        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .mirror
        _ = try convert(path, options)
        for count in try colorCounts(in: path) { XCTAssertGreaterThan(count, 240) }
    }

    /// WebP читается, но не пишется: об этом и надо сказать, а не «не удалось записать».
    func testAFormatThatCannotBeWrittenIsNamed() throws {
        let path = try folder() + "/картинка.webp"
        try XCTUnwrap(Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA=="))
            .write(to: URL(fileURLWithPath: path))
        try XCTSkipIf(Service.type(of: path) != "org.webmproject.webp", "эта система WebP не читает")
        var options = Service.Options()
        options.format = .same
        options.turn = .half
        XCTAssertThrowsError(try convert(path, options)) { error in
            guard case Service.ConversionError.cannotWrite = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(try only(path), ["картинка.webp"])
    }

    /// Первая страница мала и не меняется, а вторая уменьшится: это тоже «что-то изменится».
    func testALaterPageCountsAsAChange() throws {
        let path = try folder() + "/договор.tiff"
        try makePictures(path, type: "public.tiff", colors: [.red, .green],
                         sizes: [CGSize(width: 100, height: 50), CGSize(width: 400, height: 200)])
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.resize = .fit
        options.side = 200
        let steps = Service.plan(paths: [path], options: options)
        XCTAssertNil(steps.first?.newSize)
        XCTAssertTrue(Service.changesAnything(options, steps: steps))
        options.side = 1000
        XCTAssertFalse(Service.changesAnything(options, steps: Service.plan(paths: [path], options: options)))
    }

    /// Живые обои хранят в своей пометке, когда какую картинку показывать.
    func testADynamicWallpaperKeepsItsSchedule() throws {
        let path = try folder() + "/обои.heic"
        let space = "http://ns.apple.com/namespace/1.0/" as CFString, prefix = "apple_desktop" as CFString
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, "public.heic" as CFString, 2, nil))
        for (index, color) in [NSColor.red, NSColor.blue].enumerated() {
            let context = try XCTUnwrap(CGContext(
                data: nil, width: 128, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 64))
            let notes = CGImageMetadataCreateMutable()
            if index == 0 {
                XCTAssertTrue(CGImageMetadataRegisterNamespaceForPrefix(notes, space, prefix, nil))
                let tag = try XCTUnwrap(CGImageMetadataTagCreate(space, prefix, "apr" as CFString, .string,
                                                                 "расписание" as CFString))
                XCTAssertTrue(CGImageMetadataSetTagWithPath(notes, nil, "apple_desktop:apr" as CFString, tag))
            }
            CGImageDestinationAddImageAndMetadata(destination, try XCTUnwrap(context.makeImage()), notes, nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        func schedule() throws -> String? {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
            return CGImageSourceCopyMetadataAtIndex(source, 0, nil)
                .flatMap { CGImageMetadataCopyStringValueWithPath($0, nil, "apple_desktop:apr" as CFString) } as String?
        }
        try XCTSkipIf(try schedule() != "расписание", "эта система такую пометку не пишет")

        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.resize = .percent
        options.percent = 50
        _ = try convert(path, options)
        XCTAssertEqual(try pictures(in: path), ["64×32 red", "64×32 blue"])
        XCTAssertEqual(try schedule(), "расписание")
    }

    /// «Отмена» посреди одного большого файла: оригинал цел, черновика не осталось.
    func testCancellingInsideOneFileLeavesTheOriginal() throws {
        let path = try folder() + "/договор.tiff"
        try makePictures(path, type: "public.tiff", colors: [.red, .green, .blue],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3))
        let before = try Data(contentsOf: URL(fileURLWithPath: path))
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .half
        let step = try XCTUnwrap(Service.plan(paths: [path], options: options).first)
        var pages: [Int] = []
        XCTAssertThrowsError(try Service.convert(step, options: options, isCancelled: { pages.count == 2 },
                                                 pageDone: { done, of in pages.append(done); XCTAssertEqual(of, 3) })) {
            XCTAssertTrue(DialogService.isCancellation($0), "\($0)")
        }
        XCTAssertEqual(pages, [1, 2])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), before)
        XCTAssertEqual(try only(path), ["договор.tiff"])
    }

    /// Все страницы держатся в памяти до конца записи: чего в неё не уместить, за то и не браться.
    func testAFileTooBigForTheMemoryIsRefused() throws {
        let path = try folder() + "/договор.tiff"
        try makePictures(path, type: "public.tiff", colors: [.red, .green],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 2))
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .half
        let step = try XCTUnwrap(Service.plan(paths: [path], options: options).first)
        XCTAssertThrowsError(try Service.convert(step, options: options, memoryLimit: 20_000)) { error in
            guard case Service.ConversionError.tooLarge = error else { return XCTFail("\(error)") }
        }
        XCTAssertNoThrow(try Service.convert(step, options: options, memoryLimit: 30_000))
        XCTAssertEqual(try only(path), ["договор.tiff"])
    }

    // MARK: - Третий круг

    /// Картинка с заданной глубиной и моделью цвета — серый с прозрачностью, CMYK, плавающая точка.
    private func makeDeep(_ path: String, type: String, space: CGColorSpace, bits: Int, alpha: CGImageAlphaInfo,
                          float: Bool = false, properties: [CFString: Any] = [:]) throws {
        let width = 64, height = 32, channels = space.numberOfComponents + (alpha == .none ? 0 : 1)
        let bytes = bits / 8
        var data = Data(count: width * height * channels * bytes)
        data.withUnsafeMutableBytes { raw in
            for pixel in 0..<(width * height) {
                for channel in 0..<channels {
                    let offset = (pixel * channels + channel) * bytes
                    // Плавный ход: его ступени и считаются.
                    let share = Double(pixel % width) / Double(width - 1)
                    let value = channel == channels - 1 && alpha != .none ? 1.0 : share
                    switch (bits, float) {
                    case (32, true): raw.storeBytes(of: Float(value * 4), toByteOffset: offset, as: Float.self)
                    case (16, _): raw.storeBytes(of: UInt16(value * 65_535), toByteOffset: offset, as: UInt16.self)
                    default: raw[offset] = UInt8(value * 255)
                    }
                }
            }
        }
        var info = alpha.rawValue
        if bits == 16 { info |= CGBitmapInfo.byteOrder16Little.rawValue }
        if float { info |= CGBitmapInfo.byteOrder32Little.rawValue | CGBitmapInfo.floatComponents.rawValue }
        let image = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * channels,
            bytesPerRow: width * channels * bytes, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: try XCTUnwrap(CGDataProvider(data: data as CFData)), decode: nil,
            shouldInterpolate: false, intent: .defaultIntent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    private func look(_ path: String) throws -> (depth: Int, model: String, isFloat: Bool) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let info = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (info[kCGImagePropertyDepth] as? Int ?? 0, info[kCGImagePropertyColorModel] as? String ?? "",
                info[kCGImagePropertyIsFloat] as? Bool ?? false)
    }

    /// Поворот рисует картинку заново, а холста под CMYK, под плавающую точку и под 16-битный
    /// серый с прозрачностью нет: вышло бы беднее оригинала. Такое вместо оригинала не пишется.
    func testAPoorerPictureDoesNotReplaceTheOriginal() throws {
        let gray = try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let linear = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let cases: [(name: String, type: String, make: (String) throws -> Void)] = [
            ("серый.png", "public.png", { try self.makeDeep($0, type: "public.png", space: gray, bits: 16, alpha: .last) }),
            ("печать.tiff", "public.tiff", {
                try self.makeDeep($0, type: "public.tiff", space: CGColorSpaceCreateDeviceCMYK(), bits: 8, alpha: .none,
                                  properties: [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]])
            }),
            ("свет.tiff", "public.tiff", {
                try self.makeDeep($0, type: "public.tiff", space: linear, bits: 32, alpha: .noneSkipLast, float: true)
            }),
        ]
        for item in cases {
            let path = try folder() + "/" + item.name
            try item.make(path)
            let before = try look(path), bytes = try Data(contentsOf: URL(fileURLWithPath: path))
            var options = Service.Options()
            options.format = .same
            options.destination = .replace
            options.turn = .half
            XCTAssertThrowsError(try convert(path, options), item.name) { error in
                guard case Service.ConversionError.losesColours = error else { return XCTFail("\(item.name): \(error)") }
            }
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), bytes, "\(item.name): оригинал не тронут")
            XCTAssertEqual(try only(path), [item.name], "\(item.name): черновиков нет")

            // Рядом — можно: оригинал остаётся.
            options.destination = .beside
            XCTAssertNoThrow(try convert(path, options), item.name)

            // А что не перерисовывается, остаётся при своём и на месте оригинала.
            options.destination = .replace
            options.turn = .none
            options.dpi = 300
            XCTAssertNoThrow(try convert(path, options), item.name)
            let after = try look(path)
            XCTAssertEqual(after.depth, before.depth, item.name)
            XCTAssertEqual(after.model, before.model, item.name)
            XCTAssertEqual(after.isFloat, before.isFloat, item.name)
        }
    }

    /// Обычная 16-битная картинка поворот и уменьшение переживает при своей глубине.
    func testADeepPictureStaysDeepWhenTurnedOrResized() throws {
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for resize in [false, true] {
            let path = try folder() + "/снимок.png"
            try makeDeep(path, type: "public.png", space: rgb, bits: 16, alpha: .noneSkipLast)
            XCTAssertEqual(try look(path).depth, 16)
            var options = Service.Options()
            options.format = .same
            options.destination = .replace
            if resize {
                options.resize = .percent
                options.percent = 50
            } else {
                options.turn = .half
            }
            XCTAssertNoThrow(try convert(path, options), "уменьшение \(resize)")
            XCTAssertEqual(try look(path).depth, 16, "уменьшение \(resize)")
        }
    }

    /// Серая страница занимает в памяти байт на точку, а не четыре: длинный чёрно-белый скан
    /// не должен получать отказ «не поместится». Общая палитра, наоборот, держит кадры трижды.
    func testTheMemoryIsCountedByWhatAPageHolds() throws {
        let scan = try folder() + "/скан.tiff"
        let gray = try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: scan) as CFURL, "public.tiff" as CFString, 2, nil))
        for _ in 0..<2 {
            let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: gray, bitmapInfo: CGImageAlphaInfo.none.rawValue))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        var options = Service.Options()
        options.format = .same
        options.destination = .replace
        options.turn = .half
        var step = try XCTUnwrap(Service.plan(paths: [scan], options: options).first)
        // Две страницы 80×40 по байту на точку — 6400.
        XCTAssertNoThrow(try Service.convert(step, options: options, memoryLimit: 7_000))
        XCTAssertThrowsError(try Service.convert(step, options: options, memoryLimit: 6_000))

        let film = try folder() + "/ролик.png"
        try makePictures(film, type: "public.png", colors: [.red, .green, .blue],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3),
                         each: { _ in [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2]] })
        options.format = .png
        options.turn = .none
        options.depth = .palette
        step = try XCTUnwrap(Service.plan(paths: [film], options: options).first)
        // Три кадра по четыре байта на точку — 38 400, а под общую палитру нужно втрое с лишним.
        XCTAssertThrowsError(try Service.convert(step, options: options, memoryLimit: 100_000)) { error in
            guard case Service.ConversionError.tooLarge = error else { return XCTFail("\(error)") }
        }
        XCTAssertNoThrow(try Service.convert(step, options: options, memoryLimit: 140_000))
    }

    /// Анимация с палитрой остаётся с палитрой и «как в оригинале», а не только по выбору «256 цветов».
    func testAnIndexedAnimationStaysIndexedAsInTheOriginal() throws {
        let path = try folder() + "/ролик.png"
        try makePictures(path, type: "public.png", colors: [.red, .green, .blue],
                         sizes: Array(repeating: CGSize(width: 80, height: 40), count: 3),
                         each: { _ in [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.2]] })
        var options = Service.Options()
        options.format = .png
        options.destination = .replace
        options.depth = .palette
        _ = try convert(path, options)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[25], 3)

        options.format = .same
        options.depth = .same
        options.turn = .half
        _ = try convert(path, options)
        XCTAssertEqual(try pictures(in: path), ["80×40 red", "80×40 green", "80×40 blue"])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[25], 3, "вид цвета в заголовке PNG")
    }

    /// JPEG внутри TIFF ImageIO пишет только для RGB и серого: странице CMYK он молча не дал бы
    /// никакого сжатия. Ей достаётся сжатие без потерь.
    func testACMYKPageIsNotLeftWithoutCompression() throws {
        let info: [CFString: Any] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 7]]
        func compression(_ space: CGColorSpace, alpha: CGImageAlphaInfo) throws -> Int? {
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: space, bitmapInfo: alpha.rawValue))
            var properties: [CFString: Any] = [:]
            Service.setLayout(&properties, from: info, type: "public.tiff", image: try XCTUnwrap(context.makeImage()))
            return (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFCompression] as? Int
        }
        XCTAssertEqual(try compression(CGColorSpaceCreateDeviceCMYK(), alpha: .none), 8)
        XCTAssertEqual(try compression(try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), alpha: .noneSkipLast), 7)
        XCTAssertEqual(try compression(try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)), alpha: .none), 7)
    }
}
