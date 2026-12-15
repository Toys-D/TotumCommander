import AppKit
import SwiftUI

/// Шаг «Другое облако» в окне «Новое подключение»: список хранилищ, которые умеет rclone,
/// форма выбранного и вопросы, которые rclone задаёт по ходу.
///
/// Полей здесь нет ни одного своего: какие они у Mega, а какие у Koofr, рассказывает сам
/// rclone (`RcloneBackendCatalog`). Логика — в `OtherCloudModel`, тут только рисование.
struct OtherCloudView: View {

    @ObservedObject var model: OtherCloudModel
    let accent: Color

    /// Поля с вариантами, в которых человек выбрал «другое значение» и вводит своё.
    @State private var typed: Set<String> = []

    /// Пункт «другое значение» в выборе. Настоящим значением быть не может: в нём перенос строки.
    private static let other = "\n"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.stage {
            case .loading:
                section(L("rclone.other.title"))
                progress(L("rclone.other.loading"))
            case .list:
                list
            case .form, .browser, .checking:
                form
            case .question(let question):
                ask(question)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    // MARK: - Список

    private var list: some View {
        let shown = model.shown
        return VStack(alignment: .leading, spacing: 12) {
            section(L("rclone.other.title"))
            FCXLFormCard {
                FCXLFormRow(showDivider: false) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    FCXLDialogTextField(text: $model.query, placeholder: L("rclone.other.search"),
                                        focusOnAppear: true)
                }
            }
            if let trouble = model.trouble { note(trouble) }
            if shown.isEmpty {
                if model.trouble == nil { note(L("rclone.other.empty")) }
            } else {
                FCXLFormCard {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, backend in
                        BackendRow(title: backend.title, accent: accent,
                                   showDivider: index < shown.count - 1) {
                            typed = []
                            model.choose(backend)
                        }
                    }
                }
            }
            Text(L("rclone.other.hint"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private struct BackendRow: View {
        let title: String
        let accent: Color
        let showDivider: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "cloud")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        Text(title)
                            .font(.system(size: 13))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .background(hovering ? accent.opacity(0.14) : Color.clear)
                    if showDivider { Divider().padding(.leading, 14) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }

    // MARK: - Форма

    private var form: some View {
        let waiting = model.stage != .form
        return VStack(alignment: .leading, spacing: 12) {
            section(model.chosen?.title ?? "")
            let fields = model.fields
            VStack(alignment: .leading, spacing: 12) {
                FCXLFormCard {
                    FCXLFormRow(label: L("rclone.add.name"), showDivider: false) {
                        FCXLDialogTextField(text: $model.name, placeholder: "")
                    }
                }
                if !fields.isEmpty {
                    FCXLFormCard {
                        ForEach(Array(fields.enumerated()), id: \.offset) { index, option in
                            field(option, showDivider: index < fields.count - 1)
                        }
                    }
                    Text(L("rclone.other.helpNote"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Пока идёт разговор с rclone, поля не трогают: уйдёт то, что было на момент
            // нажатия. Кнопки ссылки под ними при этом живые.
            .disabled(waiting)
            switch model.stage {
            case .browser: browserCard
            case .checking: progress(L("rclone.other.checking"))
            default: EmptyView()
            }
            if let trouble = model.trouble { note(trouble) }
        }
    }

    @ViewBuilder
    private func field(_ option: RcloneOption, showDivider: Bool) -> some View {
        let label = RcloneBackendCatalog.label(for: option) + (option.isRequired ? " *" : "")
        VStack(alignment: .leading, spacing: 0) {
            if option.type == "bool" {
                FCXLToggleRow(label: label, isOn: flag(option.name), showDivider: false)
            } else {
                FCXLFormRow(label: label, showDivider: false) {
                    control(option)
                }
            }
            if !option.help.isEmpty {
                Text(Self.firstParagraph(of: option.help))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(option.help)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            }
            if showDivider { Divider().padding(.leading, 14) }
        }
    }

    @ViewBuilder
    private func control(_ option: RcloneOption) -> some View {
        let choices = RcloneBackendCatalog.choices(of: option, values: model.values)
        let current = model.values[option.name] ?? ""
        // Значение не из вариантов (или человек сам попросил «другое») — поле ввода.
        let free = typed.contains(option.name)
            || (!current.isEmpty && !choices.contains { $0.value == current })
        if choices.isEmpty || (free && !option.isExclusive) {
            FCXLDialogTextField(text: value(option.name),
                                placeholder: option.defaultValue.isEmpty
                                    ? (choices.first?.value ?? "") : option.defaultValue,
                                isSecure: option.isPassword)
            if !choices.isEmpty {
                Button {
                    typed.remove(option.name)
                    model.values[option.name] = option.defaultValue
                } label: {
                    Image(systemName: "list.bullet")
                }
                .buttonStyle(FCXLToolbarButtonStyle())
                .help(L("rclone.other.fromList"))
            }
        } else {
            Spacer(minLength: 0)
            FCXLDialogMenuPicker(
                items: Self.items(for: option, choices: choices),
                selection: Binding(
                    get: { current },
                    set: { picked in
                        if picked == Self.other {
                            typed.insert(option.name)
                            model.values[option.name] = ""
                        } else {
                            model.values[option.name] = picked
                        }
                    }),
                title: { Self.title(of: $0, in: choices) },
                chipWidth: 250)
        }
    }

    /// Пункты выбора: «не выбрано» (если поле можно оставить пустым), варианты rclone и
    /// «другое значение» (если rclone не настаивает на вариантах).
    static func items(for option: RcloneOption, choices: [RcloneOption.Choice]) -> [String] {
        var items: [String] = []
        if !choices.contains(where: { $0.value.isEmpty }),
           option.defaultValue.isEmpty, option.name != "provider" {
            items.append("")
        }
        items += choices.map(\.value)
        if !option.isExclusive { items.append(other) }
        return items
    }

    static func title(of value: String, in choices: [RcloneOption.Choice]) -> String {
        if value == other { return L("rclone.other.custom") }
        guard let choice = choices.first(where: { $0.value == value }) else {
            return value.isEmpty ? L("rclone.other.notChosen") : value
        }
        let help = firstLine(of: choice.help)
        if value.isEmpty { return help.isEmpty ? L("rclone.other.notChosen") : help }
        return help.isEmpty || help.lowercased() == value.lowercased() ? value : "\(value) — \(help)"
    }

    static func firstLine(of text: String) -> String {
        (text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// Начало подсказки — до первой пустой строки: дальше у rclone идут подробности.
    static func firstParagraph(of text: String) -> String {
        let paragraph = text.components(separatedBy: "\n\n").first ?? text
        return paragraph.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
    }

    private func value(_ name: String) -> Binding<String> {
        Binding(get: { model.values[name] ?? "" }, set: { model.values[name] = $0 })
    }

    private func flag(_ name: String) -> Binding<Bool> {
        Binding(get: { model.values[name] == "true" }, set: { model.values[name] = $0 ? "true" : "false" })
    }

    // MARK: - Вопрос rclone

    private func ask(_ question: RcloneQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section(model.chosen?.title ?? "")
            FCXLFormCard {
                FCXLFormRow {
                    Text(question.help.isEmpty ? question.name : question.help)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.vertical, 8)
                    Spacer(minLength: 0)
                }
                FCXLFormRow(showDivider: false) {
                    if question.choices.isEmpty || !question.isExclusive {
                        FCXLDialogTextField(text: $model.reply, placeholder: question.defaultValue,
                                            focusOnAppear: true, onSubmit: { model.submit() },
                                            isSecure: question.isPassword)
                    }
                    if !question.choices.isEmpty {
                        Spacer(minLength: 0)
                        FCXLDialogMenuPicker(items: question.choices.map(\.value),
                                             selection: $model.reply,
                                             title: { Self.title(of: $0, in: question.choices) },
                                             chipWidth: question.isExclusive ? 380 : 180)
                    }
                }
            }
            if model.working { progress(L("rclone.other.checking")) }
            if let trouble = model.trouble { note(trouble) }
        }
    }

    // MARK: - Мелочи

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .lineLimit(2)
    }

    private func note(_ text: String) -> some View {
        FCXLFormCard {
            FCXLFormRow(showDivider: false) {
                Text(text)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.vertical, 8)
                Spacer(minLength: 0)
            }
        }
    }

    private func progress(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var browserCard: some View {
        FCXLFormCard {
            FCXLFormRow(showDivider: false) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("rclone.add.browserOpened", model.chosen.map(RcloneBackendCatalog.connectionName(for:)) ?? ""))
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    if let link = model.link {
                        HStack(spacing: 8) {
                            Button(L("rclone.add.openAgain")) { model.openLink(link) }
                                .buttonStyle(FCXLToolbarButtonStyle())
                            Button(L("rclone.add.copyLink")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(link.absoluteString, forType: .string)
                            }
                            .buttonStyle(FCXLToolbarButtonStyle())
                        }
                    }
                }
                .padding(.vertical, 8)
                Spacer(minLength: 0)
            }
        }
    }
}
