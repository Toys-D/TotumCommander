#include <gtest/gtest.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

#include "fcxl/archive/archive_ops.h"
#include "fcxl/archive/archive_reader.h"
#include "fcxl/archive/archive_writer.h"

using namespace fcxl;
namespace stdfs = std::filesystem;

class ArchiveOpsTest : public ::testing::Test {
protected:
    void SetUp() override {
        const auto unique = std::to_string(
            std::chrono::steady_clock::now().time_since_epoch().count());
        test_dir_ = stdfs::temp_directory_path() / ("fcxl_test_archive_ops_" + unique);
        stdfs::create_directories(test_dir_);
    }

    void TearDown() override {
        std::error_code ec;
        stdfs::remove_all(test_dir_, ec);
    }

    static void write_file(const stdfs::path& path, std::string_view content) {
        stdfs::create_directories(path.parent_path());
        std::ofstream ofs(path, std::ios::binary);
        ofs << content;
    }

    auto create_archive(std::string_view archive_name,
                        archive::ArchiveFormat format,
                        const std::vector<std::pair<std::string, std::string>>& files = {
                            {"file.txt", "content"}
                        }) -> stdfs::path {
        const auto source_root = test_dir_ / "source";
        stdfs::create_directories(source_root);

        const auto archive_path = test_dir_ / archive_name;
        archive::ArchiveWriter writer;
        EXPECT_TRUE(writer.create(archive_path.string(), format).has_value());

        for (const auto& [name, content] : files) {
            const auto source_file = source_root / name;
            write_file(source_file, content);
            EXPECT_TRUE(writer.add_file(source_file.string(), name).has_value());
        }

        EXPECT_TRUE(writer.finalize().has_value());
        return archive_path;
    }

    static auto normalize_entry(std::string value) -> std::string {
        while (value.rfind("./", 0) == 0) {
            value.erase(0, 2);
        }
        while (!value.empty() && value.front() == '/') {
            value.erase(value.begin());
        }
        return value;
    }

    auto list_entries(const stdfs::path& archive_path) -> std::vector<std::string> {
        archive::ArchiveReader reader;
        EXPECT_TRUE(reader.open(archive_path.string()).has_value());
        const auto list_result = reader.list_entries();
        EXPECT_TRUE(list_result.has_value()) << list_result.error().message;

        std::vector<std::string> entries;
        if (list_result.has_value()) {
            entries.reserve(list_result.value().size());
            for (const auto& entry : list_result.value()) {
                entries.push_back(normalize_entry(entry.path));
            }
        }
        reader.close();
        return entries;
    }

    static auto contains_entry(const std::vector<std::string>& entries, std::string_view target) -> bool {
        const std::string normalized_target = normalize_entry(std::string(target));
        return std::find(entries.begin(), entries.end(), normalized_target) != entries.end();
    }

    stdfs::path test_dir_;
};

TEST_F(ArchiveOpsTest, should_detect_zip_format) {
    const auto archive_path = create_archive("detect.zip", archive::ArchiveFormat::ZIP);

    archive::ArchiveOps ops;
    const auto result = ops.detect_format(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(result.value(), archive::ArchiveFormat::ZIP);
}

TEST_F(ArchiveOpsTest, should_detect_tar_gz_format) {
    const auto archive_path = create_archive("detect.tar.gz", archive::ArchiveFormat::TAR_GZ);

    archive::ArchiveOps ops;
    const auto result = ops.detect_format(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(result.value(), archive::ArchiveFormat::TAR_GZ);
}

TEST_F(ArchiveOpsTest, should_detect_tar_xz_format) {
    const auto archive_path = test_dir_ / "detect.tar.xz";
    std::ofstream ofs(archive_path, std::ios::binary);
    const unsigned char header[] = {0xFD, '7', 'z', 'X', 'Z', 0x00};
    ofs.write(reinterpret_cast<const char*>(header), sizeof(header));
    std::string padding(512, '\0');
    ofs.write(padding.data(), static_cast<std::streamsize>(padding.size()));
    ofs.close();

    archive::ArchiveOps ops;
    const auto result = ops.detect_format(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(result.value(), archive::ArchiveFormat::TAR_XZ);
}

TEST_F(ArchiveOpsTest, should_detect_7z_format) {
    const auto archive_path = create_archive("detect.7z", archive::ArchiveFormat::SevenZip);

    archive::ArchiveOps ops;
    const auto result = ops.detect_format(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(result.value(), archive::ArchiveFormat::SevenZip);
}

TEST_F(ArchiveOpsTest, should_detect_rar_format) {
    const auto rar_path = test_dir_ / "sample.rar";
    std::ofstream ofs(rar_path, std::ios::binary);
    const char header[] = {'R', 'a', 'r', '!', '\x1A', '\x07', '\x00'};
    ofs.write(header, sizeof(header));
    std::string padding(1024, '\0');
    ofs.write(padding.data(), static_cast<std::streamsize>(padding.size()));
    ofs.close();

    archive::ArchiveOps ops;
    const auto result = ops.detect_format(rar_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(result.value(), archive::ArchiveFormat::RAR);
}

// Пакет установки macOS — xar; его Payload и Scripts — cpio. Узнаются как свои форматы
// только для чтения, а не как TAR, в который можно писать.
TEST_F(ArchiveOpsTest, should_detect_installer_package_formats_as_read_only) {
    const auto write_header = [this](const char* name, std::string header) {
        const auto path = test_dir_ / name;
        std::ofstream ofs(path, std::ios::binary);
        header.resize(1024, '\0');
        ofs.write(header.data(), static_cast<std::streamsize>(header.size()));
        return path;
    };
    archive::ArchiveOps ops;

    const auto pkg = ops.detect_format(write_header("setup.pkg", "xar!\x00\x1c\x00\x01").string());
    ASSERT_TRUE(pkg.has_value()) << pkg.error().message;
    EXPECT_EQ(pkg.value(), archive::ArchiveFormat::XAR);

    const auto odc = ops.detect_format(write_header("Payload", "070707000001").string());
    ASSERT_TRUE(odc.has_value()) << odc.error().message;
    EXPECT_EQ(odc.value(), archive::ArchiveFormat::CPIO);

    const auto newc = ops.detect_format(write_header("Scripts", "070701000001").string());
    ASSERT_TRUE(newc.has_value()) << newc.error().message;
    EXPECT_EQ(newc.value(), archive::ArchiveFormat::CPIO);

    EXPECT_FALSE(archive::is_writable_archive_format(archive::ArchiveFormat::XAR));
    EXPECT_FALSE(archive::is_writable_archive_format(archive::ArchiveFormat::CPIO));
}

TEST_F(ArchiveOpsTest, should_test_integrity_of_valid_archive) {
    const auto archive_path = create_archive("valid.zip", archive::ArchiveFormat::ZIP);

    archive::ArchiveOps ops;
    const auto result = ops.test_integrity(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_TRUE(result.value());
}

TEST_F(ArchiveOpsTest, should_fail_integrity_for_corrupted_archive) {
    const auto archive_path = create_archive("corrupted.zip", archive::ArchiveFormat::ZIP);

    const auto original_size = stdfs::file_size(archive_path);
    ASSERT_GT(original_size, 0U);

    std::ifstream ifs(archive_path, std::ios::binary);
    std::string data(static_cast<std::size_t>(original_size), '\0');
    ifs.read(data.data(), static_cast<std::streamsize>(data.size()));
    ifs.close();

    const auto truncated_size = std::max<std::size_t>(1U, data.size() / 2U);
    std::ofstream ofs(archive_path, std::ios::binary | std::ios::trunc);
    ofs.write(data.data(), static_cast<std::streamsize>(truncated_size));
    ofs.close();

    archive::ArchiveOps ops;
    const auto result = ops.test_integrity(archive_path.string());

    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_FALSE(result.value());
}

TEST_F(ArchiveOpsTest, should_add_file_to_zip_archive) {
    const auto archive_path = create_archive(
        "mutate_add.zip",
        archive::ArchiveFormat::ZIP,
        {{"existing.txt", "old"}}
    );

    const auto new_file_path = test_dir_ / "input" / "added.txt";
    write_file(new_file_path, "new-content");

    archive::ArchiveOps ops;
    const auto add_result = ops.add_files(
        archive_path.string(),
        {new_file_path.string()},
        "",
        nullptr,
        nullptr
    );

    ASSERT_TRUE(add_result.has_value()) << add_result.error().message;
    const auto entries = list_entries(archive_path);
    EXPECT_TRUE(contains_entry(entries, "existing.txt"));
    EXPECT_TRUE(contains_entry(entries, "added.txt"));
}

TEST_F(ArchiveOpsTest, should_delete_file_from_zip_archive) {
    const auto archive_path = create_archive(
        "mutate_delete.zip",
        archive::ArchiveFormat::ZIP,
        {{"keep.txt", "keep"}, {"remove.txt", "remove"}}
    );

    archive::ArchiveOps ops;
    const auto delete_result = ops.delete_entries(
        archive_path.string(),
        {"remove.txt"},
        nullptr,
        nullptr
    );

    ASSERT_TRUE(delete_result.has_value()) << delete_result.error().message;
    const auto entries = list_entries(archive_path);
    EXPECT_TRUE(contains_entry(entries, "keep.txt"));
    EXPECT_FALSE(contains_entry(entries, "remove.txt"));
}

TEST_F(ArchiveOpsTest, should_rename_file_inside_zip_archive) {
    const auto archive_path = create_archive(
        "mutate_rename.zip",
        archive::ArchiveFormat::ZIP,
        {{"old.txt", "rename-me"}}
    );

    archive::ArchiveOps ops;
    const auto rename_result = ops.rename_entry(
        archive_path.string(),
        "old.txt",
        "new.txt",
        nullptr,
        nullptr
    );

    ASSERT_TRUE(rename_result.has_value()) << rename_result.error().message;
    const auto entries = list_entries(archive_path);
    EXPECT_FALSE(contains_entry(entries, "old.txt"));
    EXPECT_TRUE(contains_entry(entries, "new.txt"));
}

TEST_F(ArchiveOpsTest, should_add_file_to_tar_gz_archive_via_rebuild) {
    const auto archive_path = create_archive(
        "mutate_add.tar.gz",
        archive::ArchiveFormat::TAR_GZ,
        {{"existing.txt", "old"}}
    );

    const auto new_file_path = test_dir_ / "input" / "tar_added.txt";
    write_file(new_file_path, "tar-new");

    archive::ArchiveOps ops;
    const auto add_result = ops.add_files(
        archive_path.string(),
        {new_file_path.string()},
        "subdir",
        nullptr,
        nullptr
    );

    ASSERT_TRUE(add_result.has_value()) << add_result.error().message;
    const auto entries = list_entries(archive_path);
    EXPECT_TRUE(contains_entry(entries, "existing.txt"));
    EXPECT_TRUE(contains_entry(entries, "subdir/tar_added.txt"));
}

TEST_F(ArchiveOpsTest, should_keep_tar_archive_intact_when_rebuild_cancelled) {
    const auto archive_path = create_archive(
        "mutate_cancel.tar.gz",
        archive::ArchiveFormat::TAR_GZ,
        {{"existing.txt", "old"}}
    );

    const auto new_file_path = test_dir_ / "input" / "cancel_added.txt";
    write_file(new_file_path, "cancel-new");

    std::atomic<bool> cancelled(true);
    archive::ArchiveOps ops;
    const auto add_result = ops.add_files(
        archive_path.string(),
        {new_file_path.string()},
        "",
        &cancelled,
        nullptr
    );

    ASSERT_FALSE(add_result.has_value());
    EXPECT_EQ(add_result.error().code, common::ErrorCode::Cancelled);

    const auto entries = list_entries(archive_path);
    EXPECT_TRUE(contains_entry(entries, "existing.txt"));
    EXPECT_FALSE(contains_entry(entries, "cancel_added.txt"));
}

// Files of one name from different folders ("show subfolders", search results): the second used to
// wipe the first in a tar or a 7z, and to become a second record of the same name in a ZIP.
class SameNameArchiveTest : public ArchiveOpsTest,
                            public ::testing::WithParamInterface<
                                std::pair<archive::ArchiveFormat, const char*>> {
protected:
    /// Name inside the archive -> content, for every file of it.
    auto contents(const stdfs::path& archive_path) -> std::vector<std::pair<std::string, std::string>> {
        const auto out = test_dir_ / "out";
        std::error_code ec;
        stdfs::remove_all(out, ec);
        stdfs::create_directories(out);
        archive::ArchiveReader reader;
        EXPECT_TRUE(reader.open(archive_path.string()).has_value());
        EXPECT_TRUE(reader.extract_all(out.string()).has_value());
        reader.close();
        std::vector<std::pair<std::string, std::string>> result;
        for (const auto& entry : stdfs::recursive_directory_iterator(out)) {
            if (!entry.is_regular_file()) continue;
            std::ifstream file(entry.path(), std::ios::binary);
            result.emplace_back(entry.path().lexically_relative(out).string(),
                                std::string(std::istreambuf_iterator<char>(file), {}));
        }
        std::sort(result.begin(), result.end());
        return result;
    }

    using Contents = std::vector<std::pair<std::string, std::string>>;
};

TEST_P(SameNameArchiveTest, should_keep_both_files_of_one_name_when_adding) {
    const auto [format, name] = GetParam();
    const auto archive_path = create_archive(name, format, {{"a (1).txt", "already here"}});
    write_file(test_dir_ / "one/a.txt", "first");
    write_file(test_dir_ / "two/a.txt", "second");

    archive::ArchiveOps ops;
    const auto result = ops.add_files(archive_path.string(),
                                      {(test_dir_ / "one/a.txt").string(), (test_dir_ / "two/a.txt").string()},
                                      "", nullptr, nullptr);
    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(list_entries(archive_path).size(), static_cast<std::size_t>(3));
    EXPECT_EQ(contents(archive_path),
              (Contents{{"a (1).txt", "already here"}, {"a (2).txt", "second"}, {"a.txt", "first"}}));
}

TEST_P(SameNameArchiveTest, should_keep_both_folders_of_one_name_when_adding) {
    const auto [format, name] = GetParam();
    const auto archive_path = create_archive(name, format, {{"other.txt", "other"}});
    write_file(test_dir_ / "one/Photos/a.txt", "first");
    write_file(test_dir_ / "two/Photos/a.txt", "second");

    archive::ArchiveOps ops;
    const auto result = ops.add_files(archive_path.string(),
                                      {(test_dir_ / "one/Photos").string(), (test_dir_ / "two/Photos").string()},
                                      "", nullptr, nullptr);
    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(contents(archive_path),
              (Contents{{"Photos (1)/a.txt", "second"}, {"Photos/a.txt", "first"}, {"other.txt", "other"}}));
}

TEST_P(SameNameArchiveTest, should_keep_both_files_of_one_name_in_a_new_archive) {
    const auto [format, name] = GetParam();
    write_file(test_dir_ / "one/a.txt", "first");
    write_file(test_dir_ / "two/a.txt", "second");
    write_file(test_dir_ / "three/a (1).txt", "its own number");

    const auto archive_path = test_dir_ / name;
    archive::ArchiveWriter writer;
    ASSERT_TRUE(writer.create(archive_path.string(), format).has_value());
    ASSERT_TRUE(writer.add_sources({(test_dir_ / "one/a.txt").string(), (test_dir_ / "two/a.txt").string(),
                                    (test_dir_ / "three/a (1).txt").string()},
                                   true).has_value());
    ASSERT_TRUE(writer.finalize().has_value());
    EXPECT_EQ(contents(archive_path),
              (Contents{{"a (1).txt", "its own number"}, {"a (2).txt", "second"}, {"a.txt", "first"}}));
}

// "Report" and "report" are one name in the folder a tar or a 7z is rebuilt in.
TEST_P(SameNameArchiveTest, should_keep_files_whose_names_differ_in_case_when_adding) {
    const auto [format, name] = GetParam();
    const auto archive_path = create_archive(name, format, {{"other.txt", "other"}});
    write_file(test_dir_ / "one/Отчёт.txt", "first");
    write_file(test_dir_ / "two/отчёт.txt", "second");

    archive::ArchiveOps ops;
    ASSERT_TRUE(ops.add_files(archive_path.string(),
                              {(test_dir_ / "one/Отчёт.txt").string(), (test_dir_ / "two/отчёт.txt").string()},
                              "", nullptr, nullptr).has_value());
    EXPECT_EQ(list_entries(archive_path).size(), static_cast<std::size_t>(3));
}

// One name on a Mac disk: by letter case, and by the way "ё" is written — as one character or two.
// Two entries like that unpack onto a single file.
TEST_P(SameNameArchiveTest, should_number_names_a_mac_disk_takes_for_one) {
    const auto [format, name] = GetParam();
    const std::vector<std::pair<std::string, std::string>> pairs = {
        {"Report.txt", "report.txt"}, {"сч\u0451т.txt", "сч\u0435\u0308т.txt"}};
    for (const auto& [one, two] : pairs) {
        std::error_code ec;
        stdfs::remove_all(test_dir_ / "one", ec);
        stdfs::remove_all(test_dir_ / "two", ec);
        write_file(test_dir_ / "one" / one, "first");
        write_file(test_dir_ / "two" / two, "second");
        const std::vector<std::string> sources = {(test_dir_ / "one" / one).string(),
                                                  (test_dir_ / "two" / two).string()};

        const auto fresh = test_dir_ / name;
        archive::ArchiveWriter writer;
        ASSERT_TRUE(writer.create(fresh.string(), format).has_value());
        ASSERT_TRUE(writer.add_sources(sources, true).has_value());
        ASSERT_TRUE(writer.finalize().has_value());
        EXPECT_EQ(contents(fresh).size(), static_cast<std::size_t>(2)) << one;

        const auto old = create_archive(std::string("old-") + name, format, {{"other.txt", "other"}});
        archive::ArchiveOps ops;
        ASSERT_TRUE(ops.add_files(old.string(), sources, "", nullptr, nullptr).has_value());
        EXPECT_EQ(contents(old).size(), static_cast<std::size_t>(3)) << one;
        stdfs::remove(old, ec);
    }
}

// A file put in place of one already in the archive replaces THAT one — whatever its letter case
// and the way "ё" is written. A ZIP compared the names byte for byte and gained a second record,
// which then unpacked onto the same file of a Mac disk.
TEST_P(SameNameArchiveTest, should_replace_the_entry_a_mac_disk_takes_for_the_same) {
    const auto [format, name] = GetParam();
    const std::vector<std::pair<std::string, std::string>> pairs = {
        {"report.txt", "Report.txt"}, {"сч\u0451т.txt", "сч\u0435\u0308т.txt"}};
    for (const auto& [old_name, new_name] : pairs) {
        std::error_code ec;
        stdfs::remove_all(test_dir_ / "source", ec);
        stdfs::remove_all(test_dir_ / "new", ec);
        const auto archive_path = create_archive(std::string("old-") + name, format,
                                                 {{old_name, "old"}, {"in/" + old_name, "old inside"},
                                                  {"other.txt", "other"}});
        write_file(test_dir_ / "new" / new_name, "new");
        write_file(test_dir_ / "new/In" / new_name, "new inside");

        archive::ArchiveOps ops;
        const auto result = ops.add_files(archive_path.string(),
                                          {(test_dir_ / "new" / new_name).string(),
                                           (test_dir_ / "new/In").string()},
                                          "", nullptr, nullptr);
        ASSERT_TRUE(result.has_value()) << result.error().message;

        std::size_t files = 0;
        for (const auto& entry : list_entries(archive_path)) {
            if (entry.find(".txt") != std::string::npos) ++files;
        }
        EXPECT_EQ(files, static_cast<std::size_t>(3)) << old_name;
        std::vector<std::string> texts;
        for (const auto& [path, text] : contents(archive_path)) texts.push_back(text);
        std::sort(texts.begin(), texts.end());
        EXPECT_EQ(texts, (std::vector<std::string>{"new", "new inside", "other"})) << old_name;
        stdfs::remove(archive_path, ec);
    }
}

// "Keep paths" is off: files of all folders lie side by side, and their names meet there.
TEST_P(SameNameArchiveTest, should_keep_every_file_when_paths_are_dropped) {
    const auto [format, name] = GetParam();
    write_file(test_dir_ / "Photos/2025/a.txt", "first");
    write_file(test_dir_ / "Photos/2026/a.txt", "second");
    write_file(test_dir_ / "a.txt", "chosen itself");

    const auto archive_path = test_dir_ / name;
    archive::ArchiveWriter writer;
    ASSERT_TRUE(writer.create(archive_path.string(), format, "", 6, false).has_value());
    ASSERT_TRUE(writer.add_sources({(test_dir_ / "Photos").string(), (test_dir_ / "a.txt").string()},
                                   true).has_value());
    ASSERT_TRUE(writer.finalize().has_value());

    const Contents all = contents(archive_path);
    std::vector<std::string> texts;
    for (const auto& [entry, text] : all) texts.push_back(text);
    std::sort(texts.begin(), texts.end());
    EXPECT_EQ(texts, (std::vector<std::string>{"chosen itself", "first", "second"}));
    EXPECT_EQ(all.back(), (std::pair<std::string, std::string>{"a.txt", "chosen itself"}));
}

TEST_P(SameNameArchiveTest, should_put_the_number_before_a_double_extension) {
    const auto [format, name] = GetParam();
    write_file(test_dir_ / "one/a.tar.gz", "first");
    write_file(test_dir_ / "two/a.tar.gz", "second");
    const auto archive_path = test_dir_ / name;
    archive::ArchiveWriter writer;
    ASSERT_TRUE(writer.create(archive_path.string(), format).has_value());
    ASSERT_TRUE(writer.add_sources({(test_dir_ / "one/a.tar.gz").string(),
                                    (test_dir_ / "two/a.tar.gz").string()}, true).has_value());
    ASSERT_TRUE(writer.finalize().has_value());
    EXPECT_EQ(contents(archive_path), (Contents{{"a (1).tar.gz", "second"}, {"a.tar.gz", "first"}}));
}

// The archive holds a link "latest" to a file that is being replaced in the same run: the link is
// the old entry to be replaced, not the new file of that name.
TEST_F(ArchiveOpsTest, should_replace_a_link_to_a_file_added_with_it) {
    write_file(test_dir_ / "in/a.txt", "old");
    stdfs::create_symlink("a.txt", test_dir_ / "in/latest.txt");
    const auto archive_path = test_dir_ / "links.tar.gz";
    archive::ArchiveWriter writer;
    ASSERT_TRUE(writer.create(archive_path.string(), archive::ArchiveFormat::TAR_GZ).has_value());
    ASSERT_TRUE(writer.add_sources({(test_dir_ / "in/a.txt").string(), (test_dir_ / "in/latest.txt").string()},
                                   true, archive::SymlinkMode::Keep).has_value());
    ASSERT_TRUE(writer.finalize().has_value());

    write_file(test_dir_ / "new/a.txt", "new");
    write_file(test_dir_ / "new/latest.txt", "a file now");
    archive::ArchiveOps ops;
    ASSERT_TRUE(ops.add_files(archive_path.string(),
                              {(test_dir_ / "new/a.txt").string(), (test_dir_ / "new/latest.txt").string()},
                              "", nullptr, nullptr).has_value());
    EXPECT_EQ(list_entries(archive_path).size(), static_cast<std::size_t>(2));
}

// ─── Правка архива не теряет того, что в нём было ────────────────────────────────────────────────

class ArchiveEditSafetyTest : public SameNameArchiveTest {
protected:
    /// Записи кладутся под своими именами из разных папок: на диске Mac «Makefile» и «makefile»
    /// рядом не лежат.
    auto archive_of(const std::string& name, archive::ArchiveFormat format,
                    const Contents& files) -> stdfs::path {
        const auto archive_path = test_dir_ / name;
        archive::ArchiveWriter writer;
        EXPECT_TRUE(writer.create(archive_path.string(), format).has_value());
        int number = 0;
        for (const auto& [entry, text] : files) {
            const auto source = test_dir_ / "seed" / std::to_string(number++) / "file";
            write_file(source, text);
            EXPECT_TRUE(writer.add_file(source.string(), entry).has_value());
        }
        EXPECT_TRUE(writer.finalize().has_value());
        return archive_path;
    }

    /// Содержимое одной записи: каждая распаковывается в свою папку.
    auto text_of(const stdfs::path& archive_path, const std::string& entry) -> std::string {
        const auto out = test_dir_ / "one-entry";
        std::error_code ec;
        stdfs::remove_all(out, ec);
        stdfs::create_directories(out);
        archive::ArchiveReader reader;
        EXPECT_TRUE(reader.open(archive_path.string()).has_value());
        const auto result = reader.extract_entry(entry, out.string());
        reader.close();
        if (!result.has_value()) return "<нет: " + result.error().message + ">";
        for (const auto& item : stdfs::recursive_directory_iterator(out)) {
            if (!item.is_regular_file()) continue;
            std::ifstream file(item.path(), std::ios::binary);
            return std::string(std::istreambuf_iterator<char>(file), {});
        }
        return "<нет файла>";
    }

    /// Файлы рядом с архивом, которых быть не должно: черновики правки.
    auto leftovers(const stdfs::path& archive_path) -> std::vector<std::string> {
        std::vector<std::string> found;
        const std::string name = archive_path.filename().string();
        for (const auto& item : stdfs::directory_iterator(archive_path.parent_path())) {
            const std::string other = item.path().filename().string();
            if (other != name && other.find(name) != std::string::npos) found.push_back(other);
        }
        return found;
    }

    static auto noise(std::size_t size) -> std::string {
        std::string text(size, '\0');
        unsigned state = 12345;
        for (char& c : text) {
            state = state * 1103515245u + 12345u;
            c = static_cast<char>(state >> 16);
        }
        return text;
    }
};

TEST_P(ArchiveEditSafetyTest, should_keep_the_old_entry_when_replacing_it_is_cancelled) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"a.bin", "old"}, {"b.txt", "other"}});
    write_file(test_dir_ / "new/a.bin", noise(6 * 1024 * 1024));

    std::atomic<bool> cancelled(false);
    archive::ArchiveOps ops;
    const auto result = ops.add_files(
        archive_path.string(), {(test_dir_ / "new/a.bin").string()}, "", &cancelled,
        [&](const std::string&, int64_t, int64_t, int, int, int64_t) { cancelled.store(true); });

    ASSERT_FALSE(result.has_value());
    EXPECT_EQ(result.error().code, common::ErrorCode::Cancelled);
    EXPECT_EQ(contents(archive_path), (Contents{{"a.bin", "old"}, {"b.txt", "other"}}));
    EXPECT_TRUE(leftovers(archive_path).empty());
}

TEST_P(ArchiveEditSafetyTest, should_keep_the_old_entry_when_the_new_file_cannot_be_read) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"a.bin", "old"}, {"b.txt", "other"}});
    write_file(test_dir_ / "new/a.bin", "new");
    stdfs::permissions(test_dir_ / "new/a.bin", stdfs::perms::none);

    archive::ArchiveOps ops;
    const auto result = ops.add_files(archive_path.string(), {(test_dir_ / "new/a.bin").string()},
                                      "", nullptr, nullptr);
    stdfs::permissions(test_dir_ / "new/a.bin", stdfs::perms::owner_all);

    EXPECT_FALSE(result.has_value());
    EXPECT_EQ(contents(archive_path), (Contents{{"a.bin", "old"}, {"b.txt", "other"}}));
    EXPECT_TRUE(leftovers(archive_path).empty());
}

TEST_P(ArchiveEditSafetyTest, should_replace_the_only_entry) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"a.bin", "old"}});
    write_file(test_dir_ / "new/a.bin", "new");

    archive::ArchiveOps ops;
    const auto result = ops.add_files(archive_path.string(), {(test_dir_ / "new/a.bin").string()},
                                      "", nullptr, nullptr);
    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(contents(archive_path), (Contents{{"a.bin", "new"}}));
    EXPECT_TRUE(leftovers(archive_path).empty());
}

// «Makefile» и «makefile» — в архиве две записи, на диске Mac одно имя. Правка, которая пропускает
// архив через папку на диске, оставляла от них одну.
TEST_P(ArchiveEditSafetyTest, should_keep_entries_whose_names_differ_in_case_only) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(
        name, format, {{"Makefile", "big"}, {"makefile", "small"}, {"x.txt", "x"}, {"y.txt", "y"}});
    write_file(test_dir_ / "new/z.txt", "z");

    archive::ArchiveOps ops;
    const auto removed = ops.delete_entries(archive_path.string(), {"x.txt"}, nullptr, nullptr);
    ASSERT_TRUE(removed.has_value()) << removed.error().message;
    const auto renamed = ops.rename_entry(archive_path.string(), "y.txt", "Y2.txt", nullptr, nullptr);
    ASSERT_TRUE(renamed.has_value()) << renamed.error().message;
    const auto added = ops.add_files(archive_path.string(), {(test_dir_ / "new/z.txt").string()},
                                     "", nullptr, nullptr);
    ASSERT_TRUE(added.has_value()) << added.error().message;

    auto entries = list_entries(archive_path);
    std::sort(entries.begin(), entries.end());
    EXPECT_EQ(entries, (std::vector<std::string>{"Makefile", "Y2.txt", "makefile", "z.txt"}));
    EXPECT_EQ(text_of(archive_path, "Makefile"), "big");
    EXPECT_EQ(text_of(archive_path, "makefile"), "small");
}

TEST_P(ArchiveEditSafetyTest, should_merge_a_folder_into_the_one_already_there) {
    const auto [format, name] = GetParam();
    for (const std::string folder : {"docs", "Docs"}) {
        std::error_code ec;
        stdfs::remove_all(test_dir_ / "new", ec);
        const auto archive_path = archive_of(
            name, format, {{"docs/a.txt", "a"}, {"docs/b.txt", "b"}, {"docs/in/d.txt", "d"}});
        write_file(test_dir_ / "new" / folder / "b.txt", "new b");
        write_file(test_dir_ / "new" / folder / "c.txt", "c");

        archive::ArchiveOps ops;
        const auto result = ops.add_files(archive_path.string(), {(test_dir_ / "new" / folder).string()},
                                          "", nullptr, nullptr);
        ASSERT_TRUE(result.has_value()) << result.error().message;
        EXPECT_EQ(contents(archive_path),
                  (Contents{{"docs/a.txt", "a"}, {"docs/b.txt", "new b"}, {"docs/c.txt", "c"},
                            {"docs/in/d.txt", "d"}})) << folder;
        stdfs::remove(archive_path, ec);
    }
}

TEST_P(ArchiveEditSafetyTest, should_not_put_a_file_in_place_of_a_folder) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"docs/a.txt", "a"}, {"notes", "notes"}});
    write_file(test_dir_ / "new/docs", "a file");
    write_file(test_dir_ / "new/notes/b.txt", "b");

    archive::ArchiveOps ops;
    for (const char* source : {"new/docs", "new/notes"}) {
        const auto result = ops.add_files(archive_path.string(), {(test_dir_ / source).string()},
                                          "", nullptr, nullptr);
        ASSERT_FALSE(result.has_value()) << source;
        EXPECT_EQ(result.error().code, common::ErrorCode::AlreadyExists) << source;
    }
    EXPECT_EQ(contents(archive_path), (Contents{{"docs/a.txt", "a"}, {"notes", "notes"}}));
}

TEST_P(ArchiveEditSafetyTest, should_not_rename_onto_another_entry) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"a.txt", "a"}, {"b.txt", "b"}, {"in/c.txt", "c"}});

    archive::ArchiveOps ops;
    for (const char* taken : {"b.txt", "B.txt", "in"}) {
        const auto result = ops.rename_entry(archive_path.string(), "a.txt", taken, nullptr, nullptr);
        ASSERT_FALSE(result.has_value()) << taken;
        EXPECT_EQ(result.error().code, common::ErrorCode::AlreadyExists) << taken;
    }
    EXPECT_EQ(contents(archive_path), (Contents{{"a.txt", "a"}, {"b.txt", "b"}, {"in/c.txt", "c"}}));
    // Сменить только регистр букв — можно: имя занимает сама запись.
    ASSERT_TRUE(ops.rename_entry(archive_path.string(), "a.txt", "A.txt", nullptr, nullptr).has_value());
    EXPECT_TRUE(contains_entry(list_entries(archive_path), "A.txt"));
}

// Две правки одного архива сразу: вторая начиналась со старого содержимого и, закончив, стирала
// сделанное первой.
TEST_P(ArchiveEditSafetyTest, should_keep_both_of_two_edits_made_at_once) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"old.txt", "old"}});
    write_file(test_dir_ / "one/first.bin", noise(3 * 1024 * 1024));
    write_file(test_dir_ / "two/second.txt", "second");

    std::atomic<bool> started(false);
    std::thread other([&] {
        while (!started.load()) std::this_thread::yield();
        archive::ArchiveOps ops;
        const auto result = ops.add_files(archive_path.string(), {(test_dir_ / "two/second.txt").string()},
                                          "", nullptr, nullptr);
        EXPECT_TRUE(result.has_value()) << result.error().message;
    });
    archive::ArchiveOps ops;
    const auto result = ops.add_files(
        archive_path.string(), {(test_dir_ / "one/first.bin").string()}, "", nullptr,
        [&](const std::string&, int64_t, int64_t, int, int, int64_t) {
            if (!started.exchange(true)) std::this_thread::sleep_for(std::chrono::milliseconds(400));
        });
    other.join();
    ASSERT_TRUE(result.has_value()) << result.error().message;

    auto entries = list_entries(archive_path);
    std::sort(entries.begin(), entries.end());
    EXPECT_EQ(entries, (std::vector<std::string>{"first.bin", "old.txt", "second.txt"}));
}

// Тот же архив за это время переписала другая программа: её работу не затирают.
TEST_P(ArchiveEditSafetyTest, should_not_overwrite_an_archive_changed_meanwhile) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"old.txt", "old"}});
    const auto theirs = archive_of(std::string("theirs-") + name, format,
                                   {{"old.txt", "old"}, {"theirs.txt", "theirs"}});
    write_file(test_dir_ / "one/first.bin", noise(2 * 1024 * 1024));

    bool swapped = false;
    archive::ArchiveOps ops;
    const auto result = ops.add_files(
        archive_path.string(), {(test_dir_ / "one/first.bin").string()}, "", nullptr,
        [&](const std::string&, int64_t, int64_t, int, int, int64_t) {
            if (swapped) return;
            swapped = true;
            stdfs::rename(theirs, archive_path);
        });

    EXPECT_FALSE(result.has_value());
    EXPECT_EQ(contents(archive_path), (Contents{{"old.txt", "old"}, {"theirs.txt", "theirs"}}));
    EXPECT_TRUE(leftovers(archive_path).empty());
}

// Архив лежит в папке, которую в него добавляют.
TEST_P(ArchiveEditSafetyTest, should_not_put_an_archive_into_itself) {
    const auto [format, name] = GetParam();
    write_file(test_dir_ / "P/a.txt", "a");
    const auto archive_path = archive_of(std::string("P/") + name, format, {{"old.txt", "old"}});

    archive::ArchiveOps ops;
    const auto result = ops.add_files(archive_path.string(), {(test_dir_ / "P").string()}, "",
                                      nullptr, nullptr);
    ASSERT_TRUE(result.has_value()) << result.error().message;
    EXPECT_EQ(contents(archive_path), (Contents{{"P/a.txt", "a"}, {"old.txt", "old"}}));
    EXPECT_TRUE(leftovers(archive_path).empty());
}

// Файл стал короче, пока его читали: в архив легла бы половина, добитая нулями.
TEST_P(ArchiveEditSafetyTest, should_refuse_a_file_cut_short_while_adding) {
    const auto [format, name] = GetParam();
    const auto archive_path = archive_of(name, format, {{"old.txt", "old"}});
    const auto source = test_dir_ / "new/big.bin";
    write_file(source, noise(8 * 1024 * 1024));

    archive::ArchiveOps ops;
    const auto result = ops.add_files(
        archive_path.string(), {source.string()}, "", nullptr,
        [&](const std::string& entry, int64_t, int64_t, int, int, int64_t) {
            if (entry == "big.bin" && stdfs::file_size(source) > 1000) stdfs::resize_file(source, 1000);
        });
    EXPECT_FALSE(result.has_value());
    EXPECT_EQ(contents(archive_path), (Contents{{"old.txt", "old"}}));
}

// Архив под паролем: новое закрывается тем же паролем, а без него архив не меняется. Раньше файл
// ложился открытым — в архив, который считают защищённым.
TEST_F(ArchiveOpsTest, should_protect_what_is_added_to_a_protected_zip) {
    write_file(test_dir_ / "in/secret.txt", "secret");
    write_file(test_dir_ / "new/more.txt", "more secrets, plain to see");
    write_file(test_dir_ / "new/folder/deep.txt", "deep");
    const auto archive_path = test_dir_ / "locked.zip";
    archive::ArchiveWriter writer;
    ASSERT_TRUE(writer.create(archive_path.string(), archive::ArchiveFormat::ZIP, "right").has_value());
    ASSERT_TRUE(writer.add_file((test_dir_ / "in/secret.txt").string(), "secret.txt").has_value());
    ASSERT_TRUE(writer.finalize().has_value());
    const auto size = stdfs::file_size(archive_path);
    const std::vector<std::string> sources = {(test_dir_ / "new/more.txt").string(),
                                              (test_dir_ / "new/folder").string()};

    archive::ArchiveOps ops;
    for (const char* password : {"", "wrong"}) {
        const auto refused = ops.add_files(archive_path.string(), sources, "", nullptr, nullptr, password);
        ASSERT_FALSE(refused.has_value()) << password;
        EXPECT_EQ(refused.error().code, common::ErrorCode::PermissionDenied) << password;
        EXPECT_EQ(stdfs::file_size(archive_path), size) << password;
    }
    const auto added = ops.add_files(archive_path.string(), sources, "", nullptr, nullptr, "right");
    ASSERT_TRUE(added.has_value()) << added.error().message;

    for (const auto& [password, opens] : {std::pair{"", false}, std::pair{"right", true}}) {
        const auto out = test_dir_ / (std::string("out-") + password);
        archive::ArchiveReader reader;
        ASSERT_TRUE(reader.open(archive_path.string(), password).has_value());
        EXPECT_EQ(reader.extract_entry("more.txt", out.string()).has_value(), opens) << password;
        if (opens) {
            ASSERT_TRUE(reader.extract_all(out.string()).has_value());
            std::ifstream file(out / "folder/deep.txt");
            EXPECT_EQ(std::string(std::istreambuf_iterator<char>(file), {}), "deep");
        }
        reader.close();
    }
}

// Права, дата, ссылки, жёсткие ссылки и владелец записей, которых правка не касается, остаются как
// были — даже когда удаляют ту запись, на которую ведёт жёсткая ссылка.
TEST_F(ArchiveOpsTest, should_carry_untouched_tar_entries_as_they_are) {
    write_file(test_dir_ / "t/keep/run.sh", "#!/bin/sh");
    stdfs::permissions(test_dir_ / "t/keep/run.sh", stdfs::perms(0751));
    write_file(test_dir_ / "t/first.txt", "shared text");
    stdfs::create_hard_link(test_dir_ / "t/first.txt", test_dir_ / "t/second.txt");
    stdfs::create_hard_link(test_dir_ / "t/first.txt", test_dir_ / "t/third.txt");
    stdfs::create_symlink("keep/run.sh", test_dir_ / "t/link");
    const auto archive_path = test_dir_ / "made.tar";
    const std::string command = "cd '" + (test_dir_ / "t").string() +
        "' && touch -t 200102030405 keep/run.sh && COPYFILE_DISABLE=1 /usr/bin/tar --uname someone"
        " --uid 1234 -cf '" + archive_path.string() + "' first.txt keep link second.txt third.txt";
    ASSERT_EQ(std::system(command.c_str()), 0);

    archive::ArchiveOps ops;
    const auto result = ops.delete_entries(archive_path.string(), {"first.txt"}, nullptr, nullptr);
    ASSERT_TRUE(result.has_value()) << result.error().message;

    const auto listing = test_dir_ / "listing.txt";
    ASSERT_EQ(std::system(("/usr/bin/tar -tvf '" + archive_path.string() + "' > '" +
                           listing.string() + "'").c_str()), 0);
    std::ifstream file(listing);
    const std::string text(std::istreambuf_iterator<char>(file), {});
    EXPECT_NE(text.find("-rwxr-x--x"), std::string::npos) << text;
    EXPECT_NE(text.find("2001"), std::string::npos) << text;
    EXPECT_NE(text.find("someone"), std::string::npos) << text;
    EXPECT_NE(text.find("link -> keep/run.sh"), std::string::npos) << text;
    EXPECT_EQ(text.find("first.txt"), std::string::npos) << text;

    const auto out = test_dir_ / "unpacked";
    stdfs::create_directories(out);
    ASSERT_EQ(std::system(("/usr/bin/tar -xf '" + archive_path.string() + "' -C '" + out.string() +
                           "'").c_str()), 0);
    for (const char* kept : {"second.txt", "third.txt"}) {
        std::ifstream content(out / kept);
        EXPECT_EQ(std::string(std::istreambuf_iterator<char>(content), {}), "shared text") << kept;
    }
}

// «таблица.csv.gz» — сжатый файл, а не архив: добавить в него нечего и некуда.
TEST_F(ArchiveOpsTest, should_not_turn_a_single_compressed_file_into_an_archive) {
    write_file(test_dir_ / "table.csv", "a;b;c\n1;2;3\n");
    const auto packed = test_dir_ / "table.csv.gz";
    ASSERT_EQ(std::system(("/usr/bin/gzip -c '" + (test_dir_ / "table.csv").string() + "' > '" +
                           packed.string() + "'").c_str()), 0);
    const auto size = stdfs::file_size(packed);
    write_file(test_dir_ / "new.txt", "new");

    archive::ArchiveOps ops;
    const auto result = ops.add_files(packed.string(), {(test_dir_ / "new.txt").string()}, "",
                                      nullptr, nullptr);
    ASSERT_FALSE(result.has_value());
    EXPECT_EQ(result.error().code, common::ErrorCode::NotSupported);
    EXPECT_EQ(stdfs::file_size(packed), size);
}

INSTANTIATE_TEST_SUITE_P(Formats, ArchiveEditSafetyTest,
                         ::testing::Values(std::pair{archive::ArchiveFormat::ZIP, "s.zip"},
                                           std::pair{archive::ArchiveFormat::TAR_GZ, "s.tar.gz"},
                                           std::pair{archive::ArchiveFormat::SevenZip, "s.7z"}));

INSTANTIATE_TEST_SUITE_P(Formats, SameNameArchiveTest,
                         ::testing::Values(std::pair{archive::ArchiveFormat::ZIP, "s.zip"},
                                           std::pair{archive::ArchiveFormat::TAR_GZ, "s.tar.gz"},
                                           std::pair{archive::ArchiveFormat::SevenZip, "s.7z"}));
