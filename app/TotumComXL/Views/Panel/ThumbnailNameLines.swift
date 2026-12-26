import AppKit

/// Имя под значком — как в Finder: до двух строк, перенос по словам (длинное слово рвётся
/// по буквам), а не влезло и в две — вторая строка держит конец имени с многоточием посередине:
/// «8_Химия_grig / orovich…_ros.pdf». Расширение так остаётся видно.
///
/// Строки разбиваются здесь, а не полем: поле умеет либо переносить, либо резать одну строку
/// посередине, но не то и другое сразу. Готовый текст — строки через перевод строки, у каждой
/// свой абзац; поле только рисует.
enum ThumbnailNameLines {

    struct Result {
        /// Текст для поля: строки через перевод строки.
        let text: NSAttributedString
        /// Ширина каждой показанной строки — под ней плашка выделения.
        let lineWidths: [CGFloat]
        /// Высота показанных строк.
        let height: CGFloat
        /// Имя не влезло целиком — посередине последней строки многоточие.
        let truncated: Bool
    }

    /// `folder` — подпапка файла («Ветвь», находки в панели): она занимает последнюю строку, имени
    /// достаётся на одну меньше. Высота клетки от этого не меняется. Строка всего одна — путь
    /// перед именем, укороченный с начала.
    static func layout(_ name: NSAttributedString, folder: NSAttributedString? = nil, width: CGFloat,
                       maxLines: Int = 2) -> Result {
        let width = max(width, 1)
        let maxLines = max(maxLines, 1)
        if let folder, folder.length > 0, name.length > 0 {
            return maxLines > 1 ? withFolderLine(name, folder: folder, width: width, maxLines: maxLines)
                                : inOneLine(name, folder: folder, width: width)
        }
        guard name.length > 0 else {
            return Result(text: NSAttributedString(), lineWidths: [], height: 0, truncated: false)
        }

        // Разметка по словам на нужную ширину — откуда начинается каждая строка.
        let storage = NSTextStorage(attributedString: name)
        let whole = NSRange(location: 0, length: storage.length)
        storage.addAttribute(.paragraphStyle, value: style(.byWordWrapping), range: whole)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        var starts: [Int] = []
        var lineHeight: CGFloat = 0
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { rect, _, _, glyphs, _ in
            starts.append(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).location)
            lineHeight = max(lineHeight, rect.height)
        }
        if starts.isEmpty { starts = [0] }
        let truncated = starts.count > maxLines
        let shownStarts = Array(starts.prefix(maxLines))

        let text = NSMutableAttributedString()
        var widths: [CGFloat] = []
        for (index, start) in shownStarts.enumerated() {
            let last = index == shownStarts.count - 1
            // Последняя показанная строка — весь остаток имени: поле само сократит его посередине.
            let end = last ? name.length : shownStarts[index + 1]
            let line = NSMutableAttributedString(attributedString: name.attributedSubstring(
                from: NSRange(location: start, length: end - start)))
            trimTrailingSpaces(line)
            let mode: NSLineBreakMode = last && truncated ? .byTruncatingMiddle : .byTruncatingTail
            line.addAttribute(.paragraphStyle, value: style(mode), range: NSRange(location: 0, length: line.length))
            widths.append(min(width, line.size().width.rounded(.up)))
            if index > 0 {
                // Перевод строки — в оформлении предыдущей строки: той же высоты.
                let attrs = text.length > 0 ? text.attributes(at: text.length - 1, effectiveRange: nil) : [:]
                text.append(NSAttributedString(string: "\n", attributes: attrs))
            }
            text.append(line)
        }
        if lineHeight <= 0, let font = name.attribute(.font, at: 0, effectiveRange: nil) as? NSFont {
            lineHeight = layout.defaultLineHeight(for: font)
        }
        return Result(text: text, lineWidths: widths, height: lineHeight * CGFloat(shownStarts.count),
                      truncated: truncated)
    }

    private static func withFolderLine(_ name: NSAttributedString, folder: NSAttributedString, width: CGFloat,
                                       maxLines: Int) -> Result {
        let top = layout(name, width: width, maxLines: maxLines - 1)
        let line = NSMutableAttributedString(attributedString: folder)
        // У длинного пути важнее конец: ближайшая к файлу папка.
        line.addAttribute(.paragraphStyle, value: style(.byTruncatingHead),
                          range: NSRange(location: 0, length: line.length))
        let text = NSMutableAttributedString(attributedString: top.text)
        text.append(NSAttributedString(string: "\n", attributes: text.attributes(at: text.length - 1,
                                                                                effectiveRange: nil)))
        text.append(line)
        let lineHeight = top.height / CGFloat(max(top.lineWidths.count, 1))
        return Result(text: text, lineWidths: top.lineWidths + [min(width, line.size().width.rounded(.up))],
                      height: top.height + lineHeight, truncated: top.truncated)
    }

    private static func inOneLine(_ name: NSAttributedString, folder: NSAttributedString,
                                  width: CGFloat) -> Result {
        // В оформлении имени: строка одна, и папка в ней — его начало.
        let path = NSMutableAttributedString(string: folder.string + "/",
                                             attributes: name.attributes(at: 0, effectiveRange: nil))
        let folderLength = path.length
        path.append(name)
        let shown = MarqueeTextField.truncatedToFit(path, width: width, folderLength: folderLength)
        let line = layout(shown, width: width, maxLines: 1)
        return Result(text: line.text, lineWidths: line.lineWidths, height: line.height,
                      truncated: shown.length != path.length)
    }

    private static func style(_ mode: NSLineBreakMode) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = mode
        return style
    }

    private static func trimTrailingSpaces(_ line: NSMutableAttributedString) {
        let text = line.string as NSString
        var end = text.length
        while end > 0, let scalar = Unicode.Scalar(text.character(at: end - 1)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            end -= 1
        }
        if end < text.length { line.deleteCharacters(in: NSRange(location: end, length: text.length - end)) }
    }
}
