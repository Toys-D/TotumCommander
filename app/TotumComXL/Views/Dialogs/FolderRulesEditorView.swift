import SwiftUI

/// Writing the rules: the list on the left, the chosen one opened on the right.
///
/// Order carries meaning — the first rule that matches a file takes it — so the list can be
/// rearranged and says as much, rather than sorting itself by name behind the person's back.
struct FolderRulesEditorView: View {
    let session: FCXLDialogSession<[FolderRule]>
    /// «Журнал…» — что правила сделали сами. Даёт Totum; без него кнопки нет.
    var onJournal: (() -> Void)?

    @State private var rules: [FolderRule]
    @State private var selection: UUID?
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color {
        PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple)
    }

    init(session: FCXLDialogSession<[FolderRule]>, rules: [FolderRule],
         onJournal: (() -> Void)? = nil) {
        self.session = session
        self.onJournal = onJournal
        _rules = State(initialValue: rules)
        _selection = State(initialValue: rules.first?.id)
    }

    @State private var showHelp = false

    private var chosenIndex: Int? { rules.firstIndex { $0.id == selection } }

    var body: some View {
        VStack(spacing: 0) {
            FCXLDialogHeader(title: L("rules.editor.title"), icon: "slider.horizontal.3")
                .overlay(alignment: .topTrailing) {
                    Button { showHelp.toggle() } label: {
                        Image(systemName: "questionmark.circle").font(.system(size: 17))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    // Out of the focus chain: with Full Keyboard Access on, the system draws its
                    // own ring on whatever holds focus, and the "?" would open the dialog wearing
                    // a blue square.
                    .focusable(false)
                    .help(L("rules.help.button"))
                    .fcxlPopover(isPresented: $showHelp, arrowEdge: .top) { helpContent }
                    .padding(.trailing, 20)
                    .padding(.top, 18)
                }

            HStack(spacing: 12) {
                list
                Divider()
                if let index = chosenIndex {
                    editor(for: index)
                } else {
                    VStack {
                        Spacer()
                        Text(L("rules.editor.empty"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)

            FCXLDialogButtonBar(
                primaryTitle: L("button.save"),
                primaryAction: { session.finish(FolderRules.sanitizedForSave(rules)) },
                cancelAction: { session.cancel() })
        }
        .frame(minWidth: 760, minHeight: 560)
    }

    // MARK: - Help

    /// The same words as the Help window's "Folder rules" topic — the keys are shared, so the
    /// two can never drift into describing different programs.
    private var helpContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("rules.editor.title")).font(.system(size: 15, weight: .semibold))
                Text(L("rules.help.intro")).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                helpSection("rules.help.order.title", "rules.help.order.body")
                helpSection("rules.help.head.title", "rules.help.head.body")
                helpSection("rules.help.branches.title", "rules.help.branches.body")
                helpSection("rules.help.auto.title", "rules.help.auto.body")
                helpSection("rules.help.journal.title", "rules.help.journal.body")
                helpSection("rules.help.conditions.title", "rules.help.conditions.body")
                helpSection("rules.help.tests.title", "rules.help.tests.body")
                helpSection("rules.help.actions.title", "rules.help.actions.body")
                helpSection("rules.help.destination.title", "rules.help.destination.body")
                helpSection("rules.help.masks.title", "rules.help.masks.body")
                helpSection("rules.help.apply.title", "rules.help.apply.body")
                helpSection("rules.help.safety.title", "rules.help.safety.body")
            }
            .padding(18)
            .frame(width: 430, alignment: .leading)
        }
        .frame(width: 430, height: 520)
    }

    private func helpSection(_ titleKey: String, _ bodyKey: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L(titleKey)).font(.system(size: 13, weight: .semibold))
            Text(L(bodyKey)).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - The list

    private var list: some View {
        VStack(spacing: 6) {
            // No ScrollView over nothing: with "Show scroll bars: Always" it drew a full-height
            // scroller down an empty list. The box stays; the words about + are on the right.
            Group {
                if rules.isEmpty {
                    Color.clear
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(rules) { rule in
                                let isChosen = rule.id == selection
                                HStack(spacing: 6) {
                                    FCXLSwitch(isOn: binding(for: rule.id, \.isEnabled))
                                    Text(rule.name.isEmpty ? L("rules.editor.untitled") : rule.name)
                                        .font(.system(size: 12))
                                        .lineLimit(1)
                                        .foregroundStyle(isChosen ? Color.white : .primary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(isChosen ? accent : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                                .onTapGesture { selection = rule.id }
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 6) {
                toolButton("plus", L("rules.editor.add")) {
                    var rule = FolderRule(name: L("rules.editor.untitled"))
                    rule.branches = [RuleBranch(conditions: [RuleCondition()])]
                    rules.append(rule)
                    selection = rule.id
                }
                toolButton("minus", L("rules.editor.remove")) {
                    guard let index = chosenIndex else { return }
                    rules.remove(at: index)
                    selection = rules.first?.id
                }
                .disabled(chosenIndex == nil)
                Spacer()
                toolButton("chevron.up", L("rules.editor.up")) { move(by: -1) }
                    .disabled((chosenIndex ?? 0) == 0)
                toolButton("chevron.down", L("rules.editor.down")) { move(by: 1) }
                    .disabled(chosenIndex == nil || chosenIndex == rules.count - 1)
            }
            if let onJournal {
                Button(action: onJournal) {
                    Label(L("rules.editor.journal"), systemImage: "list.bullet.rectangle")
                        .font(.system(size: 12))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(FCXLToolbarButtonStyle())
            }
        }
        .frame(width: 220)
        .padding(.vertical, 8)
    }

    private func toolButton(_ symbol: String, _ help: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                .frame(width: 22, height: 20)
        }
        .buttonStyle(FCXLToolbarButtonStyle())
        .help(help)
    }

    private func move(by offset: Int) {
        guard let index = chosenIndex else { return }
        let target = index + offset
        guard rules.indices.contains(target) else { return }
        rules.swapAt(index, target)
    }

    // MARK: - The rule

    @ViewBuilder
    private func editor(for index: Int) -> some View {
        let rule = rules[index]
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                FCXLFormCard {
                    FCXLFormRow(label: L("rules.editor.name")) {
                        FCXLDialogTextField(text: binding(index, \.name))
                    }
                    FCXLFormRow(label: L("rules.editor.folder")) {
                        FCXLDialogTextField(text: binding(index, \.folder),
                                            placeholder: L("rules.editor.folder.any"))
                        Button(L("rules.editor.choose")) {
                            if let picked = chooseFolder() { rules[index].folder = picked }
                        }
                        .buttonStyle(FCXLToolbarButtonStyle())
                    }
                    automaticRow(index)
                    FCXLToggleRow(label: L("rules.editor.includeFolders"),
                                  isOn: binding(index, \.includeFolders),
                                  showDivider: false)
                }

                ForEach(Array(rule.branches.enumerated()), id: \.element.id) { position, branch in
                    branchView(ruleIndex: index, position: position, branch: branch)
                }

                Button(L("rules.editor.addBranch")) {
                    rules[index].branches.append(RuleBranch(conditions: [RuleCondition()]))
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(accent)
                .contentShape(Rectangle())

                Text(L("rules.editor.otherwise"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                FCXLFormCard {
                    FCXLFormRow(label: L("rules.editor.doThis"),
                                showDivider: rule.otherwise != nil) {
                        FCXLDropdown(
                            selection: Binding<RuleAction.Kind?>(
                                get: { rules[index].otherwise?.kind },
                                set: { kind in
                                    guard let kind else { rules[index].otherwise = nil; return }
                                    var action = rules[index].otherwise ?? RuleAction()
                                    action.kind = kind
                                    rules[index].otherwise = action
                                }),
                            options: [(RuleAction.Kind?.none, L("rules.editor.otherwise.nothing"))]
                                + offeredKinds(for: rule).map { (Optional($0), L("rules.action.\($0.rawValue)")) })
                        Spacer()
                    }
                    if rule.otherwise != nil {
                        actionFields(Binding(
                            get: { rules[index].otherwise ?? RuleAction() },
                            set: { rules[index].otherwise = $0 }))
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    /// «Автоматически»: подпись говорит, что это значит, — или почему включить нельзя.
    @ViewBuilder
    private func automaticRow(_ index: Int) -> some View {
        let blocker = rules[index].automaticBlocker
        FCXLFormRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("rules.editor.automatic")).font(.system(size: 13))
                Text(L(blocker ?? "rules.auto.caption"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
            Spacer()
            FCXLSwitch(isOn: Binding(
                get: { rules[index].isAutomatic && blocker == nil },
                set: { rules[index].isAutomatic = $0 }))
                .disabled(blocker != nil)
        }
    }

    /// Виды действий на выбор. «На Полку» — для человека за экраном, в автоматике её нет.
    private func offeredKinds(for rule: FolderRule) -> [RuleAction.Kind] {
        RuleAction.Kind.allCases.filter { !(rule.isAutomatic && $0 == .shelf) }
    }

    @ViewBuilder
    private func branchView(ruleIndex: Int, position: Int, branch: RuleBranch) -> some View {
        let count = rules[ruleIndex].branches.count
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("rules.editor.if"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                FCXLDropdown(
                    selection: branchBinding(ruleIndex, branch.id, \.matchAll, fallback: true),
                    options: [(true, L("rules.editor.matchAll")),
                              (false, L("rules.editor.matchAny"))])
                Spacer()
                toolButton("chevron.up", L("rules.editor.up")) {
                    FolderRules.moveBranch(&rules[ruleIndex].branches, at: position, by: -1)
                }
                .disabled(position == 0)
                toolButton("chevron.down", L("rules.editor.down")) {
                    FolderRules.moveBranch(&rules[ruleIndex].branches, at: position, by: 1)
                }
                .disabled(position == count - 1)
                toolButton("minus", L("rules.editor.removeBranch")) {
                    rules[ruleIndex].branches.removeAll { $0.id == branch.id }
                }
            }

            FCXLFormCard {
                ForEach(branch.conditions) { condition in
                    conditionRow(ruleIndex: ruleIndex, branchID: branch.id, condition: condition)
                }
                FCXLFormRow {
                    Button(L("rules.editor.addCondition")) {
                        mutateBranch(ruleIndex, branch.id) { $0.conditions.append(RuleCondition()) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(accent)
                    .contentShape(Rectangle())
                    Spacer()
                }
                FCXLFormRow(label: L("rules.editor.then"), showDivider: true) {
                    FCXLDropdown(
                        selection: branchBinding(ruleIndex, branch.id, \.action.kind, fallback: .move),
                        options: offeredKinds(for: rules[ruleIndex]).map {
                            ($0, L("rules.action.\($0.rawValue)"))
                        })
                    Spacer()
                }
                actionFields(branchBinding(ruleIndex, branch.id, \.action, fallback: RuleAction()))
            }
        }
    }

    /// Поля действия — одни и те же для развилки и для «ИНАЧЕ».
    @ViewBuilder
    private func actionFields(_ action: Binding<RuleAction>) -> some View {
        switch action.wrappedValue.kind {
        case .move, .copy:
            FCXLFormRow(label: L("rules.editor.destination")) {
                FCXLDialogTextField(text: action.destination, placeholder: "/Users/…")
                Button(L("rules.editor.choose")) {
                    if let picked = chooseFolder() { action.wrappedValue.destination = picked }
                }
                .buttonStyle(FCXLToolbarButtonStyle())
            }
            FCXLFormRow(label: L("rules.editor.subfolder"), showDivider: false) {
                FCXLDialogTextField(text: action.subfolder, placeholder: "yyyy/MM")
                Text(L("rules.editor.subfolder.hint"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        case .rename:
            FCXLFormRow(label: L("rules.editor.nameMask")) {
                FCXLDialogTextField(text: action.nameMask, placeholder: "[N]")
            }
            FCXLFormRow(label: L("rules.editor.extMask"), showDivider: false) {
                FCXLDialogTextField(text: action.extMask, placeholder: "[E]")
            }
        case .tag:
            FCXLFormRow(label: L("rules.editor.tag"), showDivider: false) {
                FCXLDropdown(
                    selection: action.tag,
                    options: FinderTag.allCases.map { ($0.rawValue, $0.localizedName) })
                Spacer()
            }
        case .trash, .shelf, .unpack:
            FCXLFormRow(showDivider: false) {
                Text(L("rules.action.\(action.wrappedValue.kind.rawValue).hint"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private func conditionRow(ruleIndex: Int, branchID: UUID,
                              condition: RuleCondition) -> some View {
        let field = conditionBinding(ruleIndex, branchID, condition.id, \.field, fallback: .name)
        FCXLFormRow(showDivider: true) {
            FCXLDropdown(
                selection: Binding(
                    get: { field.wrappedValue },
                    set: { newField in
                        mutateCondition(ruleIndex, branchID, condition.id) { $0.change(to: newField) }
                    }),
                options: RuleCondition.Field.allCases.map { ($0, $0.localizedName) })

            FCXLDropdown(
                selection: conditionBinding(ruleIndex, branchID, condition.id, \.test, fallback: .matches),
                options: condition.field.tests.map { ($0, $0.localizedName) })

            switch condition.field {
            case .size, .modified, .created, .added:
                let number = conditionBinding(ruleIndex, branchID, condition.id, \.number, fallback: 0)
                FCXLDialogTextField(
                    text: Binding(get: { numberText(number.wrappedValue) },
                                  set: { number.wrappedValue = Double($0) ?? 0 }),
                    placeholder: "0")
                .frame(width: 70)
                Text(condition.field == .size ? L("unit.megabytes") : L("unit.days"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            case .kind:
                let text = conditionBinding(ruleIndex, branchID, condition.id, \.text, fallback: "")
                FCXLCheckDropdown(
                    selection: Binding(get: { RuleKind.listed(in: text.wrappedValue) },
                                       set: { text.wrappedValue = RuleKind.text($0) }),
                    options: RuleKind.allCases.map { ($0, $0.localizedName) },
                    placeholder: L("rules.kind.choose"),
                    note: rules.indices.contains(ruleIndex) && !rules[ruleIndex].includeFolders
                        ? L("rules.kind.foldersNote") : nil)
            case .tag:
                let text = conditionBinding(ruleIndex, branchID, condition.id, \.text, fallback: "")
                FCXLCheckDropdown(
                    selection: Binding(get: { FinderTag.listed(in: text.wrappedValue) },
                                       set: { text.wrappedValue = FinderTag.text($0) }),
                    options: FinderTag.allCases.map { ($0, $0.localizedName) },
                    placeholder: L("rules.kind.choose"),
                    dot: { Color(nsColor: $0.color) })
            default:
                let text = conditionBinding(ruleIndex, branchID, condition.id, \.text, fallback: "")
                FCXLDialogTextField(
                    text: Binding(
                        get: { text.wrappedValue },
                        set: { typed in
                            // An extension list tidies itself as it is typed; everything else is
                            // taken exactly as written.
                            text.wrappedValue = condition.field == .ext
                                ? FolderRules.tidiedExtensions(typed) : typed
                        }),
                    placeholder: placeholder(for: condition.field))
            }

            Button {
                mutateBranch(ruleIndex, branchID) { $0.conditions.removeAll { $0.id == condition.id } }
            } label: {
                Image(systemName: "minus").font(.system(size: 10, weight: .medium))
                    .frame(width: 20, height: 18)
            }
            .buttonStyle(FCXLToolbarButtonStyle())
        }
    }

    private func placeholder(for field: RuleCondition.Field) -> String {
        switch field {
        case .name: return "отчёт*"
        case .ext:  return ".jpg, .png"
        default:    return ""
        }
    }

    private func numberText(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    private func chooseFolder() -> String? {
        DialogService.shared.showFolderPicker(title: L("rules.editor.choose"), defaultPath: nil)
    }

    // MARK: - Branch and condition access by id

    /// Развилки и условия находятся по id, не по месту: строка, которую убирают, ещё рисуется
    /// мгновение после удаления, и обращение по старому номеру падало бы за край списка.
    private func mutateBranch(_ ruleIndex: Int, _ branchID: UUID, _ change: (inout RuleBranch) -> Void) {
        guard rules.indices.contains(ruleIndex),
              let b = rules[ruleIndex].branches.firstIndex(where: { $0.id == branchID }) else { return }
        change(&rules[ruleIndex].branches[b])
    }

    private func mutateCondition(_ ruleIndex: Int, _ branchID: UUID, _ conditionID: UUID,
                                 _ change: (inout RuleCondition) -> Void) {
        mutateBranch(ruleIndex, branchID) { branch in
            guard let c = branch.conditions.firstIndex(where: { $0.id == conditionID }) else { return }
            change(&branch.conditions[c])
        }
    }

    private func branchBinding<Value>(_ ruleIndex: Int, _ branchID: UUID,
                                      _ path: WritableKeyPath<RuleBranch, Value>,
                                      fallback: Value) -> Binding<Value> {
        Binding(
            get: {
                guard rules.indices.contains(ruleIndex),
                      let branch = rules[ruleIndex].branches.first(where: { $0.id == branchID })
                else { return fallback }
                return branch[keyPath: path]
            },
            set: { value in mutateBranch(ruleIndex, branchID) { $0[keyPath: path] = value } })
    }

    private func conditionBinding<Value>(_ ruleIndex: Int, _ branchID: UUID, _ conditionID: UUID,
                                         _ path: WritableKeyPath<RuleCondition, Value>,
                                         fallback: Value) -> Binding<Value> {
        Binding(
            get: {
                guard rules.indices.contains(ruleIndex),
                      let branch = rules[ruleIndex].branches.first(where: { $0.id == branchID }),
                      let condition = branch.conditions.first(where: { $0.id == conditionID })
                else { return fallback }
                return condition[keyPath: path]
            },
            set: { value in mutateCondition(ruleIndex, branchID, conditionID) { $0[keyPath: path] = value } })
    }

    // MARK: - Bindings

    private func binding<Value>(_ index: Int,
                                _ path: WritableKeyPath<FolderRule, Value>) -> Binding<Value> {
        Binding(get: { rules[index][keyPath: path] },
                set: { rules[index][keyPath: path] = $0 })
    }

    private func binding<Value>(for id: UUID,
                                _ path: WritableKeyPath<FolderRule, Value>) -> Binding<Value> {
        Binding(
            get: { rules.first { $0.id == id }?[keyPath: path] ?? rules[0][keyPath: path] },
            set: { value in
                guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
                rules[index][keyPath: path] = value
            })
    }
}
