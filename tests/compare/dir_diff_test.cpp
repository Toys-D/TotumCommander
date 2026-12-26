#include <gtest/gtest.h>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <system_error>
#include <vector>

#include <unistd.h>

#include "fcxl/compare/dir_diff.h"

using namespace fcxl;
namespace stdfs = std::filesystem;

class DirDiffTest : public ::testing::Test {
protected:
    void SetUp() override {
        const auto unique = std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count());
        root_ = stdfs::temp_directory_path() / ("fcxl_test_dir_diff_" + unique);
        stdfs::create_directories(left_ = root_ / "left");
        stdfs::create_directories(right_ = root_ / "right");
    }

    void TearDown() override {
        std::error_code ec;
        stdfs::remove_all(root_, ec);
    }

    static void write(const stdfs::path& path, std::string_view content) {
        std::ofstream ofs(path, std::ios::binary);
        ofs << content;
    }

    auto compare(bool by_content = false) -> std::vector<compare::DirDiffEntry> {
        auto result = compare::DirDiff{}.compare(left_.string(), right_.string(), by_content);
        EXPECT_TRUE(result.has_value());
        return result.has_value() ? result.value() : std::vector<compare::DirDiffEntry>{};
    }

    stdfs::path root_;
    stdfs::path left_;
    stdfs::path right_;
};

TEST_F(DirDiffTest, should_sort_entries_into_same_different_and_one_sided) {
    write(left_ / "same.txt", "abc");
    write(right_ / "same.txt", "abc");
    write(left_ / "other.txt", "abc");
    write(right_ / "other.txt", "abcdef");
    write(left_ / "left.txt", "x");
    write(right_ / "right.txt", "x");

    const auto entries = compare();
    auto status_of = [&entries](std::string_view name) {
        const auto found = std::find_if(entries.begin(), entries.end(), [name](const auto& entry) {
            return entry.relative_path == stdfs::path(name);
        });
        EXPECT_NE(found, entries.end()) << name;
        return found != entries.end() ? found->status : compare::DirEntryStatus::Same;
    };
    EXPECT_EQ(entries.size(), 4U);
    EXPECT_EQ(status_of("same.txt"), compare::DirEntryStatus::Same);
    EXPECT_EQ(status_of("other.txt"), compare::DirEntryStatus::Different);
    EXPECT_EQ(status_of("left.txt"), compare::DirEntryStatus::LeftOnly);
    EXPECT_EQ(status_of("right.txt"), compare::DirEntryStatus::RightOnly);
}

// macOS keeps a name in the form it was written: Finder and everything through Cocoa write it
// decomposed ("ё" = "е" + U+0308), a terminal or another system — composed. One name on screen,
// two byte strings — and the same file used to show up as "only left" plus "only right".
constexpr std::string_view kComposed = "отчёт";        // "ё" одним знаком
constexpr std::string_view kDecomposed = "отчёт";     // "е" + U+0308

TEST_F(DirDiffTest, should_pair_one_name_written_in_two_unicode_forms) {
    stdfs::create_directories(left_ / kDecomposed);
    stdfs::create_directories(right_ / kComposed);
    write(left_ / kDecomposed / "файл.txt", "один");
    write(right_ / kComposed / "файл.txt", "один");
    write(left_ / (std::string(kDecomposed) + ".pdf"), "отчёт");
    write(right_ / (std::string(kComposed) + ".pdf"), "отчёт, но другой");

    const auto entries = compare(true);
    ASSERT_EQ(entries.size(), 3U) << "пара, а не «только слева» + «только справа»";
    for (const auto& entry : entries) {
        EXPECT_NE(entry.status, compare::DirEntryStatus::LeftOnly) << entry.relative_path;
        EXPECT_NE(entry.status, compare::DirEntryStatus::RightOnly) << entry.relative_path;
    }
    EXPECT_TRUE(entries[0].is_directory);
    EXPECT_EQ(entries[0].relative_path, stdfs::path(kDecomposed)) << "написание левой стороны";
    const auto pdf = std::find_if(entries.begin(), entries.end(), [](const auto& entry) {
        return entry.relative_path.extension() == ".pdf";
    });
    ASSERT_NE(pdf, entries.end());
    EXPECT_EQ(pdf->status, compare::DirEntryStatus::Different) << "содержимое сверено с правым файлом";
}

// Ярлык сам на себя (или путь, который не разрешается: облако без ответа, нет прав) — сравнение
// бросало filesystem_error из relative(), его никто не ловил, и Totum падал целиком.
TEST_F(DirDiffTest, should_not_throw_on_a_symlink_pointing_to_itself) {
    stdfs::create_symlink("loop", left_ / "loop");
    write(right_ / "file.txt", "x");

    std::vector<compare::DirDiffEntry> entries;
    EXPECT_NO_THROW(entries = compare());
    const auto loop = std::find_if(entries.begin(), entries.end(), [](const auto& entry) {
        return entry.relative_path == stdfs::path("loop");
    });
    ASSERT_NE(loop, entries.end());
    EXPECT_EQ(loop->status, compare::DirEntryStatus::LeftOnly);
}

// Ярлык внутри папки называется своим именем, а не путём того, на что указывает.
TEST_F(DirDiffTest, should_name_a_symlink_by_its_own_name) {
    stdfs::create_directories(root_ / "outside");
    stdfs::create_directory_symlink(root_ / "outside", left_ / "link");
    stdfs::create_directory_symlink(root_ / "outside", right_ / "link");

    std::vector<compare::DirDiffEntry> entries;
    EXPECT_NO_THROW(entries = compare());
    ASSERT_EQ(entries.size(), 1U);
    EXPECT_EQ(entries[0].relative_path, stdfs::path("link"));
    EXPECT_EQ(entries[0].status, compare::DirEntryStatus::Same);
}

// Two equal trees, one folder of the left one closed. The walk used to end there, and everything
// after it was reported as "only on the right" — a sync would have copied it all over the left.
TEST_F(DirDiffTest, should_not_call_the_unseen_missing) {
    if (::geteuid() == 0) GTEST_SKIP() << "root opens everything";
    for (int index = 0; index < 10; ++index) {
        const auto name = "folder" + std::to_string(index);
        for (const auto& side : {left_, right_}) {
            stdfs::create_directories(side / name);
            write(side / name / "file.txt", "same");
        }
    }
    const auto closed = left_ / "folder4";
    stdfs::permissions(closed, stdfs::perms::none);
    compare::DirDiff diff;
    const auto result = diff.compare(left_.string(), right_.string());
    stdfs::permissions(closed, stdfs::perms::owner_all);

    ASSERT_TRUE(result.has_value());
    EXPECT_EQ(result.value().size(), static_cast<std::size_t>(18));   // nine folders, nine files
    for (const auto& entry : result.value()) {
        EXPECT_EQ(entry.status, compare::DirEntryStatus::Same) << entry.relative_path;
        EXPECT_NE(entry.relative_path.begin()->string(), "folder4");
    }
    EXPECT_EQ(diff.unread_folders(), (std::vector<stdfs::path>{"folder4"}));
}

TEST_F(DirDiffTest, should_fail_when_one_of_the_two_folders_will_not_open) {
    if (::geteuid() == 0) GTEST_SKIP() << "root opens everything";
    write(right_ / "file.txt", "x");
    stdfs::permissions(left_, stdfs::perms::none);
    compare::DirDiff diff;
    const auto result = diff.compare(left_.string(), right_.string());
    stdfs::permissions(left_, stdfs::perms::owner_all);

    EXPECT_FALSE(result.has_value());
}
