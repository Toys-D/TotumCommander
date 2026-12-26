#pragma once
/// @file dir_diff.h
#include <filesystem>
#include <string_view>
#include <vector>
#include "fcxl/common/error.h"
namespace fcxl::compare {
enum class DirEntryStatus { Same, Different, LeftOnly, RightOnly };
struct DirDiffEntry { std::filesystem::path relative_path; DirEntryStatus status; bool is_directory = false; };
class DirDiff {
public:
    [[nodiscard]] auto compare(std::string_view dir_a, std::string_view dir_b, bool by_content = false) -> common::Result<std::vector<DirDiffEntry>>;
    /// Folders (relative paths) that would not open on one side or the other in the last
    /// compare(). Neither they nor anything inside them is in its answer: what cannot be seen on
    /// the left is not "only on the right", and a sync built on that would copy over it.
    [[nodiscard]] auto unread_folders() const -> const std::vector<std::filesystem::path>& { return unread_folders_; }
private:
    std::vector<std::filesystem::path> unread_folders_;
};
} // namespace fcxl::compare
