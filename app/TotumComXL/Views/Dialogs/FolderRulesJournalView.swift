import SwiftUI

/// Что автоматические правила сделали сами — с «Показать» и «Вернуть».
struct FolderRulesJournalView: View {
    let session: FCXLDialogSession<String>
    let journal: FolderRuleJournal
    let ops: FileOperationsService

    @State private var entries: [FolderRuleJournal.Entry] = []
    @State private var busy: UUID?
    @AppStorage(PanelAppearanceSettings.accentColorHexKey) private var accentColorHex: String = ""
    private var accent: Color { PanelAppearanceSettings.swiftUIColor(from: accentColorHex, fallback: .purple) }

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        VStack(spacing: 0) {
            FCXLDialogHeader(title: L("rules.journal.title"), icon: "list.bullet.rectangle")
            Text(L("rules.journal.subtitle"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

            Group {
                if entries.isEmpty {
                    VStack {
                        Spacer()
                        Text(L("rules.journal.empty")).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in row(entry) }
                        }
                    }
                }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            FCXLDialogMultiButtonBar(buttons: [
                FCXLDialogBarButton(title: L("button.close"), role: .primary) { session.cancel() },
            ])
        }
        .onAppear { entries = journal.entries() }
    }

    @ViewBuilder
    private func row(_ entry: FolderRuleJournal.Entry) -> some View {
        let outcome = entry.outcome
        let shown = outcome.result.isEmpty ? outcome.source : outcome.result
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Self.time.string(from: entry.date))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(outcome.ruleName).font(.system(size: 11, weight: .medium))
                    Text(L("rules.action.\(outcome.kind.rawValue)"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text((outcome.source as NSString).lastPathComponent)
                    .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                if !outcome.result.isEmpty, outcome.result != outcome.source {
                    Text("→ " + (outcome.result as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                if let error = outcome.error {
                    Text(error).font(.system(size: 11)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if entry.reverted {
                Text(L("rules.journal.reverted")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                Button(L("rules.journal.show")) { session.finish(shown) }
                    .buttonStyle(FCXLToolbarButtonStyle())
                    .disabled(!FileManager.default.fileExists(atPath: shown))
                Button(L("rules.journal.revert")) { revert(entry) }
                    .buttonStyle(FCXLToolbarButtonStyle())
                    .disabled(FolderRuleJournal.undoRecord(for: entry) == nil || busy != nil)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        Divider().padding(.leading, 12)
    }

    private func revert(_ entry: FolderRuleJournal.Entry) {
        busy = entry.id
        Task { @MainActor in
            defer { busy = nil; entries = journal.entries() }
            do {
                try await journal.revert(entry.id, ops: ops)
            } catch {
                DialogService.shared.showOperationError(title: L("rules.journal.title"), error: error)
            }
        }
    }
}
