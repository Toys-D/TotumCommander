import AppKit
import CoreLocation
import SwiftUI

/// Сведения о видео или звуке целиком: разделы, карта места съёмки и «Скопировать сведения».
/// Одно и то же — в режиме просмотра «Инфо» и во всплывающей панели у кнопки «Сведения».
struct MediaInfoView: View {
    let path: String

    @State private var report: MediaInfoReport?
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let report {
                    if let note = report.note {
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    MediaInfoSectionsView(report: report, style: .viewer)
                    if let lat = report.latitude, let lon = report.longitude {
                        PlaceMapView(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                                     name: (path as NSString).lastPathComponent)
                    }
                    HStack {
                        Button(copied ? L("ocr.dialog.copied") : L("mediainfo.copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(report.plainText, forType: .string)
                            copied = true
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 900_000_000)
                                copied = false
                            }
                        }
                        Spacer()
                    }
                    .padding(.top, 4)
                } else {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                        .padding(.top, 30)
                }
            }
            .padding(16)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task(id: path) { await load() }
    }

    /// Заголовки большого файла на сетевом диске читаются заметно: просмотр не ждёт.
    private func load() async {
        report = nil
        let path = self.path
        let found = await Task.detached(priority: .userInitiated) { await MediaInfo.read(path: path) }.value
        guard !Task.isCancelled, self.path == path else { return }
        report = found
    }
}

/// Разделы сведений таблицей: подписи одной колонкой, значения — другой, их можно выделять.
struct MediaInfoSectionsView: View {
    enum Style {
        /// Просмотр: подписи разделов мелкие, как в сведениях о снимке.
        case viewer
        /// Окно «Свойства»: подписи разделов как у остальных карточек окна.
        case dialog
    }

    let report: MediaInfoReport
    var style: Style = .viewer

    var body: some View {
        VStack(alignment: .leading, spacing: style == .dialog ? 16 : 12) {
            ForEach(report.sections) { section in
                VStack(alignment: .leading, spacing: 6) {
                    caption(section.title)
                    FCXLFormCard {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 0) {
                            ForEach(Array(section.rows.enumerated()), id: \.offset) { index, row in
                                GridRow {
                                    Text(row.label)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: 190, alignment: .leading)
                                    Text(row.value)
                                        .font(.system(size: 12))
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 6)
                                if index < section.rows.count - 1 {
                                    Divider().gridCellColumns(2)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func caption(_ text: String) -> some View {
        switch style {
        case .viewer:
            Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        case .dialog:
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 2)
        }
    }
}
