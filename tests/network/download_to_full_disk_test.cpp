#include <gtest/gtest.h>

#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <unistd.h>

#include <csignal>
#include <filesystem>
#include <string>
#include <thread>

#include "../../core/src/network/local_file_sink.h"
#include "fcxl/common/error.h"
#include "fcxl/network/ftp_client.h"

using fcxl::common::ErrorCode;
using fcxl::network::LocalFileSink;
namespace fs = std::filesystem;

// Диск кончился посреди скачивания. Настоящий полный диск для проверки не нужен: система умеет
// не давать файлу расти дальше предела, и запись отказывает так же.

namespace {

class FileSizeLimit {
public:
    explicit FileSizeLimit(rlim_t bytes) {
        previous_handler_ = std::signal(SIGXFSZ, SIG_IGN);
        getrlimit(RLIMIT_FSIZE, &previous_);
        rlimit limit = previous_;
        limit.rlim_cur = bytes;
        setrlimit(RLIMIT_FSIZE, &limit);
    }
    ~FileSizeLimit() {
        setrlimit(RLIMIT_FSIZE, &previous_);
        std::signal(SIGXFSZ, previous_handler_);
    }

private:
    rlimit previous_{};
    void (*previous_handler_)(int) = SIG_DFL;
};

/// FTP-сервер на один файл: ровно столько команд, сколько нужно libcurl.
class TinyFtpServer {
public:
    explicit TinyFtpServer(std::string body) : body_(std::move(body)) {
        control_ = listen_on_any(port_);
        thread_ = std::thread([this] { serve(); });
    }
    ~TinyFtpServer() {
        ::shutdown(control_, SHUT_RDWR);
        ::close(control_);
        thread_.join();
    }
    [[nodiscard]] int port() const { return port_; }

private:
    static int listen_on_any(int& port) {
        const int fd = ::socket(AF_INET, SOCK_STREAM, 0);
        sockaddr_in address{};
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        ::bind(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address));
        ::listen(fd, 4);
        socklen_t length = sizeof(address);
        ::getsockname(fd, reinterpret_cast<sockaddr*>(&address), &length);
        port = ntohs(address.sin_port);
        return fd;
    }
    static void send_all(int fd, const std::string& text) {
        size_t sent = 0;
        while (sent < text.size()) {
            const auto n = ::send(fd, text.data() + sent, text.size() - sent, 0);
            if (n <= 0) return;
            sent += static_cast<size_t>(n);
        }
    }
    void serve() {
        while (true) {
            const int client = ::accept(control_, nullptr, nullptr);
            if (client < 0) return;
            int quiet = 1;
            ::setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &quiet, sizeof(quiet));
            talk(client);
            ::close(client);
        }
    }
    void talk(int client) {
        int data = -1;
        auto send_data = [&](const std::string& bytes) {
            send_all(client, "150 Here it comes\r\n");
            const int channel = ::accept(data, nullptr, nullptr);
            int quiet = 1;
            ::setsockopt(channel, SOL_SOCKET, SO_NOSIGPIPE, &quiet, sizeof(quiet));
            send_all(channel, bytes);
            ::close(channel);
            ::close(data);
            send_all(client, "226 Done\r\n");
        };
        send_all(client, "220 Tiny\r\n");
        std::string pending;
        char buffer[512];
        while (true) {
            const auto n = ::recv(client, buffer, sizeof(buffer), 0);
            if (n <= 0) return;
            pending.append(buffer, static_cast<size_t>(n));
            for (size_t end; (end = pending.find("\r\n")) != std::string::npos; pending.erase(0, end + 2)) {
                const std::string command = pending.substr(0, 4);
                if (command == "USER") send_all(client, "331 Password\r\n");
                else if (command == "PASS") send_all(client, "230 Welcome\r\n");
                else if (command == "PWD" || command == "PWD\r") send_all(client, "257 \"/\"\r\n");
                else if (command == "EPSV") {
                    int port = 0;
                    data = listen_on_any(port);
                    send_all(client, "229 Extended (|||" + std::to_string(port) + "|)\r\n");
                }
                else if (command == "SIZE") send_all(client, "213 " + std::to_string(body_.size()) + "\r\n");
                else if (command == "NLST" || command == "LIST") send_data("file.bin\r\n");
                else if (command == "RETR") send_data(body_);
                else if (command == "QUIT") { send_all(client, "221 Bye\r\n"); return; }
                else send_all(client, "200 OK\r\n");
            }
        }
    }

    std::string body_;
    int port_ = 0;
    int control_ = -1;
    std::thread thread_;
};

fs::path scratch(const std::string& name) {
    auto path = fs::temp_directory_path() / ("fcxl-full-disk-" + std::to_string(::getpid()) + "-" + name);
    fs::remove(path);
    return path;
}

} // namespace

TEST(DownloadToFullDisk, SinkReportsTheWriteThatDidNotFit) {
    const auto path = scratch("sink");
    const std::string block(64 * 1024, 'x');
    FileSizeLimit limit(100 * 1024);
    LocalFileSink sink(path.string(), 0);
    ASSERT_TRUE(sink.is_open());
    EXPECT_TRUE(sink.write(block.data(), block.size()));
    EXPECT_FALSE(sink.write(block.data(), block.size()));
    auto closed = sink.close();
    ASSERT_FALSE(closed.has_value());
    EXPECT_EQ(closed.error().code, ErrorCode::IOError);
    fs::remove(path);
}

TEST(DownloadToFullDisk, SinkContinuesAfterWhatIsAlreadyThere) {
    const auto path = scratch("resume");
    {
        LocalFileSink first(path.string(), 0);
        EXPECT_TRUE(first.write("1234", 4));
        EXPECT_TRUE(first.close().has_value());
    }
    LocalFileSink second(path.string(), 4);
    EXPECT_TRUE(second.write("56", 2));
    EXPECT_TRUE(second.close().has_value());
    EXPECT_EQ(fs::file_size(path), 6u);
    fs::remove(path);
}

TEST(DownloadToFullDisk, FtpDoesNotCallATruncatedFileDone) {
    TinyFtpServer server(std::string(1024 * 1024, 'x'));
    fcxl::network::ConnectionInfo info;
    info.host = "127.0.0.1";
    info.port = static_cast<decltype(info.port)>(server.port());
    info.username = "user";
    info.password = "pass";
    info.timeout_seconds = 5;
    fcxl::network::FtpClient client;
    auto connected = client.connect(info);
    ASSERT_TRUE(connected.has_value()) << connected.error().message;

    const auto path = scratch("ftp");
    {
        FileSizeLimit limit(300 * 1024);
        auto result = client.download("/file.bin", path.string(), 0, nullptr);
        ASSERT_FALSE(result.has_value()) << "обрезанный файл выдан за целый";
        EXPECT_EQ(result.error().code, ErrorCode::IOError);
    }
    auto again = client.download("/file.bin", path.string(), 0, nullptr);
    ASSERT_TRUE(again.has_value()) << again.error().message;
    EXPECT_EQ(fs::file_size(path), 1024u * 1024u);
    fs::remove(path);
}
