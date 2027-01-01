#include <gtest/gtest.h>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <system_error>
#include <vector>

#include <sys/stat.h>
#include <unistd.h>

#include "fcxl/filesystem/tree_walk.h"

using namespace fcxl;
namespace stdfs = std::filesystem;

class TreeWalkTest : public ::testing::Test {
protected:
    void SetUp() override {
        const auto unique = std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count());
        root_ = stdfs::temp_directory_path() / ("fcxl_test_tree_walk_" + unique);
        for (const char* folder : {"a/deep/deeper", "b", "c/empty"}) {
            stdfs::create_directories(root_ / folder);
        }
        for (const char* file : {"top.txt", "a/1.txt", "a/deep/2.txt", "a/deep/deeper/3.txt",
                                 "b/4.txt"}) {
            std::ofstream(root_ / file) << "x";
        }
        stdfs::create_directory_symlink(root_ / "a", root_ / "link");
    }

    void TearDown() override {
        std::error_code ec;
        stdfs::remove_all(root_, ec);
    }

    static auto sorted(std::vector<std::string> paths) -> std::vector<std::string> {
        std::sort(paths.begin(), paths.end());
        return paths;
    }

    stdfs::path root_;
};

TEST_F(TreeWalkTest, should_visit_what_the_standard_walk_visits_in_the_same_order) {
    std::vector<std::string> expected;
    for (const auto& entry : stdfs::recursive_directory_iterator(root_)) {
        expected.push_back(entry.path().string());
    }
    std::vector<std::string> seen;
    std::error_code ec;
    fs::TreeWalk walk(root_, ec);
    ASSERT_FALSE(ec);
    for (; !walk.at_end(); walk.next()) seen.push_back(walk.entry().path().string());

    EXPECT_EQ(seen.size(), static_cast<std::size_t>(12));
    EXPECT_EQ(seen, expected);
    EXPECT_TRUE(walk.unread().empty());
}

TEST_F(TreeWalkTest, should_not_go_into_a_folder_it_is_told_to_skip) {
    std::vector<std::string> seen;
    std::error_code ec;
    fs::TreeWalk walk(root_, ec);
    for (; !walk.at_end(); walk.next()) {
        const auto name = walk.entry().path().lexically_relative(root_).string();
        seen.push_back(name);
        if (name == "a") walk.skip_children();
    }
    EXPECT_EQ(sorted(seen), (std::vector<std::string>{"a", "b", "b/4.txt", "c", "c/empty", "link",
                                                      "top.txt"}));
}

TEST_F(TreeWalkTest, should_note_a_closed_folder_and_go_on) {
    if (::geteuid() == 0) GTEST_SKIP() << "root opens everything";
    stdfs::permissions(root_ / "a/deep", stdfs::perms::none);
    std::vector<std::string> seen;
    std::error_code ec;
    fs::TreeWalk walk(root_, ec);
    for (; !walk.at_end(); walk.next()) {
        seen.push_back(walk.entry().path().lexically_relative(root_).string());
    }
    stdfs::permissions(root_ / "a/deep", stdfs::perms::owner_all);

    EXPECT_EQ(sorted(seen), (std::vector<std::string>{"a", "a/1.txt", "a/deep", "b", "b/4.txt", "c",
                                                      "c/empty", "link", "top.txt"}));
    EXPECT_EQ(walk.unread(), (std::vector<stdfs::path>{root_ / "a/deep"}));
}

TEST_F(TreeWalkTest, should_report_a_root_that_will_not_open) {
    std::error_code ec;
    const fs::TreeWalk missing(root_ / "nowhere", ec);
    EXPECT_TRUE(ec);
    EXPECT_TRUE(missing.at_end());

    const fs::TreeWalk empty(root_ / "c/empty", ec);
    EXPECT_FALSE(ec);
    EXPECT_TRUE(empty.at_end());
}

// macOS shows the data volume in two places: "/Users" is a firmlink, and the same folder also
// lies at "/System/Volumes/Data/Users". A walk from the root must see it once, by its short name.
namespace {

const stdfs::path kData = "/System/Volumes/Data";

auto same_folder(const stdfs::path& a, const stdfs::path& b) -> bool {
    struct stat left {}, right {};
    return ::lstat(a.c_str(), &left) == 0 && ::lstat(b.c_str(), &right) == 0 &&
           left.st_dev == right.st_dev && left.st_ino == right.st_ino;
}

/// What a walk from @p root shows directly in the data volume; nothing else is entered.
auto data_volume_entries(const stdfs::path& root) -> std::vector<stdfs::path> {
    std::vector<stdfs::path> seen;
    std::error_code ec;
    fs::TreeWalk walk(root, ec);
    for (; !walk.at_end(); walk.next()) {
        const stdfs::path path = walk.entry().path();
        if (path.parent_path() == kData) seen.push_back(path);
        if (path != "/System" && path != "/System/Volumes" && path != kData) walk.skip_children();
    }
    return seen;
}

}  // namespace

TEST(TreeWalkFirmlinkTest, should_show_the_data_volume_once_when_walking_from_the_root) {
    if (!same_folder("/Users", kData / "Users")) GTEST_SKIP() << "no firmlinks here";
    for (const auto& path : data_volume_entries("/")) {
        EXPECT_FALSE(same_folder(path, "/" / path.filename()))
            << path << " was already met as /" << path.filename().string();
    }
}

TEST(TreeWalkFirmlinkTest, should_show_the_data_volume_when_the_short_names_are_out_of_the_walk) {
    if (!same_folder("/Users", kData / "Users")) GTEST_SKIP() << "no firmlinks here";
    for (const char* root : {"/System/Volumes", "/System/Volumes/Data"}) {
        const auto seen = data_volume_entries(root);
        EXPECT_NE(std::find(seen.begin(), seen.end(), kData / "Users"), seen.end()) << root;
    }
}
