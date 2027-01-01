#pragma once

// Файл, который кладут в архив.
//
// std::ifstream ошибку чтения выдаёт за конец файла: диск, отдавший половину (вынутая флешка,
// недокачанный из облака файл), давал «удачную» упаковку — tar добивал остаток нулями, а исходник
// следом удаляли. Здесь читает read(2): ошибка — ошибка, а файл, ставший короче, чем был в начале, —
// отказ. Дописанное во время чтения в архив не идёт: размер записи назван заранее. Раньше такой файл
// (журнал) вешал упаковку: лишние байты libarchive не принимала, и их предлагали ей без конца.

#include "fcxl/common/error.h"

#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <string>
#include <utility>
#include <vector>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace fcxl::archive::detail {

class SourceFile {
public:
    explicit SourceFile(std::filesystem::path path) : path_(std::move(path)) {}
    ~SourceFile() {
        if (descriptor_ >= 0) ::close(descriptor_);
    }
    SourceFile(const SourceFile&) = delete;
    auto operator=(const SourceFile&) -> SourceFile& = delete;

    auto open() -> common::Result<void> {
        descriptor_ = ::open(path_.c_str(), O_RDONLY | O_CLOEXEC);
        if (descriptor_ < 0) return failure("Failed to open source file", errno);
        if (::fstat(descriptor_, &info_) != 0) return failure("Failed to read source file size", errno);
        return {};
    }

    [[nodiscard]] auto size() const -> int64_t { return static_cast<int64_t>(info_.st_size); }
    [[nodiscard]] auto mode() const -> mode_t {
        const mode_t mode = info_.st_mode & 07777;
        return mode == 0 ? 0644 : mode;
    }
    [[nodiscard]] auto modified() const -> time_t { return info_.st_mtime; }

    /// Отдаёт файл кусками — ровно `size()` байт. @p sink: (const char*, std::size_t) -> Result<void>.
    template <typename Sink>
    auto read(Sink&& sink) -> common::Result<void> {
        std::vector<char> buffer(256 * 1024);
        int64_t left = size();
        while (left > 0) {
            const auto wanted = static_cast<std::size_t>(
                std::min<int64_t>(left, static_cast<int64_t>(buffer.size())));
            const ssize_t got = ::read(descriptor_, buffer.data(), wanted);
            if (got < 0) {
                if (errno == EINTR) continue;
                return failure("Failed while reading source file", errno);
            }
            if (got == 0) {
                return common::Error::make(common::ErrorCode::IOError,
                                           "Source file became shorter while it was being read",
                                           path_.string());
            }
            const common::Result<void> taken = sink(buffer.data(), static_cast<std::size_t>(got));
            if (!taken.has_value()) return taken.error();
            left -= got;
        }
        return {};
    }

private:
    [[nodiscard]] auto failure(const char* what, int code) const -> common::Error {
        return common::Error::make(
            code == EACCES || code == EPERM ? common::ErrorCode::PermissionDenied : common::ErrorCode::IOError,
            std::string(what) + ": " + std::strerror(code), path_.string());
    }

    std::filesystem::path path_;
    int descriptor_ = -1;
    struct stat info_ {};
};

}  // namespace fcxl::archive::detail
