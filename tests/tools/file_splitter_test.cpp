#include <gtest/gtest.h>
#include <unistd.h>

#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "fcxl/tools/file_splitter.h"

namespace {

namespace fs = std::filesystem;

class FileSplitterTest : public ::testing::Test {
protected:
    void SetUp() override {
        root_ = fs::temp_directory_path() /
                ("fcxl-split-" + std::to_string(::getpid()) + "-" +
                 ::testing::UnitTest::GetInstance()->current_test_info()->name());
        fs::remove_all(root_);
        fs::create_directories(root_);
        parts_ = {write("a.bin.001", "пер"), write("a.bin.002", "вая")};
    }
    void TearDown() override { fs::remove_all(root_); }

    auto write(const std::string& name, const std::string& content) -> std::string {
        const fs::path path = root_ / name;
        std::ofstream(path, std::ios::binary) << content;
        return path.string();
    }
    auto read(const std::string& name) -> std::string {
        std::ifstream in(root_ / name, std::ios::binary);
        return {std::istreambuf_iterator<char>(in), {}};
    }
    auto count() -> int {
        return static_cast<int>(std::distance(fs::directory_iterator(root_), fs::directory_iterator{}));
    }
    auto output() -> std::string { return (root_ / "a.bin").string(); }

    fs::path root_;
    std::vector<std::string> parts_;
    fcxl::tools::FileSplitter splitter_;
};

}  // namespace

TEST_F(FileSplitterTest, СобираетЧастиПодСвободнымИменем) {
    ASSERT_TRUE(splitter_.join(parts_, output()).has_value());
    EXPECT_EQ(read("a.bin"), "первая");
    EXPECT_EQ(count(), 3);
}

TEST_F(FileSplitterTest, ЗанятоеИмяНеЗатирается) {
    write("a.bin", "работа человека");
    const auto result = splitter_.join(parts_, output());
    ASSERT_FALSE(result.has_value());
    EXPECT_EQ(result.error().code, fcxl::common::ErrorCode::AlreadyExists);
    EXPECT_EQ(read("a.bin"), "работа человека");
    EXPECT_EQ(count(), 3);
}

TEST_F(FileSplitterTest, ОтменаНеТрогаетЛежащийФайл) {
    write("a.bin", "работа человека");
    const auto result = splitter_.join(parts_, output(), [](uint64_t, uint64_t) { return true; });
    ASSERT_FALSE(result.has_value());
    EXPECT_EQ(read("a.bin"), "работа человека");
    EXPECT_EQ(count(), 3);
}

TEST_F(FileSplitterTest, ОтменаНеОставляетНедособранного) {
    const auto result = splitter_.join(parts_, output(), [](uint64_t, uint64_t) { return true; });
    ASSERT_FALSE(result.has_value());
    EXPECT_EQ(count(), 2);
}

TEST_F(FileSplitterTest, НедостающаяЧастьНеОставляетОбрубка) {
    fs::remove(parts_[1]);
    EXPECT_FALSE(splitter_.join(parts_, output()).has_value());
    EXPECT_EQ(count(), 1);
}
