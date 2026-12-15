import Foundation

/// Редактор, в котором лежит текст открытой вкладки (Monaco в окне F4).
///
/// Обе операции идут в одну очередь страницы: текст, спрошенный после `show`, — уже новый,
/// спрошенный до — ещё прежний. На этом держится учёт, чей текст пришёл.
@MainActor
protocol EditorTextSurface: AnyObject {
    /// Текст, что сейчас в редакторе. `nil` — редактор не ответил: ещё не готов или страница
    /// упала. Пустая строка — это пустой текст, а не ошибка.
    func currentText() async -> String?
    /// Положить в редактор текст вкладки.
    func show(_ text: String, language: String)
    /// Файл вкладки читается — над листом «Загрузка…».
    func beginLoading()
}

/// Чей текст где лежит в окне редактора с вкладками.
///
/// Раньше окно держало номер открытой вкладки и спрашивало у редактора текст «для неё», а
/// ответ приходил позже — когда номер уже показывал на другую вкладку. Так текст одного файла
/// уходил в другой, правки пропадали при закрытии соседней вкладки, а ⌘S во время загрузки
/// записывал в новый файл текст прежнего. Здесь вкладка узнаётся по ПУТИ, ответ редактора
/// приписывается той вкладке, чей текст был в редакторе в миг вопроса, а действия над
/// вкладками идут по одному.
@MainActor
final class EditorTabBook {
    struct Tab {
        let path: String
        var source: EditorDocumentSource
        var content: String = ""
        var lastSaved: String = ""
        var language: String = "plaintext"
        /// How the file's bytes were written — encoding and byte-order mark — so a save writes
        /// it back the same way instead of silently converting everything to UTF-8.
        var encoding: TextFileEncoding = .utf8
        /// Set when a save couldn't write the file's own bytes back: it didn't load, or its
        /// text is damaged under a byte-order mark. The file is shown as it reads, with "�"
        /// where it's broken, and saving is blocked so the shown text never overwrites it.
        var isReadOnly: Bool = false
        /// For a file opened from an archive: true once its temp copy has been saved and thus
        /// differs from the archive. Drives the "update archive?" prompt on close (TC-style).
        var archiveNeedsUpdate: Bool = false
        /// Файл прочитан в `content`. Пустой `content` — это пустой файл или стёртый текст, а
        /// не «ещё не читали»: такую вкладку нельзя перечитывать с диска поверх правки.
        var isLoaded: Bool = false
        var isDirty: Bool { content != lastSaved }
        var fileName: String { (path as NSString).lastPathComponent }
    }

    /// Что писать в файл при сохранении.
    enum SaveText: Equatable {
        case text(String)
        /// Файл вкладки ещё не прочитан (или не прочёлся) — сохранять нечего.
        case notLoaded
        /// Редактор не отдал текст — писать нельзя: вышел бы пустой или старый файл.
        case editorSilent
    }

    typealias Decoded = (text: String, encoding: TextFileEncoding, decodable: Bool)

    var tabs: [Tab] = []
    var activeIndex = 0
    /// Путь вкладки, чей текст сейчас в редакторе. `nil` — в редакторе не вкладка: её файл
    /// ещё читается или не прочёлся.
    private(set) var editorHolds: String?
    /// Что-то в учёте сменилось — окну перерисовать вкладки и заголовок.
    var onChange: (() -> Void)?
    /// Файл открытой вкладки не прочёлся — окну показать причину.
    var onLoadFailed: ((Error) -> Void)?

    private unowned let surface: EditorTextSurface
    private let read: (String) async -> Result<Decoded, Error>
    private var reading: Set<String> = []
    private var queue: Task<Void, Never>?

    init(surface: EditorTextSurface, read: @escaping (String) async -> Result<Decoded, Error>) {
        self.surface = surface
        self.read = read
    }

    var active: Tab? { tabs.indices.contains(activeIndex) ? tabs[activeIndex] : nil }

    func index(of path: String) -> Int? { tabs.firstIndex { $0.path == path } }

    /// Есть что терять: несохранённая вкладка или правка, сохранённая во временную копию, но
    /// не дошедшая до архива.
    var hasUnsaved: Bool { tabs.contains { $0.isDirty || $0.archiveNeedsUpdate } }

    /// Действия над вкладками — по одному: ответ редактора не обгонит следующее действие.
    @discardableResult
    func perform(_ work: @escaping @MainActor (EditorTabBook) async -> Void) -> Task<Void, Never> {
        let previous = queue
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await work(self)
        }
        queue = task
        return task
    }

    /// Текст из редактора — в ту вкладку, чей он. `false` — редактор не ответил.
    @discardableResult
    func captureEditorText() async -> Bool {
        guard let path = editorHolds else { return true }
        guard let text = await surface.currentText() else { return false }
        if let i = index(of: path) { tabs[i].content = text }
        return true
    }

    /// Открыть файл: уже открытый — перейти к нему, новый — новой вкладкой.
    @discardableResult
    func open(path: String, source: EditorDocumentSource, language: String) -> Task<Void, Never> {
        perform { book in
            await book.captureEditorText()
            if let existing = book.index(of: path) {
                book.activeIndex = existing
            } else {
                book.tabs.append(Tab(path: path, source: source, language: language))
                book.activeIndex = book.tabs.count - 1
            }
            book.showActive()
        }
    }

    /// Перейти на вкладку (номер — на миг щелчка).
    @discardableResult
    func select(path: String) -> Task<Void, Never> {
        perform { book in
            guard let target = book.index(of: path), target != book.activeIndex else { return }
            await book.captureEditorText()
            guard let target = book.index(of: path) else { return }
            book.activeIndex = target
            book.showActive()
        }
    }

    /// Убрать вкладку из учёта. Открытая — на её место встаёт соседняя; закрыли другую —
    /// открытая остаётся открытой, и редактор не трогается.
    func remove(path: String) {
        guard let i = index(of: path) else { return }
        let wasActive = i == activeIndex
        let activePath = active?.path
        tabs.remove(at: i)
        reading.remove(path)
        if editorHolds == path { editorHolds = nil }
        guard !tabs.isEmpty else { activeIndex = 0; onChange?(); return }
        if wasActive {
            activeIndex = min(i, tabs.count - 1)
            showActive()
        } else if let activePath, let kept = index(of: activePath) {
            activeIndex = kept
            onChange?()
        }
    }

    /// Текст вкладки для сохранения — её собственный, а не тот, что случился в редакторе.
    func textForSaving(path: String) async -> SaveText {
        guard let i = index(of: path), tabs[i].isLoaded else { return .notLoaded }
        if editorHolds == path {
            guard await captureEditorText() else { return .editorSilent }
        }
        guard let now = index(of: path) else { return .notLoaded }
        return .text(tabs[now].content)
    }

    /// Вкладку сохранили: записанный текст — её «сохранённый».
    func markSaved(path: String, text: String) {
        guard let i = index(of: path) else { return }
        tabs[i].lastSaved = text
        tabs[i].content = text
        onChange?()
    }

    /// Открытую вкладку — в редактор: прочитанную — сразу, нет — сначала прочитать.
    private func showActive() {
        guard let tab = active else { return }
        editorHolds = nil
        if tab.isLoaded {
            surface.show(tab.content, language: tab.language)
            editorHolds = tab.path
        } else {
            surface.beginLoading()
            load(tab.path)
        }
        onChange?()
    }

    /// Чтение файла — не в очереди действий: долгий сетевой файл не держит переход на другие
    /// вкладки. Прочитанное ложится в свою вкладку; в редактор — только если она всё ещё
    /// открыта и в редакторе ничего другого не появилось.
    private func load(_ path: String) {
        guard !reading.contains(path) else { return }
        reading.insert(path)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.read(path)
            guard self.reading.remove(path) != nil, let i = self.index(of: path) else { return }
            let isShown = i == self.activeIndex && self.editorHolds == nil
            switch result {
            case .success(let decoded):
                self.tabs[i].content = decoded.text
                self.tabs[i].lastSaved = decoded.text
                self.tabs[i].encoding = decoded.encoding
                self.tabs[i].isReadOnly = !decoded.decodable
                self.tabs[i].isLoaded = true
                if isShown {
                    self.surface.show(decoded.text, language: self.tabs[i].language)
                    self.editorHolds = path
                }
            case .failure(let error):
                self.tabs[i].isReadOnly = true
                if isShown { self.onLoadFailed?(error) }
            }
            self.onChange?()
        }
    }
}
