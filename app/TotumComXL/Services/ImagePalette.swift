import CoreGraphics
import Foundation

/// 256 цветов из миллионов: палитра, подобранная под саму картинку.
///
/// macOS умеет записать PNG с готовой палитрой, но подбирать её не умеет, а прозрачность в
/// такой файл не пишет вовсе. Поэтому здесь: подбор (медианное сечение), рассеяние ошибки,
/// чтобы плавный переход не распался на полосы, и раздел `tRNS` с прозрачностью палитры.
enum ImagePalette {

    struct Reduced {
        let image: CGImage
        /// Непрозрачность каждого цвета палитры; пусто — прозрачного в картинке нет.
        let alphas: [UInt8]
    }

    static func reduce(_ picture: CGImage) -> Reduced? {
        let width = picture.width, height = picture.height
        let clear = picture.hasAlphaChannel
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast
                                                 : .noneSkipLast).rawValue),
              let data = context.data else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        let count = width * height
        let pixels = data.bindMemory(to: UInt8.self, capacity: count * 4)
        for i in 0..<count {
            let p = pixels + i * 4
            if !clear { p[3] = 255; continue }
            let a = Int(p[3])
            if a == 255 { continue }
            // Цвет записывается в файл без домножения на прозрачность.
            for c in 0..<3 { p[c] = a == 0 ? 0 : UInt8(min(255, (Int(p[c]) * 255 + a / 2) / a)) }
        }

        var indices = Data(count: count)
        let colors: [Color] = indices.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self).baseAddress!
            if let exact = exactColors(pixels, count, out) { return exact }
            let palette = medianCut(pixels, count)
            dither(pixels, width, height, palette, out)
            return palette
        }

        let table = colors.flatMap { [$0.r, $0.g, $0.b] }
        guard let indexed = CGColorSpace(indexedBaseSpace: space, last: colors.count - 1, colorTable: table),
              let provider = CGDataProvider(data: indices as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: width, space: indexed, bitmapInfo: [], provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let alphas = colors.map(\.a)
        return Reduced(image: image, alphas: alphas.contains { $0 < 255 } ? alphas : [])
    }

    // MARK: - Подбор

    private struct Color { var r: UInt8, g: UInt8, b: UInt8, a: UInt8 }

    /// Цветов не больше 256 — подбирать нечего: берутся как есть, без потерь.
    private static func exactColors(_ pixels: UnsafePointer<UInt8>, _ count: Int,
                                    _ out: UnsafeMutablePointer<UInt8>) -> [Color]? {
        var known: [UInt32: UInt8] = [:]
        var colors: [Color] = []
        var lastKey: UInt32 = 0, lastIndex: UInt8 = 0
        for i in 0..<count {
            let p = pixels + i * 4
            let key = UInt32(p[0]) << 24 | UInt32(p[1]) << 16 | UInt32(p[2]) << 8 | UInt32(p[3])
            if colors.isEmpty || key != lastKey {
                if let index = known[key] {
                    lastIndex = index
                } else {
                    guard colors.count < 256 else { return nil }
                    lastIndex = UInt8(colors.count)
                    known[key] = lastIndex
                    colors.append(Color(r: p[0], g: p[1], b: p[2], a: p[3]))
                }
                lastKey = key
            }
            out[i] = lastIndex
        }
        return colors
    }

    /// Клетка грубой гистограммы: сколько точек и их средний цвет.
    private struct Cell {
        var n = 0.0
        var sum = SIMD4<Double>.zero
        var mean: SIMD4<Double> { sum / n }
        /// Голос клетки при дележе палитры. Корень, а не само число точек: иначе небо на
        /// полснимка забирает почти все цвета, а небольшой ровной вещи не достаётся своего —
        /// и она идёт тёмными крапинками.
        var weight: Double { n.squareRoot() }
    }

    private struct Box {
        let range: Range<Int>
        let axis: Int
        let middle: Double
        /// Разброс цветов по самой длинной оси, помноженный на вес: кого делить первым.
        let spread: Double

        init(_ cells: [Cell], _ range: Range<Int>) {
            var n = 0.0, sum = SIMD4<Double>.zero, squares = SIMD4<Double>.zero
            for cell in cells[range] {
                n += cell.weight
                sum += cell.mean * cell.weight
                squares += cell.mean * cell.mean * cell.weight
            }
            let mean = sum / n
            let variance = squares - mean * mean * n
            var axis = 0
            for k in 1..<4 where variance[k] > variance[axis] { axis = k }
            self.range = range
            self.axis = axis
            middle = mean[axis]
            spread = range.count > 1 ? variance[axis] : 0
        }
    }

    private static func medianCut(_ pixels: UnsafePointer<UInt8>, _ count: Int) -> [Color] {
        // По пять бит на цвет и три на прозрачность.
        var histogram = [Cell](repeating: Cell(), count: 1 << 18)
        var hasHoles = false
        for i in 0..<count {
            let p = pixels + i * 4
            guard p[3] > 0 else { hasHoles = true; continue }
            let key = Int(p[3] >> 5) << 15 | Int(p[0] >> 3) << 10 | Int(p[1] >> 3) << 5 | Int(p[2] >> 3)
            histogram[key].n += 1
            histogram[key].sum += SIMD4(Double(p[0]), Double(p[1]), Double(p[2]), Double(p[3]))
        }
        var cells = histogram.filter { $0.n > 0 }
        let limit = hasHoles ? 255 : 256
        var boxes = [Box(cells, 0..<cells.count)]
        while boxes.count < limit,
              let widest = boxes.indices.max(by: { boxes[$0].spread < boxes[$1].spread }),
              boxes[widest].spread > 0 {
            let box = boxes[widest]
            let split = cells[box.range].partition { $0.mean[box.axis] > box.middle }
            // Округление могло оставить всё по одну сторону — такую коробку больше не делить.
            guard split > box.range.lowerBound, split < box.range.upperBound else { break }
            boxes[widest] = Box(cells, box.range.lowerBound..<split)
            boxes.append(Box(cells, split..<box.range.upperBound))
        }
        var centres = boxes.map { box -> SIMD4<Double> in
            var weight = 0.0, sum = SIMD4<Double>.zero
            for cell in cells[box.range] { weight += cell.weight; sum += cell.mean * cell.weight }
            return sum / weight
        }
        settle(&centres, cells)
        var colors = centres.map { centre -> Color in
            let c = centre.rounded(.toNearestOrAwayFromZero)
            return Color(r: UInt8(c[0]), g: UInt8(c[1]), b: UInt8(c[2]), a: UInt8(c[3]))
        }
        if hasHoles { colors.append(Color(r: 0, g: 0, b: 0, a: 0)) }
        return colors
    }

    /// Коробки режут цвета прямыми линиями, и сосед бывает ближе своего. Несколько раз отдать
    /// каждую клетку ближайшему цвету и сдвинуть цвет в середину своих клеток.
    private static func settle(_ centres: inout [SIMD4<Double>], _ cells: [Cell]) {
        for _ in 0..<4 {
            var weights = [Double](repeating: 0, count: centres.count)
            var sums = [SIMD4<Double>](repeating: .zero, count: centres.count)
            for cell in cells {
                let mean = cell.mean
                var best = 0, far = Double.infinity
                for (i, centre) in centres.enumerated() {
                    let d = centre - mean
                    let distance = (d * d).sum()
                    if distance < far { far = distance; best = i }
                }
                weights[best] += cell.weight
                sums[best] += mean * cell.weight
            }
            for i in centres.indices where weights[i] > 0 { centres[i] = sums[i] / weights[i] }
        }
    }

    // MARK: - Раскладка по палитре

    /// Флойд — Стейнберг: ошибка каждой точки раздаётся соседям, и в среднем цвет остаётся
    /// тем же. Прозрачность не рассеивается — края вырезанной фигуры не должны рябить.
    private static let carriedLimit: Int32 = 12

    private static func dither(_ pixels: UnsafePointer<UInt8>, _ width: Int, _ height: Int,
                               _ palette: [Color], _ out: UnsafeMutablePointer<UInt8>) {
        let colors = palette.map { SIMD4<Int32>(Int32($0.r), Int32($0.g), Int32($0.b), Int32($0.a)) }
        let hole = palette.firstIndex { $0.a == 0 }.map { UInt8($0) }
        // Ближайший цвет для каждой грубой клетки ищется один раз.
        var nearest = [Int16](repeating: -1, count: 1 << 22)
        var here = [SIMD4<Int32>](repeating: .zero, count: width + 2)
        var below = here
        for y in 0..<height {
            for x in 0..<width {
                let p = pixels + (y * width + x) * 4
                if p[3] == 0, let hole { out[y * width + x] = hole; continue }
                var want = SIMD4<Int32>(Int32(p[0]), Int32(p[1]), Int32(p[2]), Int32(p[3]))
                // Копиться без предела ошибке нельзя: где похожего цвета нет, она росла бы, пока
                // не выбросит совсем чужой, — и ровное место шло бы крапинками.
                var carried = here[x + 1] / 16
                carried.clamp(lowerBound: SIMD4(repeating: -carriedLimit),
                              upperBound: SIMD4(repeating: carriedLimit))
                want = want &+ carried
                want.clamp(lowerBound: .zero, upperBound: SIMD4(repeating: 255))
                let key = Int(want[3] >> 4) << 18 | Int(want[0] >> 2) << 12
                    | Int(want[1] >> 2) << 6 | Int(want[2] >> 2)
                var index = Int(nearest[key])
                if index < 0 {
                    var best = Int32.max
                    for (i, color) in colors.enumerated() where p[3] > 0 && color[3] > 0 {
                        let d = color &- want
                        let far = d[0] * d[0] * 2 + d[1] * d[1] * 4 + d[2] * d[2] * 3 + d[3] * d[3] * 4
                        if far < best { best = far; index = i }
                    }
                    index = max(index, 0)
                    nearest[key] = Int16(index)
                }
                out[y * width + x] = UInt8(index)
                var error = want &- colors[index]
                error[3] = 0
                here[x + 2] = here[x + 2] &+ error &* 7
                below[x] = below[x] &+ error &* 3
                below[x + 1] = below[x + 1] &+ error &* 5
                below[x + 2] = below[x + 2] &+ error
            }
            swap(&here, &below)
            for i in below.indices { below[i] = .zero }
        }
    }

    // MARK: - Прозрачность в PNG

    /// Вставить раздел `tRNS` сразу после палитры — там его место по стандарту.
    static func addingTransparency(_ alphas: [UInt8], toPNG file: Data) -> Data? {
        let bytes = [UInt8](file)
        var at = 8
        while at + 12 <= bytes.count {
            let length = bytes[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = at + 12 + length
            guard end <= bytes.count else { return nil }
            if bytes[at + 4..<at + 8].elementsEqual("PLTE".utf8) {
                let body = Array("tRNS".utf8) + alphas.prefix(length / 3)
                return Data(bytes[..<end]) + bigEndian(UInt32(body.count - 4)) + body
                    + bigEndian(crc32(body)) + Data(bytes[end...])
            }
            at = end
        }
        return nil
    }

    private static func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(~UInt32(0)) { crc, byte in
            (0..<8).reduce(crc ^ UInt32(byte)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        }
    }
}

extension CGImage {
    var hasAlphaChannel: Bool {
        switch alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: return true
        default: return false
        }
    }
}
