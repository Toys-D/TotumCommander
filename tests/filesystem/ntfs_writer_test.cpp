#include <gtest/gtest.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

#include "fcxl/filesystem/ntfs_writer.h"

// Запись на NTFS проверяется на настоящем томе: пустой образ делает
// scripts/make-ntfs-test-image.sh, без него проверки пропускаются.
namespace {

namespace fs = std::filesystem;

class NtfsWriterTest : public ::testing::Test {
protected:
    void SetUp() override {
        const char* given = std::getenv("FCXL_NTFS_IMAGE");
        const fs::path empty = given != nullptr ? fs::path(given) : fs::path(FCXL_NTFS_IMAGE);
        if (!fs::exists(empty)) {
            GTEST_SKIP() << "нет образа NTFS: запустите scripts/make-ntfs-test-image.sh";
        }
        root_ = fs::temp_directory_path() /
                ("fcxl-ntfs-" + std::to_string(::getpid()) + "-" +
                 ::testing::UnitTest::GetInstance()->current_test_info()->name());
        fs::remove_all(root_);
        fs::create_directories(root_ / "mac");
        image_ = root_ / "volume.img";
        fs::copy_file(empty, image_);
        open();
    }

    void TearDown() override {
        writer_.close_volume();
        if (root_.empty()) return;
        std::error_code ec;
        for (fs::recursive_directory_iterator it(root_, fs::directory_options::skip_permission_denied, ec), end;
             !ec && it != end; it.increment(ec)) {
            if (it->is_directory(ec)) fs::permissions(it->path(), fs::perms::owner_all, ec);
        }
        fs::remove_all(root_, ec);
    }

    void open() {
        const auto opened = writer_.open_volume(image_.string(), "");
        ASSERT_TRUE(opened.success) << opened.error;
    }

    /// Закрыть том и открыть заново: что на диске, а не что помнит библиотека.
    void reopen() {
        const auto closed = writer_.close_volume();
        ASSERT_TRUE(closed.success) << closed.error;
        open();
    }

    auto source(const std::string& name, const std::string& content) -> std::string {
        const fs::path path = root_ / "mac" / name;
        fs::create_directories(path.parent_path());
        std::ofstream(path, std::ios::binary) << content;
        return path.string();
    }

    auto names(const std::string& dir) -> std::set<std::string> {
        std::vector<fcxl::NtfsFileEntry> entries;
        EXPECT_TRUE(writer_.list_directory(dir, entries).success);
        std::set<std::string> found;
        for (const auto& entry : entries) {
            if (entry.name.rfind('$', 0) != 0) found.insert(entry.name);
        }
        return found;
    }

    auto content(const std::string& path) -> std::string {
        const fs::path out = root_ / "read.bin";
        const auto read = writer_.read_file(path, out.string());
        if (!read.success) return "<" + read.error + ">";
        std::ifstream in(out, std::ios::binary);
        return {std::istreambuf_iterator<char>(in), {}};
    }

    fs::path root_;
    fs::path image_;
    fcxl::NtfsWriter writer_;
};

// Больше одного куска копирования: отмена между кусками застаёт файл наполовину записанным.
const std::string kBig(2'500'000, 'n');

auto cancel_on_call(int number) -> fcxl::NtfsCancelCallback {
    return [calls = 0, number]() mutable { return ++calls >= number; };
}

}  // namespace

TEST_F(NtfsWriterTest, КопируетИЧитаетОбратно) {
    ASSERT_TRUE(writer_.copy_file(source("a.txt", "hello"), "/папка/a.txt").success);
    reopen();
    EXPECT_EQ(names("/"), (std::set<std::string>{"папка"}));
    EXPECT_EQ(content("/папка/a.txt"), "hello");
}

TEST_F(NtfsWriterTest, ОтменаЗаменыОставляетПрежнийФайл) {
    ASSERT_TRUE(writer_.copy_file(source("old.bin", "прежнее"), "/a.bin").success);
    const auto result = writer_.copy_file(source("new.bin", kBig), "/a.bin", nullptr, cancel_on_call(2), true);
    EXPECT_FALSE(result.success);
    reopen();
    EXPECT_EQ(content("/a.bin"), "прежнее");
    EXPECT_EQ(names("/"), (std::set<std::string>{"a.bin"}));
}

TEST_F(NtfsWriterTest, ОтменаНовогоФайлаНеОставляетОбрубка) {
    const auto result = writer_.copy_file(source("new.bin", kBig), "/b.bin", nullptr, cancel_on_call(2));
    EXPECT_FALSE(result.success);
    reopen();
    EXPECT_TRUE(names("/").empty());
}

TEST_F(NtfsWriterTest, НехваткаМестаОставляетПрежнийФайл) {
    ASSERT_TRUE(writer_.copy_file(source("old.bin", "прежнее"), "/a.bin").success);
    const auto result = writer_.copy_file(source("huge.bin", std::string(12'000'000, 'h')), "/a.bin", nullptr, nullptr, true);
    EXPECT_FALSE(result.success);
    reopen();
    EXPECT_EQ(content("/a.bin"), "прежнее");
    EXPECT_EQ(names("/"), (std::set<std::string>{"a.bin"}));
}

TEST_F(NtfsWriterTest, ЗаменаКладётНовоеИСоседиЦелы) {
    for (int i = 0; i < 40; ++i) {
        const std::string name = "сосед-" + std::to_string(i) + ".txt";
        ASSERT_TRUE(writer_.copy_file(source(name, name), "/папка/" + name).success);
    }
    ASSERT_TRUE(writer_.copy_file(source("old.bin", kBig), "/папка/a.bin").success);
    const auto result = writer_.copy_file(source("new.bin", "новое"), "/папка/a.bin", nullptr, nullptr, true);
    EXPECT_TRUE(result.success) << result.error;
    reopen();
    EXPECT_EQ(content("/папка/a.bin"), "новое");
    EXPECT_EQ(names("/папка").size(), 41u);
    for (int i = 0; i < 40; ++i) {
        const std::string name = "сосед-" + std::to_string(i) + ".txt";
        EXPECT_EQ(content("/папка/" + name), name);
    }
}

TEST_F(NtfsWriterTest, ФайлНеЗаменяетПапку) {
    ASSERT_TRUE(writer_.copy_file(source("a.txt", "внутри"), "/архив/a.txt").success);
    EXPECT_FALSE(writer_.copy_file(source("архив", "файл"), "/архив", nullptr, nullptr, true).success);
    ASSERT_TRUE(writer_.mkdir("/пустая").success);
    EXPECT_FALSE(writer_.copy_file(source("пустая", "файл"), "/пустая", nullptr, nullptr, true).success);
    reopen();
    EXPECT_EQ(content("/архив/a.txt"), "внутри");
    EXPECT_EQ(names("/"), (std::set<std::string>{"архив", "пустая"}));
}

TEST_F(NtfsWriterTest, БезРазрешенияЗанятоеИмяНеТрогают) {
    ASSERT_TRUE(writer_.copy_file(source("old.bin", "прежнее"), "/a.bin").success);
    EXPECT_FALSE(writer_.copy_file(source("new.bin", "новое"), "/a.bin").success);
    reopen();
    EXPECT_EQ(content("/a.bin"), "прежнее");
}

TEST_F(NtfsWriterTest, ПапкаКопируетсяВся) {
    std::set<std::string> expected;
    for (int i = 0; i < 60; ++i) {
        const std::string name = "файл-" + std::to_string(i) + ".txt";
        source("дерево/" + name, name);
        source("дерево/внутри/" + name, name);
        expected.insert(name);
    }
    const auto result = writer_.copy_tree((root_ / "mac/дерево").string(), "/дерево");
    EXPECT_TRUE(result.success) << result.error;
    reopen();
    EXPECT_EQ(names("/дерево/внутри"), expected);
    for (const auto& name : expected) EXPECT_EQ(content("/дерево/внутри/" + name), name);
    expected.insert("внутри");
    EXPECT_EQ(names("/дерево"), expected);
}

TEST_F(NtfsWriterTest, ПереименованияПодрядНеТеряютСоседей) {
    for (int i = 0; i < 5; ++i) {
        ASSERT_TRUE(writer_.copy_file(source("x", std::to_string(i)), "/п/" + std::to_string(i)).success);
    }
    for (int i = 0; i < 5; ++i) {
        const auto result = writer_.rename("/п/" + std::to_string(i), "/п/новое-" + std::to_string(i));
        ASSERT_TRUE(result.success) << result.error;
    }
    reopen();
    EXPECT_EQ(names("/п"), (std::set<std::string>{"новое-0", "новое-1", "новое-2", "новое-3", "новое-4"}));
    for (int i = 0; i < 5; ++i) EXPECT_EQ(content("/п/новое-" + std::to_string(i)), std::to_string(i));
}

TEST_F(NtfsWriterTest, ПереименованиеВМаленькойПапкеНеОставляетПрежнегоИмени) {
    ASSERT_TRUE(writer_.copy_file(source("a.txt", "текст"), "/a.txt").success);
    const auto result = writer_.rename("/a.txt", "/b.txt");
    EXPECT_TRUE(result.success) << result.error;
    reopen();
    EXPECT_EQ(names("/"), (std::set<std::string>{"b.txt"}));
    EXPECT_EQ(content("/b.txt"), "текст");
}

TEST_F(NtfsWriterTest, НедоступнаяПодпапкаНеРоняетИНазванаОшибкой) {
    source("дерево/а/1.txt", "один");
    source("дерево/закрыто/2.txt", "два");
    source("дерево/я/3.txt", "три");
    const fs::path closed = root_ / "mac/дерево/закрыто";
    fs::permissions(closed, fs::perms::none);

    fcxl::NtfsResult result;
    ASSERT_NO_THROW(result = writer_.copy_tree((root_ / "mac/дерево").string(), "/дерево"));
    EXPECT_FALSE(result.success);
    EXPECT_NE(result.error.find("закрыто"), std::string::npos) << result.error;
    reopen();
    EXPECT_EQ(content("/дерево/а/1.txt"), "один");
    EXPECT_EQ(content("/дерево/я/3.txt"), "три");
}

TEST_F(NtfsWriterTest, НечитаемаяПапкаЦеликомНеСчитаетсяСкопированной) {
    source("дерево/1.txt", "один");
    fs::permissions(root_ / "mac/дерево", fs::perms::none);
    fcxl::NtfsResult result;
    ASSERT_NO_THROW(result = writer_.copy_tree((root_ / "mac/дерево").string(), "/дерево"));
    EXPECT_FALSE(result.success);
}
