#pragma once

#include <cerrno>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <string>

#include "fcxl/common/error.h"

namespace fcxl::network {

/// Файл на диске, в который ложится скачиваемое.
///
/// `ofstream` о полном диске не кричит: запись молча не удаётся, а скачивание доходит до конца
/// и сообщает об успехе. Здесь каждая порция проверена, и закрытие тоже — последние байты
/// уходят на диск только с ним.
class LocalFileSink {
public:
    /// @param resume_from сколько байт там уже есть; 0 — начать файл заново.
    LocalFileSink(const std::string& path, int64_t resume_from)
        : file_(path, resume_from > 0 ? (std::ios::binary | std::ios::app)
                                      : (std::ios::binary | std::ios::trunc)) {}

    [[nodiscard]] bool is_open() const { return file_.is_open(); }

    bool write(const char* data, size_t size) {
        if (failed_) return false;
        errno = 0;
        file_.write(data, static_cast<std::streamsize>(size));
        if (!file_.good()) remember_failure();
        return !failed_;
    }

    [[nodiscard]] bool failed() const { return failed_; }

    /// Дописать остаток и закрыть. Ошибка — если на диск легло не всё.
    auto close() -> common::Result<void> {
        if (file_.is_open()) {
            errno = 0;
            file_.close();
            if (file_.fail() && !failed_) remember_failure();
        }
        if (failed_) return common::Error::make(common::ErrorCode::IOError, reason_);
        return {};
    }

private:
    void remember_failure() {
        failed_ = true;
        reason_ = std::string("Cannot write the downloaded file: ")
            + (errno != 0 ? std::strerror(errno) : "the disk refused the data");
    }

    std::ofstream file_;
    bool failed_ = false;
    std::string reason_;
};

} // namespace fcxl::network
