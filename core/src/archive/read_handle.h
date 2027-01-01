#pragma once

// Открыть архив на чтение через libarchive: фильтры и форматы — по правилам single_stream.h.

#include "single_stream.h"

#include "fcxl/common/error.h"

#include <archive.h>
#include <archive_entry.h>

#include <filesystem>
#include <memory>
#include <string>
#include <string_view>

namespace fcxl::archive::detail {

using ArchiveReadPtr = std::unique_ptr<struct archive, decltype(&archive_read_free)>;

inline auto archive_failure(std::string details, const std::string& path, struct archive* handle)
    -> common::Error {
    const char* reason = handle == nullptr ? nullptr : archive_error_string(handle);
    if (reason != nullptr && reason[0] != '\0') {
        details += ": ";
        details += reason;
    }
    return common::Error::make(common::ErrorCode::ArchiveError, std::move(details), path);
}

inline auto open_for_reading(std::string_view path) -> common::Result<ArchiveReadPtr> {
    if (path.empty()) {
        return common::Error::make(common::ErrorCode::InvalidArgument, "Archive path cannot be empty");
    }
    const std::string archive_path(path);
    std::error_code ec;
    if (!std::filesystem::exists(archive_path, ec)) {
        return common::Error::make(ec ? common::ErrorCode::IOError : common::ErrorCode::NotFound,
                                   ec ? "Failed to access archive path" : "Archive does not exist",
                                   archive_path);
    }
    ArchiveReadPtr reader(archive_read_new(), &archive_read_free);
    if (!reader) {
        return common::Error::make(common::ErrorCode::ArchiveError, "Failed to allocate archive reader",
                                   archive_path);
    }
    if (archive_read_support_filter_all(reader.get()) < ARCHIVE_WARN) {
        return archive_failure("Failed to enable archive filters", archive_path, reader.get());
    }
    if (enable_read_formats(reader.get(), archive_path) < ARCHIVE_WARN) {
        return archive_failure("Failed to enable archive formats", archive_path, reader.get());
    }
    if (archive_read_open_filename(reader.get(), archive_path.c_str(), 64 * 1024) < ARCHIVE_OK) {
        return archive_failure("Failed to open archive", archive_path, reader.get());
    }
    return reader;
}

}  // namespace fcxl::archive::detail
