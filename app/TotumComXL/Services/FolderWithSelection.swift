import Foundation

/// «Создать папку» при выделенных файлах: новая папка сразу забирает их к себе.
///
/// Здесь — только решения: где это можно, что переезжает, о чём спросить. Сам перенос идёт
/// общей дорогой копирования и перемещения (`performTransfer`): с окном хода, вопросом при
/// совпадении имён и отменой по ⌘Z.
@MainActor
enum FolderWithSelection {

    /// Можно ли здесь собирать файлы в новую папку: в архиве папок не создают, а корзина, полка
    /// и обзор сети — списки, а не папки.
    static func isAllowed(in vm: PanelViewModel) -> Bool {
        !vm.insideArchive && !vm.state.insideTrash && !vm.state.insideStack && !vm.state.insideNetworkBrowser
    }

    /// Что предложить переместить по F7 — только отмеченное. Файл под курсором не в счёт:
    /// курсор стоит всегда, и простое «создать папку» забирало бы того, на ком он остался.
    static func marked(in vm: PanelViewModel) -> [FileItem] {
        guard isAllowed(in: vm) else { return [] }
        return vm.items.filter { vm.selectedPaths.contains($0.path) && $0.name != ".." }
    }

    /// Полный путь новой папки. Имя бывает и дорогой — «toys/2025/фото».
    nonisolated static func path(ofNew name: String, in folder: String) -> String {
        FileOperationsService.folderComponents(of: name)
            .reduce(folder) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// Кто может переехать: папка, внутри которой создаётся новая, остаётся на месте.
    nonisolated static func movable(_ items: [FileItem], into folder: String) -> [FileItem] {
        items.filter { folder != $0.path && !folder.hasPrefix($0.path + "/") }
    }

    /// Подпись переключателя в окне; переезжать некому — переключателя нет.
    nonisolated static func question(for items: [FileItem]) -> String? {
        switch items.count {
        case 0: return nil
        case 1: return L("mkdir.moveOne", items[0].name)
        default: return L("mkdir.moveMany", items.count)
        }
    }
}
