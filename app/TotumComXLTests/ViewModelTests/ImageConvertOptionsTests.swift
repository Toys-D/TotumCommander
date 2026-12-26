import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import TotumComXLApp

/// «Преобразовать изображения»: цвет, точный размер, DPI, любая папка и память настроек.
/// Файлы — настоящие: что получилось, спрашивается у самой картинки, а не у нашего кода.
final class ImageConvertOptionsTests: XCTestCase {

    private typealias Service = ImageConversionService

    private var folder = ""

    override func setUpWithError() throws {
        folder = (NSTemporaryDirectory() as NSString).appendingPathComponent("fcxl-convert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }

    // MARK: Подопытные

    private struct RGB: Equatable { var r: Int; var g: Int; var b: Int; var a = 255 }
    private static let red = RGB(r: 230, g: 30, b: 30), green = RGB(r: 30, g: 200, b: 30)
    private static let blue = RGB(r: 30, g: 30, b: 230), yellow = RGB(r: 230, g: 220, b: 30)

    /// Четыре четверти своего цвета: слева сверху красная, справа сверху зелёная, слева снизу
    /// синяя, справа снизу жёлтая (или прозрачная). По углам видно, куда картинку повернули.
    private func quarters(_ width: Int, _ height: Int, bits: Int = 8, clearCorner: Bool = false) -> CGImage {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
            | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let opaque = CGImageAlphaInfo.noneSkipLast.rawValue
            | (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: bits,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: clearCorner ? info : opaque)!
        func fill(_ c: RGB, _ x: Int, _ y: Int) {
            context.setFillColor(CGColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255,
                                         blue: CGFloat(c.b) / 255, alpha: 1))
            context.fill(CGRect(x: x * width / 2, y: y * height / 2, width: width / 2, height: height / 2))
        }
        fill(Self.red, 0, 1); fill(Self.green, 1, 1); fill(Self.blue, 0, 0)
        if !clearCorner { fill(Self.yellow, 1, 0) }
        return context.makeImage()!
    }

    /// Плавный переход: цветов заведомо больше 256.
    private func gradient(_ side: Int) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let p = context.data!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<side { for x in 0..<side {
            let i = (y * side + x) * 4
            p[i] = UInt8(x * 255 / (side - 1)); p[i + 1] = UInt8(y * 255 / (side - 1)); p[i + 2] = 128
        } }
        return context.makeImage()!
    }

    @discardableResult
    private func file(_ name: String, _ image: CGImage, _ type: UTType = .png,
                      _ properties: [CFString: Any] = [:]) -> String {
        let path = (folder as NSString).appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                          type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return path
    }

    // MARK: Что вышло

    private struct Result {
        let path: String, properties: [CFString: Any], raw: CGImage, upright: CGImage
        var width: Int { upright.width }
        var height: Int { upright.height }
        var bits: Int { properties[kCGImagePropertyDepth] as? Int ?? 0 }
        var model: String { properties[kCGImagePropertyColorModel] as? String ?? "" }
        var isIndexed: Bool { properties[kCGImagePropertyIsIndexed] as? Bool ?? false }
        var dpi: Double { properties[kCGImagePropertyDPIWidth] as? Double ?? 0 }

        /// Цвет точки, отсчёт от левого верхнего угла, как на экране.
        func color(_ x: Double, _ y: Double) -> RGB {
            let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let point = CGRect(x: Int(x * Double(width)), y: Int(y * Double(height)), width: 1, height: 1)
            context.draw(upright.cropping(to: point)!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = context.data!.assumingMemoryBound(to: UInt8.self)
            return RGB(r: Int(p[0]), g: Int(p[1]), b: Int(p[2]), a: Int(p[3]))
        }
    }

    /// Каким файл увидит человек: признак поворота учтён.
    private func look(_ path: String) throws -> Result {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let raw = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let upright = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(raw.width, raw.height),
        ] as CFDictionary))
        return Result(path: path, properties: properties, raw: raw, upright: upright)
    }

    private func convert(_ path: String, _ change: (inout Service.Options) -> Void) throws -> Result {
        var options = Service.Options()
        options.format = .png
        options.destination = .subfolder
        options.subfolderName = "Готово"
        change(&options)
        let step = Service.plan(paths: [path], options: options)[0]
        return try look(try Service.convert(step, options: options))
    }

    private func assertColor(_ got: RGB, _ want: RGB, _ note: String = "", tolerance: Int = 12,
                             file: StaticString = #filePath, line: UInt = #line) {
        let near = abs(got.r - want.r) <= tolerance && abs(got.g - want.g) <= tolerance
            && abs(got.b - want.b) <= tolerance && abs(got.a - want.a) <= tolerance
        XCTAssertTrue(near, "\(note): \(got), а ждали \(want)", file: file, line: line)
    }

    /// Углы по часовой стрелке от левого верхнего.
    private func corners(_ r: Result) -> [RGB] {
        [r.color(0.2, 0.2), r.color(0.8, 0.2), r.color(0.8, 0.8), r.color(0.2, 0.8)]
    }

    // MARK: Цвет

    func test_глубины_предлагаютсяТолькоТе_чтоФорматДержит() {
        typealias Depth = Service.Depth
        XCTAssertEqual(Depth.available(for: .png, sourceTypes: []), [.same, .sixteen, .eight, .palette, .gray])
        XCTAssertEqual(Depth.available(for: .tiff, sourceTypes: []), [.same, .sixteen, .eight, .gray])
        XCTAssertEqual(Depth.available(for: .heic, sourceTypes: []), [.same, .eight, .gray])
        XCTAssertEqual(Depth.available(for: .jpeg, sourceTypes: []), [.same, .gray])
        XCTAssertEqual(Depth.available(for: .same, sourceTypes: ["public.png"]),
                       [.same, .sixteen, .eight, .palette, .gray], "формат прежний — решают исходники")
        XCTAssertEqual(Depth.available(for: .same, sourceTypes: ["public.png", "public.jpeg"]), [.same, .gray],
                       "в пачке есть JPEG — только то, что умеют все")
    }

    func test_шестнадцатьБит_иВосемь() throws {
        let deep = file("глубокая.png", quarters(80, 40, bits: 16)), plain = file("простая.png", quarters(80, 40))
        XCTAssertEqual(try look(deep).bits, 16)
        XCTAssertEqual(try convert(deep) { $0.depth = .eight }.bits, 8)
        XCTAssertEqual(try convert(plain) { $0.depth = .sixteen }.bits, 16)
        XCTAssertEqual(try convert(deep) { $0.depth = .same }.bits, 16)
        XCTAssertEqual(try convert(deep) { $0.format = .tiff; $0.depth = .sixteen }.bits, 16)
    }

    /// Поворот и точный размер шли бы через восьмибитный рисунок — и глубина терялась бы молча.
    func test_какВИсходнике_глубинаЖивётПриПоворотеИРазмере() throws {
        let deep = file("глубокая.png", quarters(80, 40, bits: 16))
        XCTAssertEqual(try convert(deep) { $0.turn = .right }.bits, 16)
        XCTAssertEqual(try convert(deep) { $0.resize = .exact; $0.width = 30; $0.height = 30 }.bits, 16)
        XCTAssertEqual(try convert(deep) { $0.resize = .percent; $0.percent = 50 }.bits, 16)
    }

    func test_серый() throws {
        let path = file("цвет.png", quarters(80, 40, clearCorner: true))
        let png = try convert(path) { $0.depth = .gray }
        XCTAssertEqual(png.model, "Gray")
        XCTAssertEqual(png.color(0.8, 0.8).a, 0, "прозрачное осталось прозрачным")
        let red = png.color(0.2, 0.2)
        XCTAssertEqual(red.r, red.g); XCTAssertEqual(red.g, red.b); XCTAssertEqual(red.a, 255)
        XCTAssertTrue((60...160).contains(red.r), "красный — средне-серый, а не чёрный: \(red.r)")

        let jpeg = try convert(path) { $0.format = .jpeg; $0.depth = .gray; $0.quality = 1 }
        XCTAssertEqual(jpeg.model, "Gray")
        assertColor(jpeg.color(0.8, 0.8), RGB(r: 255, g: 255, b: 255), "у JPEG прозрачности нет — белое")
    }

    func test_палитра_малоЦветов_безПотерь() throws {
        let path = file("четыре.png", quarters(80, 40))
        let made = try convert(path) { $0.depth = .palette }
        XCTAssertTrue(made.isIndexed)
        for (got, want) in zip(corners(made), [Self.red, Self.green, Self.yellow, Self.blue]) {
            assertColor(got, want, "цвета те же", tolerance: 1)
        }
    }

    func test_палитра_переход_близкоКИсходнику_иМеньшеВесом() throws {
        let path = file("переход.png", gradient(200))
        let made = try convert(path) { $0.depth = .palette }
        XCTAssertTrue(made.isIndexed)
        let source = try look(path)
        for (x, y) in [(0.1, 0.1), (0.5, 0.5), (0.9, 0.2), (0.3, 0.8)] {
            assertColor(made.color(x, y), source.color(x, y), "\(x), \(y)", tolerance: 32)
        }
        // В среднем по площадке — почти точно: это и делает рассеяние ошибки.
        func average(_ r: Result) -> [Int] {
            var sum = [0, 0, 0]
            for i in 0..<20 { for j in 0..<20 {
                let c = r.color(0.4 + Double(i) / 200, 0.4 + Double(j) / 200)
                sum[0] += c.r; sum[1] += c.g; sum[2] += c.b
            } }
            return sum.map { $0 / 400 }
        }
        for (a, b) in zip(average(made), average(source)) { XCTAssertLessThanOrEqual(abs(a - b), 4) }
    }

    /// Большое пёстрое небо и небольшой ровный круг: круг не должен идти тёмными крапинками.
    func test_палитра_ровноеМесто_безКрапинок() throws {
        let side = 400
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(gradient(200), in: CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(srgbRed: 0.33, green: 0.36, blue: 0.35, alpha: 0.9))
        context.fillEllipse(in: CGRect(x: 160, y: 160, width: 80, height: 80))
        let path = file("круг.png", context.makeImage()!)
        let source = try look(path), made = try convert(path) { $0.depth = .palette }
        var specks = 0
        for x in 185..<215 { for y in 185..<215 {
            let at = (Double(x) + 0.5) / Double(side), down = (Double(y) + 0.5) / Double(side)
            let a = source.color(at, down), b = made.color(at, down)
            if max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) > 30 { specks += 1 }
        } }
        XCTAssertEqual(specks, 0, "чужих точек в круге: \(specks) из 900")
    }

    func test_палитра_прозрачноеОстаётсяПрозрачным() throws {
        let made = try convert(file("дыра.png", quarters(80, 40, clearCorner: true))) { $0.depth = .palette }
        XCTAssertEqual(made.properties[kCGImagePropertyDepth] as? Int, 8)
        XCTAssertEqual(made.color(0.8, 0.8).a, 0)
        assertColor(made.color(0.2, 0.2), Self.red, tolerance: 1)
        let bytes = try Data(contentsOf: URL(fileURLWithPath: made.path))
        XCTAssertEqual(bytes[25], 3, "PNG с палитрой, а не полноцветный")
    }

    /// «Как в исходнике» — и после уменьшения: перерисованная картинка выходит полноцветной.
    func test_какВИсходнике_палитраИСерый_послеУменьшения() throws {
        let color = file("переход.png", gradient(200))
        let small: (inout Service.Options) -> Void = { $0.resize = .percent; $0.percent = 50 }
        let indexed = try convert(color) { $0.depth = .palette }.path
        XCTAssertTrue(try convert(indexed, small).isIndexed)
        let gray = try convert(color) { $0.depth = .gray }.path
        XCTAssertEqual(try convert(gray, small).model, "Gray")
        let holed = try convert(file("дыра.png", quarters(80, 40, clearCorner: true))) { $0.depth = .gray }.path
        let turned = try convert(holed) { $0.turn = .right }
        XCTAssertEqual(turned.model, "Gray")
        XCTAssertEqual(turned.color(0.2, 0.8).a, 0, "прозрачный угол повернулся вместе с картинкой")
    }

    func test_глубина_которойУФорматаНет_неПрименяется() throws {
        let path = file("цвет.png", quarters(80, 40))
        let made = try convert(path) { $0.format = .jpeg; $0.depth = .palette }
        assertColor(made.color(0.2, 0.2), Self.red, tolerance: 20)
    }

    // MARK: Поворот

    /// Снимок, сделанный боком: в сведениях — признак поворота. Раньше он уходил и в готовый
    /// файл, где картинка уже стоит прямо, — и снимок ложился на бок.
    func test_снимокБоком_стоитПрямо_приЛюбыхНастройках() throws {
        for orientation in 1...8 {
            let path = file("бок\(orientation).jpg", quarters(80, 40), .jpeg,
                            [kCGImagePropertyOrientation: orientation,
                             kCGImageDestinationLossyCompressionQuality: 1.0])
            let want = try look(path)
            for keeps in [true, false] {
                for (name, change) in [
                    ("только формат", { (_: inout Service.Options) in }),
                    ("половина", { $0.resize = .percent; $0.percent = 50 }),
                    ("серый → цвет тот же порядок", { $0.depth = .eight }),
                ] as [(String, (inout Service.Options) -> Void)] {
                    let made = try convert(path) { $0.keepsMetadata = keeps; change(&$0) }
                    let note = "признак \(orientation), сведения \(keeps), \(name)"
                    XCTAssertEqual(made.width > made.height, want.width > want.height, note)
                    for (got, expected) in zip(corners(made), corners(want)) {
                        assertColor(got, expected, note, tolerance: 30)
                    }
                }
            }
        }
    }

    func test_повороты_куда_сказано() throws {
        let path = file("прямо.png", quarters(80, 40))
        let r = Self.red, g = Self.green, y = Self.yellow, b = Self.blue
        for (turn, want) in [(Service.Turn.right, [b, r, g, y]), (.left, [g, y, b, r]), (.half, [y, b, r, g]),
                             (.mirror, [g, r, b, y]), (.upsideDown, [b, y, g, r])] {
            let made = try convert(path) { $0.turn = turn }
            for (got, expected) in zip(corners(made), want) { assertColor(got, expected, "\(turn)") }
        }
    }

    // MARK: Размер

    func test_точныйРазмер_счёт() {
        var options = Service.Options()
        options.resize = .exact
        let size = CGSize(width: 400, height: 200)
        XCTAssertNil(Service.newSize(for: size, options: options), "ничего не вписано")
        options.width = 100
        XCTAssertEqual(Service.newSize(for: size, options: options), CGSize(width: 100, height: 50))
        options.width = 0; options.height = 100
        XCTAssertEqual(Service.newSize(for: size, options: options), CGSize(width: 200, height: 100))
        options.width = 300; options.height = 300
        XCTAssertEqual(Service.newSize(for: size, options: options), CGSize(width: 300, height: 300))
        options.width = 400; options.height = 200
        XCTAssertNil(Service.newSize(for: size, options: options), "такой и есть")
        // Вписанное — о готовой картинке, а размер в плане — до поворота.
        options.width = 100; options.height = 50; options.turn = .right
        XCTAssertEqual(Service.newSize(for: size, options: options), CGSize(width: 50, height: 100))
    }

    func test_точныйРазмер_обрезать_поля_растянуть() throws {
        let path = file("широкая.png", quarters(400, 200))
        func made(_ mismatch: Service.Mismatch) throws -> Result {
            try convert(path) { $0.resize = .exact; $0.width = 100; $0.height = 100; $0.mismatch = mismatch }
        }
        for mismatch in Service.Mismatch.allCases {
            let result = try made(mismatch)
            XCTAssertEqual([result.width, result.height], [100, 100], "\(mismatch)")
        }
        assertColor(try made(.crop).color(0.5, 0.02), Self.green, "обрезка: картинка до самого края")
        assertColor(try made(.pad).color(0.5, 0.05), RGB(r: 255, g: 255, b: 255), "поле сверху белое")
        assertColor(try made(.pad).color(0.2, 0.4), Self.red, "картинка посередине")
        assertColor(try made(.stretch).color(0.02, 0.02), Self.red)

        let holed = file("дыра.png", quarters(400, 200, clearCorner: true))
        let padded = try convert(holed) { $0.resize = .exact; $0.width = 100; $0.height = 100; $0.mismatch = .pad }
        XCTAssertEqual(padded.color(0.5, 0.05).a, 0, "у прозрачной картинки и поля прозрачные")
    }

    func test_точныйРазмер_сПоворотом_такойКакВписан() throws {
        let made = try convert(file("а.png", quarters(400, 200))) {
            $0.resize = .exact; $0.width = 60; $0.height = 90; $0.turn = .right
        }
        XCTAssertEqual([made.width, made.height], [60, 90])
        assertColor(made.color(0.1, 0.1), Self.blue)
    }

    /// Переключатель «Разрешить увеличивать» был, а картинка оставалась прежней.
    func test_увеличение_действительноУвеличивает() throws {
        let path = file("мелкая.png", quarters(80, 40))
        let made = try convert(path) { $0.resize = .percent; $0.percent = 200; $0.allowsUpscale = true }
        XCTAssertEqual([made.width, made.height], [160, 80])
        assertColor(made.color(0.2, 0.2), Self.red)
        let exact = try convert(path) { $0.resize = .exact; $0.width = 240 }
        XCTAssertEqual([exact.width, exact.height], [240, 120])
    }

    func test_размерБокового_вПлане_какНаЭкране() throws {
        let path = file("бок.jpg", quarters(80, 40), .jpeg, [kCGImagePropertyOrientation: 6])
        XCTAssertEqual(Service.pixelSize(of: path), CGSize(width: 40, height: 80))
    }

    // MARK: DPI

    func test_dpi_вКаждомФормате_аПикселиТеЖе() throws {
        let path = file("экран.jpg", quarters(80, 40), .jpeg,
                        [kCGImagePropertyDPIWidth: 72, kCGImagePropertyDPIHeight: 72])
        for format in [Service.Format.png, .jpeg, .heic, .tiff] {
            for keeps in [true, false] {
                let made = try convert(path) { $0.format = format; $0.dpi = 300; $0.keepsMetadata = keeps }
                XCTAssertEqual(made.dpi, 300, accuracy: 0.5, "\(format), сведения \(keeps)")
                XCTAssertEqual([made.width, made.height], [80, 40])
            }
        }
    }

    func test_dpi_неЗадан_остаётсяСвой() throws {
        let path = file("печать.png", quarters(80, 40), .png,
                        [kCGImagePropertyDPIWidth: 240, kCGImagePropertyDPIHeight: 240])
        for keeps in [true, false] {
            XCTAssertEqual(try convert(path) { $0.format = .jpeg; $0.keepsMetadata = keeps }.dpi, 240, accuracy: 0.5)
        }
    }

    /// Сведения о съёмке остаются или уходят, как просили, — вместе с DPI, поворотом и цветом.
    func test_сведенияОСъёмке_остаютсяИлиУходят() throws {
        let path = file("камера.jpg", quarters(80, 40), .jpeg, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Камера-1"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifLensModel: "Объектив-2"],
        ])
        func notes(_ r: Result) -> [String?] {
            [(r.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String,
             (r.properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifLensModel] as? String]
        }
        for format in [Service.Format.jpeg, .heic, .tiff, .png] {
            let kept = try convert(path) { $0.format = format; $0.dpi = 300; $0.depth = .gray; $0.turn = .half }
            XCTAssertEqual(notes(kept), ["Камера-1", "Объектив-2"], "\(format)")
            XCTAssertEqual(kept.dpi, 300, accuracy: 0.5, "\(format)")
            XCTAssertEqual(kept.model, "Gray", "\(format)")
            let bare = try convert(path) { $0.format = format; $0.keepsMetadata = false }
            XCTAssertEqual(notes(bare), [nil, nil], "\(format)")
        }
    }

    func test_чтоСчитаетсяИзменением() {
        var options = Service.Options()
        options.format = .same
        XCTAssertFalse(Service.changesAnything(options, steps: []))
        options.dpi = 300
        XCTAssertTrue(Service.changesAnything(options, steps: []))
        options.dpi = 0; options.depth = .gray
        XCTAssertTrue(Service.changesAnything(options, steps: []))
    }

    // MARK: Куда

    func test_вПапку_иВСоседнююПанель() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .folder
        options.folder = "/Готовое"
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options, fileExists: { _ in false }),
                       "/Готовое/причал.jpg")
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options,
                                      fileExists: { $0 == "/Готовое/причал.jpg" }), "/Готовое/причал 2.jpg")
        options.destination = .otherPanel
        options.otherPanelFolder = "/Сосед"
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options, fileExists: { _ in false }),
                       "/Сосед/причал.jpg")
    }

    /// Выбрали ту же папку, где лежит оригинал, и тот же формат: затереть его нельзя.
    func test_вТуЖеПапку_оригиналНеЗатирается() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .folder
        options.folder = "/дом"
        XCTAssertEqual(Service.target(for: "/дом/причал.jpg", options: options,
                                      fileExists: { $0 == "/дом/причал.jpg" }), "/дом/причал 2.jpg")
    }

    /// «Заменить оригинал» с другим форматом кладёт файл рядом — и затирал чужой с тем же именем.
    func test_заменить_чужойФайлНеТрогает() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .replace
        let taken: Set<String> = ["/дом/причал.png", "/дом/причал.jpg"]
        XCTAssertEqual(Service.target(for: "/дом/причал.png", options: options, fileExists: taken.contains),
                       "/дом/причал 2.jpg")
        let steps = Service.plan(paths: ["/дом/а.png", "/дом/а.tiff"], options: options,
                                 sizeOf: { _ in nil }, fileExists: { ["/дом/а.png", "/дом/а.tiff"].contains($0) })
        XCTAssertEqual(steps.map(\.target), ["/дом/а.jpg", "/дом/а 2.jpg"])
        XCTAssertEqual(Service.target(for: "/дом/снимок.jpeg", options: options, fileExists: { _ in true }),
                       "/дом/снимок.jpeg", "jpeg и jpg — один формат: это замена, а не второй файл")
    }

    /// Диск Mac не отличает «Фото.jpg» от «фото.jpg»: второй снимок лёг бы поверх первого.
    func test_именаОтличаютсяТолькоРегистром_второйНеСъедаетПервый() {
        var options = Service.Options()
        options.format = .jpeg
        options.destination = .folder
        options.folder = "/Готовое"
        let steps = Service.plan(paths: ["/дом/Фото.png", "/дом/фото.tiff"], options: options,
                                 sizeOf: { _ in nil }, fileExists: { _ in false })
        XCTAssertEqual(steps.map(\.target), ["/Готовое/Фото.jpg", "/Готовое/фото 2.jpg"])
    }

    // MARK: Память

    func test_окноОткрывается_безМеста_которогоСейчасНет() {
        let name = "fcxl-convert-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var options = Service.Options()
        options.destination = .otherPanel
        ImageConvertMemory.save(options, to: defaults)
        XCTAssertEqual(ImageConvertMemory.opening(otherPanel: nil, from: defaults).destination, .beside)
        let there = ImageConvertMemory.opening(otherPanel: "/Сосед", from: defaults)
        XCTAssertEqual(there.destination, .otherPanel)
        XCTAssertEqual(there.otherPanelFolder, "/Сосед")

        options.destination = .folder
        options.folder = "/Volumes/Флешка/Готовое"
        ImageConvertMemory.save(options, to: defaults)
        XCTAssertEqual(ImageConvertMemory.opening(otherPanel: nil, from: defaults, folderExists: { _ in false })
            .destination, .beside, "флешку вынули")
        XCTAssertEqual(ImageConvertMemory.opening(otherPanel: nil, from: defaults, folderExists: { _ in true })
            .destination, .folder)
    }

    func test_настройкиЗапоминаются_кромеОпасных() {
        let name = "fcxl-convert-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(ImageConvertMemory.load(from: defaults), Service.Options(), "первый раз — обычные")

        var options = Service.Options()
        options.format = .png; options.depth = .palette; options.resize = .exact
        options.width = 1920; options.dpi = 300; options.destination = .folder; options.folder = "/Готовое"
        ImageConvertMemory.save(options, to: defaults)
        XCTAssertEqual(ImageConvertMemory.load(from: defaults), options)

        options.turn = .right
        options.destination = .replace
        options.otherPanelFolder = "/Сосед"
        ImageConvertMemory.save(options, to: defaults)
        let next = ImageConvertMemory.load(from: defaults)
        XCTAssertEqual(next.turn, .none, "следующую пачку никто поворачивать не просил")
        XCTAssertEqual(next.destination, .beside, "и затирать оригиналы — тоже")
        XCTAssertNil(next.otherPanelFolder)
        XCTAssertEqual(next.depth, .palette)
    }

    func test_памятьОтДругойСборки_неЛомаетОкно() {
        let name = "fcxl-convert-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(Data(#"{"format":"webp","dpi":150}"#.utf8), forKey: ImageConvertMemory.key)
        let options = ImageConvertMemory.load(from: defaults)
        XCTAssertEqual(options.format, .jpeg, "незнакомый формат — обычный")
        XCTAssertEqual(options.dpi, 150, "остальное прочитано")
        XCTAssertTrue(DefaultStyle.isPersonal(ImageConvertMemory.key), "папка человека — не умолчание для всех")
    }

    // MARK: Окно

    /// Снимки окна в обеих темах — смотреть глазами (`FCXL_LOOK_DIR`).
    @MainActor
    func test_окно_строится_вОбеихТемах() throws {
        let paths = [file("Причал.png", quarters(400, 200)), file("Маяк.jpg", quarters(300, 300), .jpeg)]
        var exact = Service.Options()
        exact.format = .png; exact.depth = .palette; exact.resize = .exact
        exact.width = 1920; exact.height = 1080; exact.dpi = 300
        exact.destination = .folder; exact.folder = NSHomeDirectory() + "/Pictures/Готовое"
        var neighbour = Service.Options()
        neighbour.resize = .percent; neighbour.destination = .otherPanel
        neighbour.otherPanelFolder = "/Volumes/Архив/Снимки"
        var side = Service.Options()
        side.resize = .fit
        for (name, options) in [("точный", exact), ("сосед", neighbour), ("обычный", side)] {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let view = ImageConvertDialogView(session: FCXLDialogSession<Service.Options>(), paths: paths,
                                                  options: options)
                    .frame(width: 640, height: 720)
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 640, height: 720)
                let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: appearance)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let picture = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                XCTAssertGreaterThan(picture.count, 10_000, "окно не пустое")
                if let look = ProcessInfo.processInfo.environment["FCXL_LOOK_DIR"] {
                    let dark = appearance == .darkAqua ? "тёмная" : "светлая"
                    try picture.write(to: URL(fileURLWithPath: look)
                        .appendingPathComponent("картинки-\(name)-\(dark).png"))
                }
            }
        }
    }
}
