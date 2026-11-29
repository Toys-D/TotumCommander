#pragma once

// Одиночный сжатый файл — «таблица.csv.gz», «журнал.log.bz2»: внутри не архив, а один файл.
//
// libarchive с полным набором форматов принимает текст в таком файле (таблицу CSV, журнал) за
// опись mtree: записей ноль, ошибки нет — и распаковка давала пустую папку. Для одиночного потока
// ядро разрешает только то, что в нём бывает на деле: tar (тот же .tar.gz под коротким именем),
// cpio и «сырой» поток — сам файл. А имя у сырого потока своё: имя архива без расширения сжатия,
// как у gunzip; в bzip2 и xz имени нет вовсе, а в gzip оно остаётся старым после переименования.

#include <archive.h>
#include <archive_entry.h>

#include <algorithm>
#include <array>
#include <cctype>
#include <string>
#include <string_view>

namespace fcxl::archive::detail {

inline constexpr std::array<std::string_view, 7> kSingleStreamSuffixes = {
    ".gz", ".bz2", ".xz", ".zst", ".lz4", ".lz", ".z",
};

/// Имя файла без папок.
inline auto file_name_of(std::string_view path) -> std::string_view {
    const auto slash = path.find_last_of('/');
    return slash == std::string_view::npos ? path : path.substr(slash + 1);
}

/// Длина расширения сжатия, если файл — одиночный поток; 0 — если нет: другое расширение,
/// tar под ним («.tar.gz»), или от имени, кроме расширения, ничего не остаётся.
inline auto single_stream_suffix_length(std::string_view path) -> std::size_t {
    std::string lower(file_name_of(path));
    std::transform(lower.begin(), lower.end(), lower.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    for (const auto suffix : kSingleStreamSuffixes) {
        if (lower.size() <= suffix.size() ||
            lower.compare(lower.size() - suffix.size(), suffix.size(), suffix) != 0) {
            continue;
        }
        const std::string_view stem(lower.data(), lower.size() - suffix.size());
        constexpr std::string_view kTar = ".tar";
        const bool tar_inside = stem.size() >= kTar.size() &&
                                stem.compare(stem.size() - kTar.size(), kTar.size(), kTar) == 0;
        return tar_inside ? 0 : suffix.size();
    }
    return 0;
}

inline auto is_single_stream(std::string_view path) -> bool {
    return single_stream_suffix_length(path) > 0;
}

/// Форматы, которые читатель распознаёт в этом файле.
inline auto enable_read_formats(struct archive* reader, std::string_view path) -> int {
    if (!is_single_stream(path)) {
        return archive_read_support_format_all(reader);
    }
    int status = archive_read_support_format_tar(reader);
    if (status < ARCHIVE_OK) {
        return status;
    }
    status = archive_read_support_format_cpio(reader);
    if (status < ARCHIVE_OK) {
        return status;
    }
    return archive_read_support_format_raw(reader);
}

/// Прочитанное — сам сжатый файл, а не архив внутри него.
inline auto is_raw_stream(struct archive* reader) -> bool {
    return (archive_format(reader) & ARCHIVE_FORMAT_BASE_MASK) == ARCHIVE_FORMAT_RAW;
}

/// Путь записи. У сырого потока — имя архива без расширения сжатия.
inline auto entry_pathname(struct archive* reader, struct archive_entry* entry,
                           std::string_view archive_path) -> std::string {
    if (is_raw_stream(reader)) {
        const auto name = file_name_of(archive_path);
        const auto suffix = single_stream_suffix_length(archive_path);
        if (suffix > 0) {
            return std::string(name.substr(0, name.size() - suffix));
        }
    }
    const char* raw = archive_entry_pathname(entry);
    return raw == nullptr ? std::string() : std::string(raw);
}

} // namespace fcxl::archive::detail
