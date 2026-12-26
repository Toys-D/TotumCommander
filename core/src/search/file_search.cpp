#include "fcxl/search/file_search.h"

#include "fcxl/search/exclusions.h"

#include <algorithm>
#include <chrono>
#include <mutex>
#include <optional>
#include <string>
#include <system_error>
#include <unordered_set>

#include "fcxl/filesystem/tree_walk.h"
#include "fcxl/search/name_match.h"
#include "fcxl/search/text_regex.h"

namespace fcxl::search {
namespace {

std::mutex g_state_mutex;
std::unordered_set<const FileSearch*> g_active_searches;

auto set_searching_state(const FileSearch* search, bool searching) -> void {
    std::lock_guard<std::mutex> lock(g_state_mutex);
    if (searching) {
        g_active_searches.insert(search);
    } else {
        g_active_searches.erase(search);
    }
}

auto is_searching_state(const FileSearch* search) -> bool {
    std::lock_guard<std::mutex> lock(g_state_mutex);
    return g_active_searches.find(search) != g_active_searches.end();
}

auto map_error_code(const std::error_code& ec,
                    std::string message,
                    const std::filesystem::path& path = std::filesystem::path()) -> common::Error {
    if (!ec) {
        return common::Error::make(common::ErrorCode::Unknown, std::move(message), path.string());
    }

    common::ErrorCode code = common::ErrorCode::IOError;
    switch (static_cast<std::errc>(ec.value())) {
        case std::errc::no_such_file_or_directory:
            code = common::ErrorCode::NotFound;
            break;
        case std::errc::permission_denied:
        case std::errc::operation_not_permitted:   // macOS privacy protection says it this way
            code = common::ErrorCode::PermissionDenied;
            break;
        case std::errc::file_exists:
            code = common::ErrorCode::AlreadyExists;
            break;
        case std::errc::not_a_directory:
            code = common::ErrorCode::NotADirectory;
            break;
        case std::errc::invalid_argument:
            code = common::ErrorCode::InvalidArgument;
            break;
        case std::errc::filename_too_long:
            code = common::ErrorCode::NameTooLong;
            break;
        default:
            code = common::ErrorCode::IOError;
            break;
    }

    return common::Error::make(code, std::move(message), path.string());
}

auto to_system_clock_time(std::filesystem::file_time_type file_time)
    -> std::chrono::system_clock::time_point {
    const auto file_now = std::filesystem::file_time_type::clock::now();
    const auto system_now = std::chrono::system_clock::now();
    return std::chrono::time_point_cast<std::chrono::system_clock::duration>(
        file_time - file_now + system_now);
}

auto permissions_to_string(std::filesystem::perms perms) -> std::string {
    auto rwx = [perms](std::filesystem::perms r,
                       std::filesystem::perms w,
                       std::filesystem::perms x) -> std::string {
        std::string result;
        result.reserve(3);
        result.push_back((perms & r) != std::filesystem::perms::none ? 'r' : '-');
        result.push_back((perms & w) != std::filesystem::perms::none ? 'w' : '-');
        result.push_back((perms & x) != std::filesystem::perms::none ? 'x' : '-');
        return result;
    };

    std::string value;
    value.reserve(9);
    value += rwx(std::filesystem::perms::owner_read,
                 std::filesystem::perms::owner_write,
                 std::filesystem::perms::owner_exec);
    value += rwx(std::filesystem::perms::group_read,
                 std::filesystem::perms::group_write,
                 std::filesystem::perms::group_exec);
    value += rwx(std::filesystem::perms::others_read,
                 std::filesystem::perms::others_write,
                 std::filesystem::perms::others_exec);
    return value;
}

auto has_date_from_filter(const common::SearchFilter& filter) -> bool {
    return filter.date_from.time_since_epoch() != std::chrono::system_clock::duration::zero();
}

auto has_date_to_filter(const common::SearchFilter& filter) -> bool {
    return filter.date_to.time_since_epoch() != std::chrono::system_clock::duration::zero();
}

auto has_size_filter(const common::SearchFilter& filter) -> bool {
    return filter.min_size > 0 || filter.max_size < UINT64_MAX;
}

}  // namespace

auto FileSearch::search(std::string_view root_path,
                        const common::SearchFilter& filter,
                        SearchResultCallback on_found,
                        ScanProgressCallback on_scan_dir)
    -> common::Result<std::vector<common::FileEntry>> {
    if (root_path.empty()) {
        return common::Error::make(common::ErrorCode::InvalidArgument,
                                   "Root path cannot be empty");
    }

    const std::filesystem::path root(root_path);
    std::error_code ec;
    const bool exists = std::filesystem::exists(root, ec);
    if (ec) {
        return map_error_code(ec, "Failed to check root path existence", root);
    }
    if (!exists) {
        return common::Error::make(common::ErrorCode::NotFound,
                                   "Root path does not exist",
                                   root.string());
    }

    const bool is_directory = std::filesystem::is_directory(root, ec);
    if (ec) {
        return map_error_code(ec, "Failed to inspect root path type", root);
    }
    if (!is_directory) {
        return common::Error::make(common::ErrorCode::NotADirectory,
                                   "Root path is not a directory",
                                   root.string());
    }

    std::optional<TextRegex> regex;
    std::optional<NameMaskSet> name_mask;
    if (filter.use_regex && !filter.name_pattern.empty()) {
        // Capitals are not told from small letters, as in a mask: this tab has no switch for it,
        // and the disk itself does not tell them apart. "(?-i)" in the expression asks for it.
        regex = TextRegex::compile(to_composed_form(filter.name_pattern), false);
        if (!regex) {
            return common::Error::make(common::ErrorCode::InvalidArgument,
                                       "Invalid regex pattern",
                                       root.string());
        }
    } else if (!filter.name_pattern.empty()) {
        // Worked out once: every name in the tree is matched against the same masks.
        name_mask.emplace(filter.name_pattern);
    }

    cancelled_ = false;
    unchecked_.clear();
    set_searching_state(this, true);
    struct SearchStateGuard {
        explicit SearchStateGuard(const FileSearch* search) : search_(search) {}
        ~SearchStateGuard() {
            set_searching_state(search_, false);
            const_cast<FileSearch*>(search_)->cancelled_ = false;
        }
        const FileSearch* search_;
    } guard(this);

    std::vector<common::FileEntry> results;
    fs::TreeWalk walk(root, ec);
    if (ec) {
        return map_error_code(ec, "Failed to iterate root path", root);
    }

    for (; !walk.at_end(); walk.next()) {
        if (cancelled_) {
            break;
        }

        const std::filesystem::directory_entry& dir_entry = walk.entry();
        const std::filesystem::path entry_path = dir_entry.path();
        const std::string name = entry_path.filename().string();

        const bool is_directory_entry = dir_entry.is_directory(ec);
        if (ec) {
            continue;
        }

        // Report the directory being entered so the UI can show a "scanning …" status.
        if (is_directory_entry && on_scan_dir) {
            on_scan_dir(entry_path.string());
        }

        if (!filter.recursive && is_directory_entry) {
            walk.skip_children();
        }

        // An excluded name is skipped — and an excluded DIRECTORY is never entered, which is
        // where the time goes: a home folder is mostly build caches, and reading them only to
        // throw the results away is the slow way to get the same answer.
        if (is_excluded(name, filter.exclude_patterns)) {
            if (is_directory_entry) {
                walk.skip_children();
            }
            continue;
        }

        // Hidden means the whole subtree: a hidden directory is not entered, or everything
        // inside ".git" would come back as an ordinary find. A directory is asked about its
        // flag here, because that decides the descent; a file is asked only once it has
        // matched, so the walk does not pay for a second look at every file in the tree.
        bool hidden = is_hidden_name(name);
        if (!filter.include_hidden) {
            if (!hidden && is_directory_entry) {
                hidden = has_hidden_flag(entry_path);
            }
            if (hidden) {
                if (is_directory_entry) {
                    walk.skip_children();
                }
                continue;
            }
        }

        const bool is_regular_file = dir_entry.is_regular_file(ec);
        if (ec) {
            continue;
        }

        // A size is asked of files. A folder has none to compare — what is inside it was never
        // added up — so with a size asked for it is no answer, the same as in the Spotlight tab;
        // it used to pass every time and stand above the files that were wanted.
        if (has_size_filter(filter) && !is_regular_file) {
            continue;
        }

        // Apply type filter
        if (filter.type_filter == common::FileTypeFilter::FilesOnly && !is_regular_file) {
            continue;
        }
        if (filter.type_filter == common::FileTypeFilter::DirsOnly && !is_directory_entry) {
            continue;
        }
        if (filter.type_filter == common::FileTypeFilter::All && !is_regular_file && !is_directory_entry) {
            continue;
        }

        if (regex) {
            // The pattern was composed when it was compiled; the name has to meet it in the same
            // form, since the one the file system holds is whichever the writer happened to use.
            const auto answer = regex->find(to_composed_form(name), &cancelled_);
            if (answer.outcome == TextRegex::Outcome::GaveUp && !cancelled_) {
                unchecked_.push_back(entry_path);
            }
            if (answer.outcome != TextRegex::Outcome::Found) {
                continue;
            }
        } else if (name_mask && !name_mask->matches(name)) {
            continue;
        }

        if (!filter.include_hidden && !is_directory_entry && has_hidden_flag(entry_path)) {
            continue;
        }
        if (filter.include_hidden && !hidden) {
            hidden = has_hidden_flag(entry_path);
        }

        uint64_t size = 0;
        if (is_regular_file) {
            size = static_cast<uint64_t>(dir_entry.file_size(ec));
            if (ec) {
                ec.clear();
                size = 0;
            }
            if (size < filter.min_size || size > filter.max_size) {
                continue;
            }
        }

        const auto modified_file_time = dir_entry.last_write_time(ec);
        if (ec) {
            continue;
        }
        const auto modified_time = to_system_clock_time(modified_file_time);

        if (has_date_from_filter(filter) && modified_time < filter.date_from) {
            continue;
        }
        if (has_date_to_filter(filter) && modified_time > filter.date_to) {
            continue;
        }

        const std::filesystem::file_status status = dir_entry.symlink_status(ec);
        if (ec) {
            continue;
        }

        common::FileEntry entry;
        entry.path = entry_path;
        entry.name = name;
        entry.extension = entry_path.extension().string();
        entry.type = is_directory_entry ? common::EntryType::Directory : common::EntryType::File;
        entry.size = size;
        entry.date_modified = modified_time;
        entry.date_created = modified_time;
        entry.is_hidden = hidden;
        entry.is_symlink = std::filesystem::is_symlink(status);
        entry.permissions = permissions_to_string(status.permissions());
        entry.owner.clear();
        entry.group.clear();

        if (on_found) {
            on_found(entry);
        }
        results.push_back(std::move(entry));
    }
    unchecked_.insert(unchecked_.end(), walk.unread().begin(), walk.unread().end());

    // Sort: directories first, then by name
    std::sort(results.begin(), results.end(), [](const common::FileEntry& a, const common::FileEntry& b) {
        if (a.type != b.type) {
            return a.type == common::EntryType::Directory;
        }
        return a.name < b.name;
    });

    return results;
}

void FileSearch::cancel() { cancelled_ = true; }

auto FileSearch::is_searching() const -> bool { return is_searching_state(this); }

}  // namespace fcxl::search
