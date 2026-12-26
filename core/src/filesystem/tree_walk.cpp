#include "fcxl/filesystem/tree_walk.h"

#include <utility>

namespace fcxl::fs {

TreeWalk::TreeWalk(const std::filesystem::path& root, std::error_code& ec) {
    ec.clear();
    enter(root, ec);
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
