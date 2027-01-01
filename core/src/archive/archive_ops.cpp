#include "fcxl/archive/archive_ops.h"

#include <archive.h>
#include <copyfile.h>
#include <archive_entry.h>

#include "fcxl/archive/archive_reader.h"
#include "fcxl/archive/archive_writer.h"
#include "entry_names.h"
#include "read_handle.h"

#include "mz.h"
#include "mz_strm.h"
#include "mz_zip.h"
#include "mz_zip_rw.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cctype>
#include <chrono>
#include <condition_variable>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <limits>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <sys/stat.h>

namespace fcxl::archive {
namespace {

namespace stdfs = std::filesystem;

using detail::ArchiveReadPtr;

std::atomic_bool g_archive_ops_cancelled{false};

auto make_error(common::ErrorCode code, std::string message, std::string path = "") -> common::Error {
    return common::Error::make(code, std::move(message), std::move(path));
}

auto cancelled_error(const std::string& path) -> common::Error {
    return make_error(common::ErrorCode::Cancelled, "Archive operation cancelled", path);
}

auto should_cancel(const std::atomic<bool>* cancelled) -> bool {
    if (g_archive_ops_cancelled.load(std::memory_order_relaxed)) {
        return true;
    }
    return cancelled != nullptr && cancelled->load(std::memory_order_relaxed);
}

auto minizip_error_to_result(int32_t code,
                             const std::string& operation,
                             const std::string& path) -> common::Error {
    if (code == MZ_PASSWORD_ERROR) {
        return make_error(common::ErrorCode::PermissionDenied,
                          operation + " failed: password required or invalid password",
                          path);
    }
    if (code == MZ_EXIST_ERROR || code == MZ_END_OF_LIST) {
        return make_error(common::ErrorCode::NotFound,
                          operation + " failed: entry not found",
                          path);
    }
    if (code == MZ_OPEN_ERROR || code == MZ_READ_ERROR || code == MZ_WRITE_ERROR) {
        return make_error(common::ErrorCode::IOError,
                          operation + " failed with I/O error",
                          path);
    }
    return make_error(common::ErrorCode::ArchiveError,
                      operation + " failed with minizip error " + std::to_string(code),
                      path);
}

auto normalize_archive_path(std::string_view raw_path, bool trim_trailing_slash = true) -> std::string {
    std::string normalized(raw_path);

    while (normalized.rfind("./", 0) == 0) {
        normalized.erase(0, 2);
    }
    while (!normalized.empty() && normalized.front() == '/') {
        normalized.erase(normalized.begin());
    }

    std::replace(normalized.begin(), normalized.end(), '\\', '/');

    if (trim_trailing_slash) {
        while (!normalized.empty() && normalized.back() == '/') {
            normalized.pop_back();
        }
    }

    return normalized;
}

auto to_directory_entry_name(std::string value) -> std::string {
    std::string normalized = normalize_archive_path(value, false);
    if (!normalized.empty() && normalized.back() != '/') {
        normalized.push_back('/');
    }
    return normalized;
}

auto join_archive_paths(std::string_view left, std::string_view right) -> std::string {
    const std::string left_normalized = normalize_archive_path(left);
    const std::string right_normalized = normalize_archive_path(right);

    if (left_normalized.empty()) {
        return right_normalized;
    }
    if (right_normalized.empty()) {
        return left_normalized;
    }

    std::string joined = left_normalized;
    joined.push_back('/');
    joined += right_normalized;
    return joined;
}

auto is_same_or_child(std::string_view candidate, std::string_view root) -> bool {
    if (root.empty()) {
        return false;
    }
    if (candidate == root) {
        return true;
    }
    if (candidate.size() <= root.size()) {
        return false;
    }
    return candidate.compare(0, root.size(), root) == 0 && candidate[root.size()] == '/';
}

auto lowercase_copy(std::string value) -> std::string {
    std::transform(value.begin(), value.end(), value.begin(), [](unsigned char c) {
        return static_cast<char>(std::tolower(c));
    });
    return value;
}

auto format_hint_from_extension(const std::string& path) -> std::optional<ArchiveFormat> {
    const std::string lower = lowercase_copy(path);

    if (lower.size() >= 7 && lower.rfind(".tar.gz") == lower.size() - 7) {
        return ArchiveFormat::TAR_GZ;
    }
    if (lower.size() >= 4 && lower.rfind(".tgz") == lower.size() - 4) {
        return ArchiveFormat::TAR_GZ;
    }
    if (lower.size() >= 8 && lower.rfind(".tar.bz2") == lower.size() - 8) {
        return ArchiveFormat::TAR_BZ2;
    }
    if (lower.size() >= 5 && lower.rfind(".tbz2") == lower.size() - 5) {
        return ArchiveFormat::TAR_BZ2;
    }
    if (lower.size() >= 7 && lower.rfind(".tar.xz") == lower.size() - 7) {
        return ArchiveFormat::TAR_XZ;
    }
    if (lower.size() >= 4 && lower.rfind(".txz") == lower.size() - 4) {
        return ArchiveFormat::TAR_XZ;
    }
    if (lower.size() >= 4 && lower.rfind(".zip") == lower.size() - 4) {
        return ArchiveFormat::ZIP;
    }
    if (lower.size() >= 4 && lower.rfind(".tar") == lower.size() - 4) {
        return ArchiveFormat::TAR;
    }
    if (lower.size() >= 3 && lower.rfind(".gz") == lower.size() - 3) {
        return ArchiveFormat::TAR_GZ;
    }
    if (lower.size() >= 4 && lower.rfind(".bz2") == lower.size() - 4) {
        return ArchiveFormat::TAR_BZ2;
    }
    if (lower.size() >= 3 && lower.rfind(".xz") == lower.size() - 3) {
        return ArchiveFormat::TAR_XZ;
    }
    if (lower.size() >= 3 && lower.rfind(".7z") == lower.size() - 3) {
        return ArchiveFormat::SevenZip;
    }
    if (lower.size() >= 4 && lower.rfind(".rar") == lower.size() - 4) {
        return ArchiveFormat::RAR;
    }
    if (lower.size() >= 5 && lower.rfind(".tzst") == lower.size() - 5) {
        return ArchiveFormat::TAR_ZST;
    }
    if (lower.size() >= 4 && lower.rfind(".zst") == lower.size() - 4) {
        return ArchiveFormat::TAR_ZST;
    }
    if (lower.size() >= 4 && lower.rfind(".tlz") == lower.size() - 4) {
        return ArchiveFormat::TAR_LZ;
    }
    if (lower.size() >= 4 && lower.rfind(".lz4") == lower.size() - 4) {
        return ArchiveFormat::TAR_LZ4;
    }
    // AFTER .lz4: ".lz" is its suffix, and suffix matching would claim every lz4 file.
    if (lower.size() >= 3 && lower.rfind(".lz") == lower.size() - 3) {
        return ArchiveFormat::TAR_LZ;
    }
    if (lower.size() >= 4 && lower.rfind(".iso") == lower.size() - 4) {
        return ArchiveFormat::ISO;
    }

    return std::nullopt;
}

auto detect_magic_format(const std::array<unsigned char, 512>& header,
                         std::size_t bytes_read) -> std::optional<ArchiveFormat> {
    if (bytes_read >= 4 && header[0] == 'P' && header[1] == 'K' &&
        ((header[2] == 0x03 && header[3] == 0x04) ||
         (header[2] == 0x05 && header[3] == 0x06) ||
         (header[2] == 0x07 && header[3] == 0x08))) {
        return ArchiveFormat::ZIP;
    }
    if (bytes_read >= 2 && header[0] == 0x1F && header[1] == 0x8B) {
        return ArchiveFormat::TAR_GZ;
    }
    if (bytes_read >= 2 && header[0] == 'B' && header[1] == 'Z') {
        return ArchiveFormat::TAR_BZ2;
    }
    if (bytes_read >= 6 && header[0] == 0xFD && header[1] == '7' && header[2] == 'z' &&
        header[3] == 'X' && header[4] == 'Z') {
        return ArchiveFormat::TAR_XZ;
    }
    if (bytes_read >= 6 && header[0] == '7' && header[1] == 'z' && header[2] == 0xBC &&
        header[3] == 0xAF && header[4] == 0x27 && header[5] == 0x1C) {
        return ArchiveFormat::SevenZip;
    }
    if (bytes_read >= 4 && header[0] == 'R' && header[1] == 'a' &&
        header[2] == 'r' && header[3] == '!') {
        return ArchiveFormat::RAR;
    }
    if (bytes_read >= 262 && header[257] == 'u' && header[258] == 's' &&
        header[259] == 't' && header[260] == 'a' && header[261] == 'r') {
        return ArchiveFormat::TAR;
    }

    if (bytes_read >= 4 && header[0] == 0x28 && header[1] == 0xB5 &&
        header[2] == 0x2F && header[3] == 0xFD) {
        return ArchiveFormat::TAR_ZST;
    }

    if (bytes_read >= 4 && header[0] == 0x04 && header[1] == 0x22 &&
        header[2] == 0x4D && header[3] == 0x18) {
        return ArchiveFormat::TAR_LZ4;
    }

    if (bytes_read >= 4 && header[0] == 'L' && header[1] == 'Z' &&
        header[2] == 'I' && header[3] == 'P') {
        return ArchiveFormat::TAR_LZ;
    }

    if (bytes_read >= 4 && header[0] == 'x' && header[1] == 'a' &&
        header[2] == 'r' && header[3] == '!') {
        return ArchiveFormat::XAR;
    }

    // cpio: «070707» (переносимый, им пишет pkgbuild), «070701»/«070702» (newc и crc) или
    // двоичный 0x71C7 в любом порядке байтов.
    if (bytes_read >= 6 && header[0] == '0' && header[1] == '7' && header[2] == '0' &&
        header[3] == '7' && header[4] == '0' &&
        (header[5] == '7' || header[5] == '1' || header[5] == '2')) {
        return ArchiveFormat::CPIO;
    }
    if (bytes_read >= 2 && ((header[0] == 0xC7 && header[1] == 0x71) ||
                            (header[0] == 0x71 && header[1] == 0xC7))) {
        return ArchiveFormat::CPIO;
    }

    return std::nullopt;
}

auto consume_entry_data(struct archive* reader) -> bool {
    const void* buffer = nullptr;
    size_t size = 0;
    la_int64_t offset = 0;

    for (;;) {
        const int status = archive_read_data_block(reader, &buffer, &size, &offset);
        if (status == ARCHIVE_EOF) {
            return true;
        }
        if (status == ARCHIVE_WARN) {
            continue;
        }
        if (status < ARCHIVE_WARN) {
            return false;
        }
    }
}

auto make_temp_path(std::string_view archive_path, std::string_view suffix) -> std::string {
    const auto stamp = std::to_string(
        std::chrono::steady_clock::now().time_since_epoch().count());
    return std::string(archive_path) + "." + std::string(suffix) + "." + stamp + ".tmp";
}

/// Каким архив был, когда его начали править.
struct ArchiveState {
    dev_t device = 0;
    ino_t inode = 0;
    off_t size = 0;
    struct timespec modified {};

    static auto of(const std::string& path) -> std::optional<ArchiveState> {
        struct stat info {};
        if (::stat(path.c_str(), &info) != 0) {
            return std::nullopt;
        }
        return ArchiveState{info.st_dev, info.st_ino, info.st_size, info.st_mtimespec};
    }

    /// Номер файла не сверяется: на флешках и сетевых дисках он меняется сам по себе.
    [[nodiscard]] auto same_content(const ArchiveState& other) const -> bool {
        return size == other.size && modified.tv_sec == other.modified.tv_sec &&
               modified.tv_nsec == other.modified.tv_nsec;
    }

    [[nodiscard]] auto is_file(const stdfs::path& path) const -> bool {
        struct stat info {};
        return ::stat(path.c_str(), &info) == 0 && info.st_dev == device && info.st_ino == inode;
    }
};

/// Один архив правят по одному. Вторая правка, начатая рядом с первой, собирала бы новый архив из
/// старого содержимого — и, закончив, стирала сделанное первой.
class ArchiveEdit {
public:
    /// Ждёт своей очереди. Дальше — только с `path()`: настоящим путём, не ссылкой на архив, иначе
    /// готовый архив лёг бы на место ссылки.
    static auto begin(std::string_view archive_path, const std::atomic<bool>* cancelled)
        -> common::Result<std::shared_ptr<ArchiveEdit>> {
        std::error_code ec;
        stdfs::path path = stdfs::canonical(stdfs::path(archive_path), ec);
        if (ec) {
            path = stdfs::path(archive_path);
        }
        const std::string key = detail::entry_key(path.string());
        std::unique_lock<std::mutex> lock(mutex());
        while (busy().count(key) != 0) {
            if (should_cancel(cancelled)) {
                return cancelled_error(path.string());
            }
            released().wait_for(lock, std::chrono::milliseconds(50));
        }
        const auto state = ArchiveState::of(path.string());
        if (!state.has_value()) {
            return make_error(common::ErrorCode::NotFound, "Archive does not exist", path.string());
        }
        busy().insert(key);
        return std::shared_ptr<ArchiveEdit>(new ArchiveEdit(path.string(), key, *state));
    }

    ~ArchiveEdit() {
        std::error_code ec;
        stdfs::remove(stdfs::path(draft_), ec);
        {
            const std::lock_guard<std::mutex> lock(mutex());
            busy().erase(key_);
        }
        released().notify_all();
    }
    ArchiveEdit(const ArchiveEdit&) = delete;
    auto operator=(const ArchiveEdit&) -> ArchiveEdit& = delete;

    [[nodiscard]] auto path() const -> const std::string& { return path_; }
    [[nodiscard]] auto state() const -> const ArchiveState& { return state_; }
    /// Черновик рядом с архивом: всё делается в нём, не удалось — он исчезает вместе с правкой.
    [[nodiscard]] auto draft() const -> const std::string& { return draft_; }

    /// Готовый черновик — на место архива, одним переименованием.
    auto finish(const std::atomic<bool>* cancelled) -> common::Result<void> {
        if (should_cancel(cancelled)) {
            return cancelled_error(path_);
        }
        const auto now = ArchiveState::of(path_);
        if (!now.has_value() || !now->same_content(state_)) {
            return make_error(common::ErrorCode::IOError,
                              "The archive was changed by another program; your change was not applied",
                              path_);
        }
        // Права и метки Finder — прежнего архива.
        (void)copyfile(path_.c_str(), draft_.c_str(), nullptr, COPYFILE_SECURITY | COPYFILE_XATTR);
        std::error_code ec;
        // Список записей помнят по дате архива, а копия взяла дату прежнего: новая правка была бы
        // не видна.
        stdfs::last_write_time(stdfs::path(draft_), stdfs::file_time_type::clock::now(), ec);
        stdfs::rename(stdfs::path(draft_), stdfs::path(path_), ec);
        if (ec) {
            return make_error(common::ErrorCode::IOError, "Failed to replace original archive", path_);
        }
        return {};
    }

private:
    ArchiveEdit(std::string path, std::string key, ArchiveState state)
        : path_(std::move(path)), key_(std::move(key)), draft_(make_temp_path(path_, "edit")), state_(state) {}

    static auto mutex() -> std::mutex& { static std::mutex value; return value; }
    static auto busy() -> std::unordered_set<std::string>& {
        static std::unordered_set<std::string> value;
        return value;
    }
    static auto released() -> std::condition_variable& { static std::condition_variable value; return value; }

    std::string path_;
    std::string key_;
    std::string draft_;
    ArchiveState state_;
};

/// Что добавляется в архив: папки и файлы под именами записей.
struct AddPlan {
    struct FileItem {
        std::string source_path;
        std::string archive_entry;
        int64_t size = 0;
    };

    std::vector<std::string> directories;
    std::vector<FileItem> files;
    int64_t bytes_total = 0;
};

/// @p names — имя записи для каждого пути (`detail::distinct_entry_names`).
/// @p archive — сам архив: лежащий в добавляемой папке, в себя он не идёт.
auto gather_add_plan(const std::vector<std::string>& paths,
                     const std::vector<std::string>& names,
                     std::string_view base_path,
                     const ArchiveState& archive,
                     const std::atomic<bool>* cancelled)
    -> common::Result<AddPlan> {
    AddPlan plan;
    std::set<std::string> seen_directories;
    std::error_code ec;

    const std::string normalized_base = normalize_archive_path(base_path);

    for (std::size_t index = 0; index < paths.size(); ++index) {
        const std::string& raw_source = paths[index];
        if (should_cancel(cancelled)) {
            return cancelled_error(raw_source);
        }

        const stdfs::path source_path(raw_source);
        if (!stdfs::exists(source_path, ec)) {
            return make_error(common::ErrorCode::NotFound,
                              "Source path does not exist",
                              source_path.string());
        }
        if (ec) {
            return make_error(common::ErrorCode::IOError,
                              "Failed to inspect source path",
                              source_path.string());
        }

        const std::string archive_root = join_archive_paths(normalized_base, names[index]);

        if (stdfs::is_regular_file(source_path, ec)) {
            if (ec) {
                return make_error(common::ErrorCode::IOError,
                                  "Failed to inspect source file",
                                  source_path.string());
            }
            const uintmax_t file_size = stdfs::file_size(source_path, ec);
            if (ec) {
                return make_error(common::ErrorCode::IOError,
                                  "Failed to read source file size",
                                  source_path.string());
            }
            plan.files.push_back(AddPlan::FileItem{
                source_path.string(),
                archive_root,
                static_cast<int64_t>(file_size)
            });
            plan.bytes_total += static_cast<int64_t>(file_size);
            continue;
        }

        if (!stdfs::is_directory(source_path, ec)) {
            if (ec) {
                return make_error(common::ErrorCode::IOError,
                                  "Failed to inspect source directory",
                                  source_path.string());
            }
            return make_error(common::ErrorCode::NotSupported,
                              "Source path type is not supported",
                              source_path.string());
        }

        const std::string root_directory = to_directory_entry_name(archive_root);
        if (!root_directory.empty() && seen_directories.insert(root_directory).second) {
            plan.directories.push_back(root_directory);
        }

        stdfs::recursive_directory_iterator it(
            source_path,
            stdfs::directory_options::skip_permission_denied,
            ec);
        if (ec) {
            return make_error(common::ErrorCode::IOError,
                              "Failed to iterate source directory",
                              source_path.string());
        }

        const stdfs::recursive_directory_iterator end;
        while (it != end) {
            if (should_cancel(cancelled)) {
                return cancelled_error(source_path.string());
            }

            const stdfs::directory_entry& entry = *it;
            const stdfs::path relative = stdfs::relative(entry.path(), source_path, ec);
            if (ec) {
                return make_error(common::ErrorCode::IOError,
                                  "Failed to compute relative path",
                                  entry.path().string());
            }

            if (entry.is_directory(ec)) {
                if (ec) {
                    return make_error(common::ErrorCode::IOError,
                                      "Failed to inspect source directory entry",
                                      entry.path().string());
                }
                const std::string dir_entry = to_directory_entry_name(
                    join_archive_paths(archive_root, relative.generic_string()));
                if (!dir_entry.empty() && seen_directories.insert(dir_entry).second) {
                    plan.directories.push_back(dir_entry);
                }
            } else if (entry.is_regular_file(ec) && !archive.is_file(entry.path())) {
                if (ec) {
                    return make_error(common::ErrorCode::IOError,
                                      "Failed to inspect source file entry",
                                      entry.path().string());
                }
                const uintmax_t file_size = entry.file_size(ec);
                if (ec) {
                    return make_error(common::ErrorCode::IOError,
                                      "Failed to read source file size",
                                      entry.path().string());
                }
                const std::string entry_path =
                    join_archive_paths(archive_root, relative.generic_string());
                plan.files.push_back(AddPlan::FileItem{
                    entry.path().string(),
                    entry_path,
                    static_cast<int64_t>(file_size)
                });
                plan.bytes_total += static_cast<int64_t>(file_size);
            }

            it.increment(ec);
            if (ec) {
                return make_error(common::ErrorCode::IOError,
                                  "Failed to advance source iterator",
                                  source_path.string());
            }
        }
    }

    return plan;
}

auto add_zip_directory_entry(void* writer,
                             const std::string& archive_entry,
                             const std::string& archive_path) -> common::Result<void> {
    mz_zip_file file_info = {};
    file_info.filename = archive_entry.c_str();
    file_info.modified_date = std::time(nullptr);
    file_info.external_fa = (0755u << 16) | 0x10u;
    file_info.zip64 = MZ_ZIP64_AUTO;

    int32_t status = mz_zip_writer_entry_open(writer, &file_info);
    if (status != MZ_OK) {
        return minizip_error_to_result(
            status,
            "Failed to write directory entry",
            archive_path);
    }

    status = mz_zip_writer_entry_close(writer);
    if (status != MZ_OK) {
        return minizip_error_to_result(
            status,
            "Failed to finalize directory entry",
            archive_path);
    }

    return {};
}

struct ZipProgressContext {
    ArchiveOps::ArchiveProgressCallback progress_callback = nullptr;
    const std::atomic<bool>* cancelled = nullptr;
    int64_t total_bytes = 0;
    int total_files = 0;
    int64_t base_bytes_done = 0;
    int base_files_done = 0;
    int64_t current_file_bytes = 0;
    std::string current_file;
};

int32_t zip_writer_progress_cb(void* /*handle*/,
                               void* userdata,
                               mz_zip_file* /*file_info*/,
                               int64_t position) {
    ZipProgressContext* context = static_cast<ZipProgressContext*>(userdata);
    if (context == nullptr) {
        return MZ_OK;
    }

    if (should_cancel(context->cancelled)) {
        return MZ_INTERNAL_ERROR;
    }

    if (!context->progress_callback) {
        return MZ_OK;
    }

    const int64_t current_position = std::clamp<int64_t>(position, 0, context->current_file_bytes);
    const int64_t bytes_done = std::clamp<int64_t>(
        context->base_bytes_done + current_position,
        0,
        std::max<int64_t>(context->total_bytes, 1));

    context->progress_callback(
        context->current_file,
        bytes_done,
        std::max<int64_t>(context->total_bytes, 1),
        context->base_files_done,
        std::max(context->total_files, 1),
        -1);

    return MZ_OK;
}

/// Дописывает в `archive_path` — черновик правки, не сам архив: minizip затирает оглавление с первой
/// же записью и возвращает его, только закрывая файл.
auto zip_append(const std::string& archive_path,
                const AddPlan& plan,
                const std::string& password,
                const std::atomic<bool>* cancelled,
                ArchiveOps::ArchiveProgressCallback progress_callback)
    -> common::Result<void> {
    void* writer = mz_zip_writer_create();
    if (writer == nullptr) {
        return make_error(common::ErrorCode::ArchiveError,
                          "Failed to allocate ZIP writer",
                          archive_path);
    }

    auto delete_writer = [&]() {
        if (writer != nullptr) {
            void* handle = writer;
            mz_zip_writer_delete(&handle);
            writer = nullptr;
        }
    };

    mz_zip_writer_set_compress_method(writer, static_cast<uint16_t>(MZ_COMPRESS_METHOD_DEFLATE));
    mz_zip_writer_set_compress_level(writer, 6);
    mz_zip_writer_set_follow_links(writer, 0);
    mz_zip_writer_set_store_links(writer, 0);
    if (!password.empty()) {
        mz_zip_writer_set_password(writer, password.c_str());
        mz_zip_writer_set_aes(writer, 1);
    }

    ZipProgressContext progress_context;
    progress_context.progress_callback = std::move(progress_callback);
    progress_context.cancelled = cancelled;
    progress_context.total_bytes = std::max<int64_t>(plan.bytes_total, 1);
    progress_context.total_files = static_cast<int>(plan.directories.size() + plan.files.size());

    // И без показа хода: через этот же вызов прерывается запись большого файла.
    mz_zip_writer_set_progress_cb(writer, &progress_context, zip_writer_progress_cb);
    mz_zip_writer_set_progress_interval(writer, 120);

    int32_t status = mz_zip_writer_open_file(writer, archive_path.c_str(), 0, 1);
    if (status != MZ_OK) {
        delete_writer();
        return minizip_error_to_result(status, "Failed to open archive for append", archive_path);
    }

    const auto give_up = [&](common::Error error) -> common::Result<void> {
        mz_zip_writer_close(writer);
        delete_writer();
        return should_cancel(cancelled) ? cancelled_error(archive_path) : error;
    };

    int files_done = 0;
    int64_t bytes_done = 0;
    const auto report = [&](const std::string& entry) {
        if (progress_context.progress_callback != nullptr) {
            progress_context.progress_callback(
                entry,
                std::clamp<int64_t>(bytes_done, 0, progress_context.total_bytes),
                progress_context.total_bytes,
                files_done,
                std::max(progress_context.total_files, 1),
                -1);
        }
    };

    for (const std::string& directory_entry : plan.directories) {
        if (should_cancel(cancelled)) {
            return give_up(cancelled_error(archive_path));
        }
        const auto dir_result = add_zip_directory_entry(writer, directory_entry, archive_path);
        if (!dir_result.has_value()) {
            return give_up(dir_result.error());
        }
        files_done += 1;
        report(directory_entry);
    }

    for (const AddPlan::FileItem& file_item : plan.files) {
        if (should_cancel(cancelled)) {
            return give_up(cancelled_error(archive_path));
        }

        progress_context.current_file = file_item.archive_entry;
        progress_context.current_file_bytes = std::max<int64_t>(file_item.size, 0);
        progress_context.base_bytes_done = bytes_done;
        progress_context.base_files_done = files_done;

        status = mz_zip_writer_add_file(writer,
                                        file_item.source_path.c_str(),
                                        file_item.archive_entry.c_str());
        if (status != MZ_OK) {
            return give_up(minizip_error_to_result(status, "Failed to append file to ZIP",
                                                   file_item.source_path));
        }
        // Конец файла minizip принимает как есть, даже если файл укоротили на ходу.
        std::error_code ec;
        const uintmax_t size_now = stdfs::file_size(file_item.source_path, ec);
        if (ec || static_cast<int64_t>(size_now) < file_item.size) {
            return give_up(make_error(common::ErrorCode::IOError,
                                      "Source file became shorter while it was being read",
                                      file_item.source_path));
        }

        bytes_done += std::max<int64_t>(file_item.size, 0);
        files_done += 1;
        report(file_item.archive_entry);
    }

    status = mz_zip_writer_close(writer);
    delete_writer();
    if (status != MZ_OK) {
        return minizip_error_to_result(status, "Failed to finalize ZIP append", archive_path);
    }

    return {};
}

auto zip_entry_count(void* reader) -> int {
    void* zip_handle = nullptr;
    if (mz_zip_reader_get_zip_handle(reader, &zip_handle) != MZ_OK || zip_handle == nullptr) {
        return 0;
    }
    uint64_t count = 0;
    if (mz_zip_get_number_entry(zip_handle, &count) != MZ_OK) {
        return 0;
    }
    if (count > static_cast<uint64_t>(std::numeric_limits<int>::max())) {
        return std::numeric_limits<int>::max();
    }
    return static_cast<int>(count);
}

auto zip_copy_entry_with_info(void* writer,
                              void* reader,
                              mz_zip_file* file_info) -> int32_t {
    if (writer == nullptr || reader == nullptr || file_info == nullptr) {
        return MZ_PARAM_ERROR;
    }

    void* reader_zip_handle = nullptr;
    void* writer_zip_handle = nullptr;
    mz_zip_reader_get_zip_handle(reader, &reader_zip_handle);
    mz_zip_writer_get_zip_handle(writer, &writer_zip_handle);

    if (reader_zip_handle == nullptr || writer_zip_handle == nullptr) {
        return MZ_PARAM_ERROR;
    }

    int32_t err = mz_zip_entry_read_open(reader_zip_handle, 1, nullptr);
    if (err != MZ_OK) {
        return err;
    }

    uint8_t original_raw = 0;
    mz_zip_writer_get_raw(writer, &original_raw);
    mz_zip_writer_set_raw(writer, 1);

    int64_t compressed_size = 0;
    int64_t uncompressed_size = 0;
    uint32_t crc32 = 0;

    err = mz_zip_writer_entry_open(writer, file_info);
    if (err == MZ_OK &&
        mz_zip_attrib_is_dir(file_info->external_fa, file_info->version_madeby) != MZ_OK) {
        err = mz_zip_writer_add(writer, reader_zip_handle, mz_zip_entry_read);
    }

    if (err == MZ_OK) {
        err = mz_zip_entry_read_close(reader_zip_handle, &crc32, &compressed_size, &uncompressed_size);
        if (err == MZ_OK) {
            err = mz_zip_entry_write_close(writer_zip_handle, crc32, compressed_size, uncompressed_size);
        }
    }

    if (mz_zip_entry_is_open(reader_zip_handle) == MZ_OK) {
        mz_zip_entry_close(reader_zip_handle);
    }
    if (mz_zip_entry_is_open(writer_zip_handle) == MZ_OK) {
        mz_zip_entry_close(writer_zip_handle);
    }

    mz_zip_writer_set_raw(writer, original_raw);
    return err;
}

/// Запись, которая уже есть в архиве.
struct PresentEntry {
    std::string path;        // без косой черты в конце
    std::string hard_link;   // на какую запись ведёт жёсткая ссылка; пусто — не ссылка
    int64_t size = 0;
    bool directory = false;
    bool encrypted = false;
};

/// Что лежит в архиве. Имена сравниваются так, как их сравнит диск Mac при распаковке.
class Present {
public:
    explicit Present(std::vector<PresentEntry> entries) : entries_(std::move(entries)) {
        for (const PresentEntry& entry : entries_) {
            // У папки может не быть своей записи: её имя занимает то, что в ней лежит.
            for (auto end = entry.path.find('/'); end != std::string::npos; end = entry.path.find('/', end + 1)) {
                folders_.emplace(detail::entry_key(entry.path.substr(0, end)), entry.path.substr(0, end));
            }
            if (entry.directory) {
                folders_.emplace(detail::entry_key(entry.path), entry.path);
            } else {
                files_[detail::entry_key(entry.path)].push_back(entry.path);
            }
        }
    }

    [[nodiscard]] auto entries() const -> const std::vector<PresentEntry>& { return entries_; }
    [[nodiscard]] auto has_folder(const std::string& path) const -> bool {
        return folders_.count(detail::entry_key(path)) != 0;
    }
    [[nodiscard]] auto has_file(const std::string& path) const -> bool {
        return files_.count(detail::entry_key(path)) != 0;
    }
    /// Файлы под этим именем, как они записаны в архиве.
    [[nodiscard]] auto files_named(const std::string& path) const -> std::vector<std::string> {
        const auto found = files_.find(detail::entry_key(path));
        return found == files_.end() ? std::vector<std::string>() : found->second;
    }
    /// Папка, которая в архиве уже есть, — под её прежним написанием: «docs» идёт в «Docs», а не
    /// становится второй папкой рядом.
    [[nodiscard]] auto folder_spelling(const std::string& path) const -> std::string {
        const auto found = folders_.find(detail::entry_key(path));
        if (found != folders_.end()) return found->second;
        const auto slash = path.find_last_of('/');
        if (slash == std::string::npos) return path;
        return folder_spelling(path.substr(0, slash)) + path.substr(slash);
    }
    [[nodiscard]] auto any_encrypted() const -> bool {
        return std::any_of(entries_.begin(), entries_.end(),
                           [](const PresentEntry& entry) { return entry.encrypted; });
    }

private:
    std::vector<PresentEntry> entries_;
    std::unordered_map<std::string, std::string> folders_;
    std::unordered_map<std::string, std::vector<std::string>> files_;
};

auto parent_of(const std::string& path) -> std::string {
    const auto slash = path.find_last_of('/');
    return slash == std::string::npos ? std::string() : path.substr(0, slash);
}

/// План под имена архива: папки сливаются с теми, что уже есть, файл не встаёт на место папки и
/// наоборот. Возвращает файлы архива, которым новые приходят на смену.
auto fit_plan(AddPlan& plan, const Present& present, const std::string& archive_path)
    -> common::Result<std::unordered_set<std::string>> {
    const auto blocked_by_file = [&](std::string path) {
        for (; !path.empty(); path = parent_of(path)) {
            if (present.has_file(path)) return true;
        }
        return false;
    };
    const auto refuse = [&](const char* what, const std::string& entry) {
        return make_error(common::ErrorCode::AlreadyExists, std::string(what) + ": " + entry, archive_path);
    };

    std::vector<std::string> new_directories;
    for (const std::string& directory : plan.directories) {
        const std::string path = normalize_archive_path(directory);
        if (blocked_by_file(path)) {
            return refuse("A file with this name is already in the archive", path);
        }
        if (!present.has_folder(path)) {
            new_directories.push_back(to_directory_entry_name(present.folder_spelling(path)));
        }
    }
    plan.directories = std::move(new_directories);

    std::unordered_set<std::string> replaced;
    for (AddPlan::FileItem& item : plan.files) {
        const std::string path = normalize_archive_path(item.archive_entry);
        const std::string folder = parent_of(path);
        if (present.has_folder(path)) {
            return refuse("A folder with this name is already in the archive", path);
        }
        if (blocked_by_file(folder)) {
            return refuse("A file with this name is already in the archive", folder);
        }
        for (std::string& name : present.files_named(path)) {
            replaced.insert(std::move(name));
        }
        item.archive_entry = folder.empty()
            ? path : join_archive_paths(present.folder_spelling(folder), path.substr(folder.size() + 1));
    }
    return replaced;
}

/// Сама запись или то, что в ней, есть среди @p targets.
auto covers(const std::unordered_set<std::string>& targets, const std::string& path) -> bool {
    for (auto end = path.find('/'); end != std::string::npos; end = path.find('/', end + 1)) {
        if (targets.count(path.substr(0, end)) != 0) return true;
    }
    return targets.count(path) != 0;
}

// ─── ZIP ─────────────────────────────────────────────────────────────────────

struct ZipReader {
    void* handle = mz_zip_reader_create();
    ZipReader() = default;
    ~ZipReader() {
        if (handle != nullptr) {
            mz_zip_reader_close(handle);
            mz_zip_reader_delete(&handle);
        }
    }
    ZipReader(const ZipReader&) = delete;
    auto operator=(const ZipReader&) -> ZipReader& = delete;
};

auto zip_entry_is_directory(const mz_zip_file* info) -> bool {
    const std::string_view name = info->filename;
    return (!name.empty() && name.back() == '/') ||
           mz_zip_attrib_is_dir(info->external_fa, info->version_madeby) == MZ_OK;
}

auto zip_present(const std::string& archive_path, const std::atomic<bool>* cancelled)
    -> common::Result<Present> {
    ZipReader reader;
    if (reader.handle == nullptr) {
        return make_error(common::ErrorCode::ArchiveError, "Failed to allocate ZIP reader", archive_path);
    }
    int32_t status = mz_zip_reader_open_file(reader.handle, archive_path.c_str());
    if (status != MZ_OK) {
        return minizip_error_to_result(status, "Failed to open ZIP for reading", archive_path);
    }
    std::vector<PresentEntry> entries;
    for (status = mz_zip_reader_goto_first_entry(reader.handle); status == MZ_OK;
         status = mz_zip_reader_goto_next_entry(reader.handle)) {
        if (should_cancel(cancelled)) {
            return cancelled_error(archive_path);
        }
        mz_zip_file* info = nullptr;
        const int32_t info_status = mz_zip_reader_entry_get_info(reader.handle, &info);
        if (info_status != MZ_OK || info == nullptr || info->filename == nullptr) {
            return minizip_error_to_result(info_status, "Failed to get ZIP entry info", archive_path);
        }
        const bool directory = zip_entry_is_directory(info);
        entries.push_back(PresentEntry{normalize_archive_path(info->filename), "",
                                       info->uncompressed_size, directory,
                                       !directory && (info->flag & MZ_ZIP_FLAG_ENCRYPTED) != 0});
    }
    if (status != MZ_END_OF_LIST) {
        return minizip_error_to_result(status, "Failed to iterate ZIP entries", archive_path);
    }
    return Present(std::move(entries));
}

/// Подходит ли пароль к архиву: расшифровывается самая маленькая из закрытых записей. Иначе в
/// архив с одним паролем лёг бы файл с другим.
auto zip_check_password(const std::string& archive_path, const Present& present,
                        const std::string& password) -> common::Result<void> {
    const auto refused = [&] {
        return make_error(common::ErrorCode::PermissionDenied,
                          "The archive is protected: password required or invalid password", archive_path);
    };
    if (password.empty()) {
        return refused();
    }
    const PresentEntry* smallest = nullptr;
    for (const PresentEntry& entry : present.entries()) {
        if (entry.encrypted && (smallest == nullptr || entry.size < smallest->size)) smallest = &entry;
    }
    ZipReader reader;
    if (reader.handle == nullptr ||
        mz_zip_reader_open_file(reader.handle, archive_path.c_str()) != MZ_OK) {
        return make_error(common::ErrorCode::ArchiveError, "Failed to open ZIP for reading", archive_path);
    }
    mz_zip_reader_set_password(reader.handle, password.c_str());
    for (int32_t status = mz_zip_reader_goto_first_entry(reader.handle); status == MZ_OK;
         status = mz_zip_reader_goto_next_entry(reader.handle)) {
        mz_zip_file* info = nullptr;
        if (mz_zip_reader_entry_get_info(reader.handle, &info) != MZ_OK ||
            (info->flag & MZ_ZIP_FLAG_ENCRYPTED) == 0 ||
            normalize_archive_path(info->filename) != smallest->path) {
            continue;
        }
        if (mz_zip_reader_entry_open(reader.handle) != MZ_OK) {
            return refused();
        }
        std::vector<char> buffer(64 * 1024);
        int32_t got = 0;
        while ((got = mz_zip_reader_entry_read(reader.handle, buffer.data(),
                                               static_cast<int32_t>(buffer.size()))) > 0) {
        }
        // Закрытие сверяет контрольную сумму: у старого шифрования ZIP чужой пароль узнаётся по ней.
        const int32_t closed = mz_zip_reader_entry_close(reader.handle);
        return got < 0 || closed != MZ_OK ? common::Result<void>(refused()) : common::Result<void>();
    }
    return {};
}

/// Переписывает ZIP в @p output_path запись за записью, не распаковывая: @p place даёт имя, под
/// которым запись ляжет, или nullopt — не переносить.
auto zip_rewrite(const std::string& archive_path,
                 const std::string& output_path,
                 const std::function<std::optional<std::string>(const std::string&)>& place,
                 const std::atomic<bool>* cancelled,
                 const ArchiveOps::ArchiveProgressCallback& progress_callback)
    -> common::Result<void> {
    ZipReader reader;
    struct Writer {
        void* handle = mz_zip_writer_create();
        ~Writer() {
            if (handle != nullptr) {
                mz_zip_writer_close(handle);
                mz_zip_writer_delete(&handle);
            }
        }
    } writer;
    if (reader.handle == nullptr || writer.handle == nullptr) {
        return make_error(common::ErrorCode::ArchiveError,
                          "Failed to allocate ZIP reader/writer",
                          archive_path);
    }

    int32_t status = mz_zip_reader_open_file(reader.handle, archive_path.c_str());
    if (status != MZ_OK) {
        return minizip_error_to_result(status, "Failed to open ZIP for reading", archive_path);
    }
    status = mz_zip_writer_open_file(writer.handle, output_path.c_str(), 0, 0);
    if (status != MZ_OK) {
        return minizip_error_to_result(status, "Failed to open temporary ZIP", output_path);
    }

    const int total_entries = std::max(zip_entry_count(reader.handle), 1);
    int processed_entries = 0;
    int carried_entries = 0;

    for (status = mz_zip_reader_goto_first_entry(reader.handle); status == MZ_OK;
         status = mz_zip_reader_goto_next_entry(reader.handle)) {
        if (should_cancel(cancelled)) {
            return cancelled_error(archive_path);
        }

        mz_zip_file* file_info = nullptr;
        const int32_t info_status = mz_zip_reader_entry_get_info(reader.handle, &file_info);
        if (info_status != MZ_OK || file_info == nullptr || file_info->filename == nullptr) {
            return minizip_error_to_result(info_status, "Failed to get ZIP entry info", archive_path);
        }

        const std::string there = normalize_archive_path(file_info->filename);
        const std::optional<std::string> here = place(there);
        if (here.has_value()) {
            int32_t copied = MZ_OK;
            if (*here == there) {
                copied = mz_zip_writer_copy_from_reader(writer.handle, reader.handle);
            } else {
                const std::string name = zip_entry_is_directory(file_info)
                    ? to_directory_entry_name(*here) : *here;
                mz_zip_file renamed = *file_info;
                renamed.filename = name.c_str();
                copied = zip_copy_entry_with_info(writer.handle, reader.handle, &renamed);
            }
            if (copied != MZ_OK) {
                return minizip_error_to_result(copied, "Failed to copy ZIP entry", archive_path);
            }
            carried_entries += 1;
        }

        processed_entries += 1;
        if (progress_callback != nullptr) {
            progress_callback(here.value_or(there), processed_entries, total_entries,
                              processed_entries, total_entries, -1);
        }
    }
    if (status != MZ_END_OF_LIST) {
        return minizip_error_to_result(status, "Failed to iterate ZIP entries", archive_path);
    }

    uint8_t zip_cd = 0;
    mz_zip_reader_get_zip_cd(reader.handle, &zip_cd);
    mz_zip_writer_set_zip_cd(writer.handle, zip_cd);
    const int32_t closed = mz_zip_writer_close(writer.handle);
    mz_zip_writer_delete(&writer.handle);

    if (carried_entries > 0) {
        return closed == MZ_OK ? common::Result<void>()
                               : minizip_error_to_result(closed, "Failed to finalize ZIP rewrite", archive_path);
    }

    // Не осталось ни одной записи. Пустого архива minizip не пишет; его весь — 22 байта конца
    // оглавления.
    static constexpr std::array<char, 22> kEmptyZip = {'P', 'K', 0x05, 0x06};
    std::ofstream out(output_path, std::ios::binary | std::ios::trunc);
    out.write(kEmptyZip.data(), static_cast<std::streamsize>(kEmptyZip.size()));
    out.close();
    if (!out) {
        return make_error(common::ErrorCode::IOError, "Failed to create empty archive", archive_path);
    }
    return {};
}

// ─── tar и 7z ────────────────────────────────────────────────────────────────

auto stream_present(const std::string& archive_path, const std::atomic<bool>* cancelled)
    -> common::Result<Present> {
    auto opened = detail::open_for_reading(archive_path);
    if (!opened.has_value()) {
        return opened.error();
    }
    struct archive* reader = opened.value().get();
    std::vector<PresentEntry> entries;
    for (;;) {
        if (should_cancel(cancelled)) {
            return cancelled_error(archive_path);
        }
        archive_entry* entry = nullptr;
        const int status = archive_read_next_header(reader, &entry);
        if (status == ARCHIVE_EOF) {
            return Present(std::move(entries));
        }
        if (status < ARCHIVE_WARN) {
            return detail::archive_failure("Failed to read archive entry", archive_path, reader);
        }
        // Одиночный сжатый файл («таблица.csv.gz») — не архив, cpio — архив, который мы не пишем:
        // правка молча превратила бы их в tar.
        const int kind = archive_format(reader) & ARCHIVE_FORMAT_BASE_MASK;
        if (kind != ARCHIVE_FORMAT_TAR && kind != ARCHIVE_FORMAT_7ZIP) {
            return make_error(common::ErrorCode::NotSupported,
                              "This file is not an archive that can be changed", archive_path);
        }
        if (archive_entry_is_encrypted(entry) != 0) {
            return make_error(common::ErrorCode::NotSupported,
                              "A password-protected 7z archive cannot be changed", archive_path);
        }
        const std::string raw = detail::entry_pathname(reader, entry, archive_path);
        const char* link = archive_entry_hardlink(entry);
        entries.push_back(PresentEntry{
            normalize_archive_path(raw), link == nullptr ? std::string() : normalize_archive_path(link),
            std::max<int64_t>(archive_entry_size(entry), 0),
            archive_entry_filetype(entry) == AE_IFDIR || (!raw.empty() && raw.back() == '/'), false});
    }
}

/// Какие записи перенести, когда часть убирают. Жёсткие ссылки tar хранит содержимое один раз — у
/// первой записи: если убирают её, содержимое переходит к первой из оставшихся.
auto keep_all_but(const Present& present, std::function<bool(const std::string&)> removed)
    -> ArchiveWriter::PlaceEntry {
    std::unordered_map<std::string, std::string> link_of;
    for (const PresentEntry& entry : present.entries()) {
        if (!entry.hard_link.empty() && entry.hard_link != entry.path) link_of[entry.path] = entry.hard_link;
    }
    const auto owner = [link_of](std::string name) {
        for (std::size_t steps = 0; steps <= link_of.size(); ++steps) {
            const auto next = link_of.find(name);
            if (next == link_of.end()) break;
            name = next->second;
        }
        return name;
    };
    std::unordered_map<std::string, std::string> heirs;
    for (const PresentEntry& entry : present.entries()) {
        if (entry.hard_link.empty() || removed(entry.path)) continue;
        const std::string first = owner(entry.path);
        if (removed(first)) heirs.emplace(first, entry.path);
    }
    return [removed = std::move(removed), owner, heirs](const CarriedEntry& entry)
               -> std::optional<CarriedEntry> {
        if (entry.hard_link.empty()) {
            if (!removed(entry.path)) return entry;
            const auto heir = heirs.find(entry.path);
            if (heir == heirs.end()) return std::nullopt;
            return CarriedEntry{heir->second, ""};
        }
        if (removed(entry.path)) return std::nullopt;
        const std::string first = owner(entry.path);
        const auto heir = heirs.find(first);
        if (heir == heirs.end()) return entry;
        if (heir->second == entry.path) return std::nullopt;   // уже перенесена с содержимым
        return CarriedEntry{entry.path, heir->second};
    };
}

/// Новый tar или 7z в черновик: записи прежнего — потоком, за ними добавленное.
auto stream_rewrite(const ArchiveEdit& edit,
                    ArchiveFormat format,
                    const Present& present,
                    const ArchiveWriter::PlaceEntry& place,
                    const AddPlan& plan,
                    const std::atomic<bool>* cancelled,
                    ArchiveOps::ArchiveProgressCallback progress_callback) -> common::Result<void> {
    int64_t bytes_total = plan.bytes_total;
    for (const PresentEntry& entry : present.entries()) {
        bytes_total += entry.size;
    }
    const std::size_t files_total = present.entries().size() + plan.directories.size() + plan.files.size();

    ArchiveWriter writer;
    const auto created = writer.create(edit.draft(), format, "", -1, true, std::move(progress_callback),
                                       bytes_total, static_cast<int>(files_total));
    if (!created.has_value()) {
        return created.error();
    }
    writer.set_cancel_flag(cancelled);

    const auto carried = writer.add_archive(edit.path(), place);
    if (!carried.has_value()) {
        return carried.error();
    }
    for (const std::string& directory : plan.directories) {
        const auto added = writer.add_folder(directory);
        if (!added.has_value()) {
            return added.error();
        }
    }
    for (const AddPlan::FileItem& item : plan.files) {
        const auto added = writer.add_file(item.source_path, item.archive_entry);
        if (!added.has_value()) {
            return added.error();
        }
    }
    return writer.finalize();
}

auto is_stream_format(ArchiveFormat format) -> bool {
    return format == ArchiveFormat::TAR || format == ArchiveFormat::TAR_GZ ||
           format == ArchiveFormat::TAR_BZ2 || format == ArchiveFormat::TAR_XZ ||
           format == ArchiveFormat::TAR_ZST || format == ArchiveFormat::TAR_LZ ||
           format == ArchiveFormat::TAR_LZ4 || format == ArchiveFormat::SevenZip;
}

auto read_present(const ArchiveEdit& edit, ArchiveFormat format, const std::atomic<bool>* cancelled)
    -> common::Result<Present> {
    return format == ArchiveFormat::ZIP ? zip_present(edit.path(), cancelled)
                                        : stream_present(edit.path(), cancelled);
}

// True if a normalized ('/'-separated, no leading slash) path has a ".." component: written into an
// archive, such an entry would unpack outside the chosen folder. Defense in depth behind the
// Swift-side name validation.
auto has_dotdot_component(std::string_view path) -> bool {
    size_t start = 0;
    while (start <= path.size()) {
        const size_t slash = path.find('/', start);
        const std::string_view component = (slash == std::string_view::npos)
            ? path.substr(start)
            : path.substr(start, slash - start);
        if (component == "..") {
            return true;
        }
        if (slash == std::string_view::npos) {
            break;
        }
        start = slash + 1;
    }
    return false;
}

}  // namespace

// A ZIP that lost its tail — the central directory — still reads entry by entry: without
// the directory libarchive falls back to its streaming reader, which takes the end of the
// file for the end of the archive and reports nothing wrong (measured: bsdtar lists a zip
// cut in half, exit 0). unzip and Python call that archive corrupt, and so must this check.
// Not through minizip — it quietly REBUILDS a missing directory from the local headers — but
// the way they do it: the end-of-central-directory record must sit in the file's tail, within
// the longest comment a zip may carry.
auto zip_has_central_directory(const std::string& archive_path) -> bool {
    std::ifstream in(archive_path, std::ios::binary | std::ios::ate);
    if (!in) {
        return false;
    }
    const auto size = static_cast<std::size_t>(in.tellg());
    constexpr std::size_t kEocdSize = 22;
    constexpr std::size_t kMaxComment = 65535;
    if (size < kEocdSize) {
        return false;
    }
    const std::size_t tail = std::min(size, kEocdSize + kMaxComment);
    std::string bytes(tail, '\0');
    in.seekg(static_cast<std::streamoff>(size - tail));
    in.read(bytes.data(), static_cast<std::streamsize>(tail));
    static constexpr char kSignature[] = {'P', 'K', 0x05, 0x06};
    return bytes.find(std::string_view(kSignature, sizeof(kSignature))) != std::string::npos;
}

auto ArchiveOps::test_integrity(std::string_view path) -> common::Result<bool> {
    ensure_utf8_ctype();
    auto reader_result = detail::open_for_reading(path);
    if (!reader_result.has_value()) {
        return reader_result.error();
    }
    ArchiveReadPtr reader = std::move(reader_result.value());

    archive_entry* entry = nullptr;
    bool is_zip = false;
    for (;;) {
        const int status = archive_read_next_header(reader.get(), &entry);
        if (status == ARCHIVE_EOF) {
            return is_zip ? zip_has_central_directory(std::string(path)) : true;
        }
        if (status == ARCHIVE_WARN) {
            continue;
        }
        if (status < ARCHIVE_WARN) {
            return false;
        }
        // Known only once a header has been read.
        is_zip = (archive_format(reader.get()) & ARCHIVE_FORMAT_BASE_MASK) == ARCHIVE_FORMAT_ZIP;

        if (!consume_entry_data(reader.get())) {
            return false;
        }
    }
}

auto ArchiveOps::remove_entry(std::string_view archive_path,
                              std::string_view entry_path) -> common::Result<void> {
    return delete_entries(archive_path, {std::string(entry_path)}, nullptr, nullptr);
}

auto ArchiveOps::add_files(std::string_view archive_path,
                           const std::vector<std::string>& file_paths,
                           std::string_view base_path,
                           std::atomic<bool>* cancelled,
                           ArchiveProgressCallback progress_callback,
                           std::string_view password) -> common::Result<void> {
    if (archive_path.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive path cannot be empty");
    }
    if (file_paths.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "No source files were provided",
                          std::string(archive_path));
    }
    const std::string base = normalize_archive_path(base_path);
    if (has_dotdot_component(base)) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive entry path must not contain '..'",
                          std::string(archive_path));
    }

    const auto begun = ArchiveEdit::begin(archive_path, cancelled);
    if (!begun.has_value()) {
        return begun.error();
    }
    ArchiveEdit& edit = *begun.value();
    const auto format_result = detect_format(edit.path());
    if (!format_result.has_value()) {
        return format_result.error();
    }
    const ArchiveFormat format = format_result.value();
    if (format != ArchiveFormat::ZIP && !is_stream_format(format)) {
        return make_error(common::ErrorCode::NotSupported,
                          "Archive format is not supported for adding files",
                          edit.path());
    }

    const auto read = read_present(edit, format, cancelled);
    if (!read.has_value()) {
        return read.error();
    }
    const Present& present = read.value();
    const bool encrypted = present.any_encrypted();
    if (encrypted) {
        const auto checked = zip_check_password(edit.path(), present, std::string(password));
        if (!checked.has_value()) {
            return checked.error();
        }
    }

    const std::vector<std::string> names =
        detail::distinct_entry_names(file_paths, [&](const std::string& name) {
            const std::string entry = join_archive_paths(base, name);
            return present.has_file(entry) || present.has_folder(entry);
        });
    auto gathered = gather_add_plan(file_paths, names, base, edit.state(), cancelled);
    if (!gathered.has_value()) {
        return gathered.error();
    }
    AddPlan& plan = gathered.value();
    const auto fitted = fit_plan(plan, present, edit.path());
    if (!fitted.has_value()) {
        return fitted.error();
    }
    const std::unordered_set<std::string>& replaced = fitted.value();

    if (format == ArchiveFormat::ZIP) {
        // Прежние записи уходят и новые приходят в одном черновике. Раньше это были два шага, каждый
        // со своей заменой архива: отмена или ошибка между ними оставляла архив без файла.
        if (!replaced.empty()) {
            const auto rewritten = zip_rewrite(
                edit.path(), edit.draft(),
                [&](const std::string& entry) -> std::optional<std::string> {
                    return replaced.count(entry) != 0 ? std::nullopt : std::make_optional(entry);
                },
                cancelled, nullptr);
            if (!rewritten.has_value()) {
                return rewritten.error();
            }
        } else if (copyfile(edit.path().c_str(), edit.draft().c_str(), nullptr,
                            COPYFILE_CLONE | COPYFILE_ALL) != 0) {
            // COPYFILE_CLONE: на APFS копия мгновенная и места не занимает, на других дисках — обычная.
            return make_error(common::ErrorCode::IOError,
                              "Failed to stage a working copy of the archive", edit.path());
        }
        const auto appended = zip_append(edit.draft(), plan, encrypted ? std::string(password) : std::string(),
                                         cancelled, std::move(progress_callback));
        if (!appended.has_value()) {
            return appended.error();
        }
        return edit.finish(cancelled);
    }

    const auto rewritten = stream_rewrite(
        edit, format, present,
        keep_all_but(present, [replaced](const std::string& entry) { return replaced.count(entry) != 0; }),
        plan, cancelled, std::move(progress_callback));
    if (!rewritten.has_value()) {
        return rewritten.error();
    }
    return edit.finish(cancelled);
}

auto ArchiveOps::delete_entries(std::string_view archive_path,
                                const std::vector<std::string>& entry_paths,
                                std::atomic<bool>* cancelled,
                                ArchiveProgressCallback progress_callback) -> common::Result<void> {
    if (archive_path.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive path cannot be empty");
    }
    std::unordered_set<std::string> targets;
    for (const std::string& raw : entry_paths) {
        const std::string normalized = normalize_archive_path(raw);
        if (!normalized.empty()) {
            targets.insert(normalized);
        }
    }
    if (targets.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "No archive entries were provided for deletion",
                          std::string(archive_path));
    }

    const auto begun = ArchiveEdit::begin(archive_path, cancelled);
    if (!begun.has_value()) {
        return begun.error();
    }
    ArchiveEdit& edit = *begun.value();
    const auto format_result = detect_format(edit.path());
    if (!format_result.has_value()) {
        return format_result.error();
    }
    const ArchiveFormat format = format_result.value();
    if (format != ArchiveFormat::ZIP && !is_stream_format(format)) {
        return make_error(common::ErrorCode::NotSupported,
                          "Archive format is not supported for deleting entries",
                          edit.path());
    }

    const auto read = read_present(edit, format, cancelled);
    if (!read.has_value()) {
        return read.error();
    }
    const Present& present = read.value();
    const auto removed = [targets](const std::string& entry) { return covers(targets, entry); };
    if (std::none_of(present.entries().begin(), present.entries().end(),
                     [&](const PresentEntry& entry) { return removed(entry.path); })) {
        return make_error(common::ErrorCode::NotFound,
                          "Entry not found in archive",
                          edit.path());
    }

    const auto rewritten = format == ArchiveFormat::ZIP
        ? zip_rewrite(edit.path(), edit.draft(),
                      [&](const std::string& entry) -> std::optional<std::string> {
                          return removed(entry) ? std::nullopt : std::make_optional(entry);
                      },
                      cancelled, progress_callback)
        : stream_rewrite(edit, format, present, keep_all_but(present, removed), AddPlan{}, cancelled,
                         progress_callback);
    if (!rewritten.has_value()) {
        return rewritten.error();
    }
    return edit.finish(cancelled);
}

auto ArchiveOps::rename_entry(std::string_view archive_path,
                              std::string_view old_entry_path,
                              std::string_view new_entry_path,
                              std::atomic<bool>* cancelled,
                              ArchiveProgressCallback progress_callback) -> common::Result<void> {
    if (archive_path.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive path cannot be empty");
    }

    const std::string old_entry = normalize_archive_path(old_entry_path);
    const std::string new_entry = normalize_archive_path(new_entry_path);

    if (old_entry.empty() || new_entry.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Old and new archive entry paths must be non-empty",
                          std::string(archive_path));
    }
    if (has_dotdot_component(old_entry) || has_dotdot_component(new_entry)) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive entry path must not contain '..'",
                          std::string(archive_path));
    }
    if (old_entry == new_entry) {
        return {};
    }

    const auto begun = ArchiveEdit::begin(archive_path, cancelled);
    if (!begun.has_value()) {
        return begun.error();
    }
    ArchiveEdit& edit = *begun.value();
    const auto format_result = detect_format(edit.path());
    if (!format_result.has_value()) {
        return format_result.error();
    }
    const ArchiveFormat format = format_result.value();
    if (format != ArchiveFormat::ZIP && !is_stream_format(format)) {
        return make_error(common::ErrorCode::NotSupported,
                          "Archive format is not supported for renaming entries",
                          edit.path());
    }

    const auto read = read_present(edit, format, cancelled);
    if (!read.has_value()) {
        return read.error();
    }
    const Present& present = read.value();
    // Кто останется под своим именем: новое имя не должно быть занято никем из них. Сама запись не
    // в счёт — иначе не сменить регистр букв.
    std::vector<PresentEntry> others;
    for (const PresentEntry& entry : present.entries()) {
        if (!is_same_or_child(entry.path, old_entry)) others.push_back(entry);
    }
    if (others.size() == present.entries().size()) {
        return make_error(common::ErrorCode::NotFound,
                          "Entry not found in archive",
                          edit.path());
    }
    const Present rest(std::move(others));
    if (rest.has_file(new_entry) || rest.has_folder(new_entry)) {
        return make_error(common::ErrorCode::AlreadyExists,
                          "Destination entry already exists",
                          new_entry);
    }

    const auto renamed = [&](const std::string& entry) {
        return is_same_or_child(entry, old_entry) ? new_entry + entry.substr(old_entry.size()) : entry;
    };
    const auto rewritten = format == ArchiveFormat::ZIP
        ? zip_rewrite(edit.path(), edit.draft(),
                      [&](const std::string& entry) -> std::optional<std::string> { return renamed(entry); },
                      cancelled, progress_callback)
        : stream_rewrite(edit, format, present,
                         [&](const CarriedEntry& entry) -> std::optional<CarriedEntry> {
                             return CarriedEntry{renamed(entry.path), renamed(entry.hard_link)};
                         },
                         AddPlan{}, cancelled, progress_callback);
    if (!rewritten.has_value()) {
        return rewritten.error();
    }
    return edit.finish(cancelled);
}

auto ArchiveOps::detect_format(std::string_view path) -> common::Result<ArchiveFormat> {
    ensure_utf8_ctype();
    if (path.empty()) {
        return make_error(common::ErrorCode::InvalidArgument,
                          "Archive path cannot be empty");
    }

    const stdfs::path archive_path(path);
    std::error_code ec;
    if (!stdfs::exists(archive_path, ec)) {
        return make_error(common::ErrorCode::NotFound,
                          "Archive does not exist",
                          archive_path.string());
    }
    if (ec) {
        return make_error(common::ErrorCode::IOError,
                          "Failed to access archive path",
                          archive_path.string());
    }

    std::ifstream input(archive_path, std::ios::binary);
    if (!input.is_open()) {
        return make_error(common::ErrorCode::IOError,
                          "Failed to open archive",
                          archive_path.string());
    }

    std::array<unsigned char, 512> header{};
    input.read(reinterpret_cast<char*>(header.data()), static_cast<std::streamsize>(header.size()));
    const std::streamsize read_bytes = input.gcount();
    if (read_bytes <= 0) {
        return make_error(common::ErrorCode::ArchiveError,
                          "Unknown or corrupted archive format",
                          archive_path.string());
    }

    auto detected = detect_magic_format(header, static_cast<std::size_t>(read_bytes));
    if (!detected.has_value()) {
        // ISO9660's "CD001" sits at byte 32769 — past this header. Cheap to check, and only
        // reached when nothing else matched.
        std::ifstream iso_probe(archive_path, std::ios::binary);
        std::array<char, 5> iso_sig{};
        iso_probe.seekg(32769, std::ios::beg);
        iso_probe.read(iso_sig.data(), static_cast<std::streamsize>(iso_sig.size()));
        if (iso_probe.gcount() == static_cast<std::streamsize>(iso_sig.size()) &&
            iso_sig[0] == 'C' && iso_sig[1] == 'D' && iso_sig[2] == '0' &&
            iso_sig[3] == '0' && iso_sig[4] == '1') {
            detected = ArchiveFormat::ISO;
        }
    }
    if (!detected.has_value()) {
        return make_error(common::ErrorCode::ArchiveError,
                          "Unknown or corrupted archive format",
                          archive_path.string());
    }

    const auto hint = format_hint_from_extension(archive_path.string());
    if (hint.has_value() && hint.value() != detected.value()) {
        return make_error(common::ErrorCode::ArchiveError,
                          "Unknown or corrupted archive format",
                          archive_path.string());
    }

    return detected.value();
}

void ArchiveOps::cancel_current_operation() {
    g_archive_ops_cancelled.store(true, std::memory_order_relaxed);
}

void ArchiveOps::reset_cancelled() {
    g_archive_ops_cancelled.store(false, std::memory_order_relaxed);
}

}  // namespace fcxl::archive
