#pragma once
/// @file tree_walk.h
#include <filesystem>
#include <system_error>
#include <vector>
namespace fcxl::fs {

/// A walk over a folder and everything under it that a folder it cannot open does not stop.
///
/// `std::filesystem::recursive_directory_iterator` has one answer to a folder it cannot enter: it
/// becomes its own end, and whatever had not been visited yet is lost without a word.
/// `skip_permission_denied` covers a single reason — EACCES. The two that happen on this system
/// every day are others: EPERM, which is how macOS privacy protection refuses a folder, and
/// ENOENT, a folder deleted while the walk was on its way to it. One such folder in a tree of
/// thousands turned the answer into whatever had been seen before it.
///
/// Here such a folder is noted in `unread()` and the walk goes on with its neighbours. The caller
/// decides what to say about it, but it can no longer be missed by accident.
///
/// Order and scope are those of the standard walk: a folder comes before its contents, and a
/// symbolic link to a folder is an entry, never a way in.
///
/// One thing the standard walk shows and this one does not: the second view of the data volume.
/// macOS shows "/Users" (a firmlink) and the very same folder at "/System/Volumes/Data/Users"; a
/// walk from "/" met every file of the person twice, and the search for copies then called each
/// file a copy of itself. A folder whose short name lies in the same walk is left to that name.
class TreeWalk {
public:
    /// @p ec is set when @p root itself will not open; the walk is then at its end.
    TreeWalk(const std::filesystem::path& root, std::error_code& ec);

    [[nodiscard]] auto at_end() const -> bool { return levels_.empty(); }
    [[nodiscard]] auto entry() const -> const std::filesystem::directory_entry&;

    /// Do not go into the folder the walk stands on.
    void skip_children() { descend_ = false; }
    void next();

    /// Folders whose contents were not seen, or not seen to the end, in the order they were met.
    [[nodiscard]] auto unread() const -> const std::vector<std::filesystem::path>& {
        return unread_;
    }

private:
    struct Level {
        std::filesystem::path folder;
        std::filesystem::directory_iterator position;
    };
    auto enter(const std::filesystem::path& folder, std::error_code& ec) -> bool;
    void step();
    [[nodiscard]] auto is_second_view() const -> bool;

    std::filesystem::path root_;
    std::vector<Level> levels_;
    std::vector<std::filesystem::path> unread_;
    bool descend_ = true;
};

}  // namespace fcxl::fs
