#include "fcxl/compare/dir_diff.h"

#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "fcxl/compare/file_diff.h"
#include "fcxl/filesystem/tree_walk.h"
#include "fcxl/search/name_match.h"

namespace fcxl::compare {
namespace {

// Относительные пути дерева — по составленной (NFC) форме имени. macOS хранит имя в той форме,
// в какой его записали: Finder и всё, что пишет через Cocoa, — разложенной («ё» = «е» + U+0308),
// терминал и другие системы — составленной. Имя на экране одно, байты разные, и при побайтовом
// сравнении один и тот же файл выходил «только слева» плюс «только справа». Значение — путь, как
// он записан на этой стороне: по нему и открывается файл.
using PathsByName = std::map<std::string, std::filesystem::path>;

struct Tree {
    PathsByName paths;
    /// Папки, которые не открылись (или открылись не до конца), — тоже по составленной форме.
    PathsByName unread;
};

auto collect_relative_paths(const std::filesystem::path& root) -> common::Result<Tree> {
    Tree tree;
    std::error_code ec;
    fs::TreeWalk walk(root, ec);
    if (ec) {
        return common::Error::make(common::ErrorCode::IOError,
                                   "Directory traversal error: " + ec.message(),
                                   root.string());
    }

    for (; !walk.at_end(); walk.next()) {
        // По строке, без диска: путь обхода всегда начинается с корня. relative() ходил на диск —
        // разворачивал ярлыки (ярлык назывался путём того, на что указывает) и бросал исключение,
        // если путь не разрешался (ярлык сам на себя, облако без ответа), и Totum падал.
        auto relative = walk.entry().path().lexically_relative(root);
        // Два имени одной формы рядом (бывает только не на APFS) — остаются оба, второе под
        // своими байтами.
        if (!tree.paths.emplace(search::to_composed_form(relative.string()), relative).second) {
            tree.paths.emplace(relative.string(), relative);
        }
    }
    for (const auto& folder : walk.unread()) {
        const auto relative = folder.lexically_relative(root);
        tree.unread.emplace(search::to_composed_form(relative.string()), relative);
    }
    return tree;
}

/// Эта ли запись — папка из @p unread или лежит в одной из них.
auto is_unseen(const std::string& name, const PathsByName& unread) -> bool {
    if (unread.empty()) return false;
    for (std::size_t end = name.find('/'); end != std::string::npos; end = name.find('/', end + 1)) {
        if (unread.contains(name.substr(0, end))) return true;
    }
    return unread.contains(name);
}

auto files_are_same_size(const std::filesystem::path& a, const std::filesystem::path& b) -> bool {
    std::error_code ec;
    const auto size_a = std::filesystem::file_size(a, ec);
    if (ec) return false;
    const auto size_b = std::filesystem::file_size(b, ec);
    if (ec) return false;
    return size_a == size_b;
}

auto files_have_same_content(const std::filesystem::path& a,
                             const std::filesystem::path& b) -> bool {
    FileDiff diff;
    auto result = diff.are_identical(a.string(), b.string());
    return result.has_value() && result.value();
}

}  // namespace

auto DirDiff::compare(std::string_view dir_a, std::string_view dir_b, bool by_content)
    -> common::Result<std::vector<DirDiffEntry>> {
    const std::filesystem::path root_a(dir_a);
    const std::filesystem::path root_b(dir_b);

    std::error_code ec;
    if (!std::filesystem::is_directory(root_a, ec)) {
        return common::Error::make(common::ErrorCode::NotADirectory,
                                   "Not a directory", root_a.string());
    }
    if (!std::filesystem::is_directory(root_b, ec)) {
        return common::Error::make(common::ErrorCode::NotADirectory,
                                   "Not a directory", root_b.string());
    }

    unread_folders_.clear();
    auto tree_a = collect_relative_paths(root_a);
    if (!tree_a.has_value()) return tree_a.error();

    auto tree_b = collect_relative_paths(root_b);
    if (!tree_b.has_value()) return tree_b.error();

    const auto& paths_a = tree_a.value().paths;
    const auto& paths_b = tree_b.value().paths;

    // Чего не видно на одной стороне, о том нечего сказать и на другой: ответ «только справа»
    // значил бы «слева этого нет», а его там просто не дали посмотреть. Раньше обход на такой
    // папке кончался целиком, и всё остальное дерево второй стороны выходило «только справа».
    PathsByName unread = tree_a.value().unread;
    unread.insert(tree_b.value().unread.begin(), tree_b.value().unread.end());
    for (const auto& [_, folder] : unread) unread_folders_.push_back(folder);

    // Merge all unique names
    std::set<std::string> all_names;
    for (const auto& [name, _] : paths_a) all_names.insert(name);
    for (const auto& [name, _] : paths_b) all_names.insert(name);

    std::vector<DirDiffEntry> result;
    result.reserve(all_names.size());

    for (const auto& name : all_names) {
        if (is_unseen(name, unread)) continue;
        const auto found_a = paths_a.find(name);
        const auto found_b = paths_b.find(name);
        const bool in_a = found_a != paths_a.end();
        const bool in_b = found_b != paths_b.end();

        DirDiffEntry entry;
        // Написание левой стороны: APFS находит файл по любой форме имени, так что этим путём
        // открывается и правый.
        entry.relative_path = in_a ? found_a->second : found_b->second;

        if (in_a && !in_b) {
            entry.status = DirEntryStatus::LeftOnly;
            entry.is_directory = std::filesystem::is_directory(root_a / found_a->second, ec);
        } else if (!in_a && in_b) {
            entry.status = DirEntryStatus::RightOnly;
            entry.is_directory = std::filesystem::is_directory(root_b / found_b->second, ec);
        } else {
            // Both exist — each side opened by its own spelling
            const auto full_a = root_a / found_a->second;
            const auto full_b = root_b / found_b->second;
            entry.is_directory = std::filesystem::is_directory(full_a, ec);

            if (entry.is_directory) {
                entry.status = DirEntryStatus::Same;
            } else if (by_content) {
                entry.status = files_have_same_content(full_a, full_b)
                                   ? DirEntryStatus::Same
                                   : DirEntryStatus::Different;
            } else {
                entry.status = files_are_same_size(full_a, full_b)
                                   ? DirEntryStatus::Same
                                   : DirEntryStatus::Different;
            }
        }

        result.push_back(std::move(entry));
    }

    // Sort: directories first, then by path
    std::sort(result.begin(), result.end(), [](const DirDiffEntry& a, const DirDiffEntry& b) {
        if (a.is_directory != b.is_directory) return a.is_directory;
        return a.relative_path < b.relative_path;
    });

    return result;
}

}  // namespace fcxl::compare
