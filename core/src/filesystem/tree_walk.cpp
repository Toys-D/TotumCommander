#include "fcxl/filesystem/tree_walk.h"

#include <algorithm>
#include <string>
#include <string_view>
#include <utility>

#include <sys/stat.h>

namespace fcxl::fs {
namespace {

/// Where macOS shows the whole data volume a second time.
constexpr std::string_view kDataVolume = "/System/Volumes/Data/";

/// Whether @p path lies in the folder @p folder.
auto lies_in(const std::filesystem::path& path, const std::filesystem::path& folder) -> bool {
    return std::mismatch(folder.begin(), folder.end(), path.begin(), path.end()).first ==
           folder.end();
}

}  // namespace

TreeWalk::TreeWalk(const std::filesystem::path& root, std::error_code& ec)
    : root_(root.lexically_normal()) {
    if (!root_.has_filename() && root_.has_relative_path()) {
        root_ = root_.parent_path();   // "/System/" is "/System"
    }
    ec.clear();
    if (enter(root, ec) && is_second_view()) {
        skip_children();
        next();
    }
}

/// Whether the walk stands on a folder of the data volume that it also meets under its short
/// name: "/System/Volumes/Data/Users" when "/Users" lies in the same walk.
auto TreeWalk::is_second_view() const -> bool {
    const std::string& path = entry().path().native();
    if (!path.starts_with(kDataVolume)) return false;
    const std::filesystem::path twin = path.substr(kDataVolume.size() - 1);
    if (!lies_in(twin, root_)) return false;
    struct stat here {}, there {};
    return ::lstat(path.c_str(), &here) == 0 && S_ISDIR(here.st_mode) &&
           ::lstat(twin.c_str(), &there) == 0 && here.st_dev == there.st_dev &&
           here.st_ino == there.st_ino;
}

auto TreeWalk::entry() const -> const std::filesystem::directory_entry& {
    return *levels_.back().position;
}

/// Opens @p folder and stands on its first entry. False when it will not open (then @p ec says
/// why) or has nothing in it.
auto TreeWalk::enter(const std::filesystem::path& folder, std::error_code& ec) -> bool {
    std::filesystem::directory_iterator position(folder, ec);
    if (ec || position == std::filesystem::directory_iterator()) {
        return false;
    }
    levels_.push_back({folder, std::move(position)});
    return true;
}

void TreeWalk::next() {
    step();
    while (!at_end() && is_second_view()) {
        skip_children();
        step();
    }
}

void TreeWalk::step() {
    const bool descend = std::exchange(descend_, true);
    if (descend) {
        std::error_code link_ec;
        std::error_code type_ec;
        const std::filesystem::directory_entry& current = entry();
        const bool is_link = current.is_symlink(link_ec);
        if (!link_ec && !is_link && current.is_directory(type_ec) && !type_ec) {
            // A copy: `current` lives in the level this may push another one on top of.
            const std::filesystem::path folder = current.path();
            std::error_code open_ec;
            if (enter(folder, open_ec)) {
                return;
            }
            if (open_ec) {
                unread_.push_back(folder);
            }
        }
    }

    while (!levels_.empty()) {
        Level& level = levels_.back();
        std::error_code step_ec;
        level.position.increment(step_ec);
        if (step_ec) {
            unread_.push_back(level.folder);   // the rest of this folder was not handed over
        } else if (level.position != std::filesystem::directory_iterator()) {
            return;
        }
        levels_.pop_back();
    }
}

}  // namespace fcxl::fs
