#include "connection.h"

#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <thread>
#include <unistd.h>

using namespace std::chrono_literals;

namespace {

constexpr int kProtocolVersion = 1;
constexpr size_t kLongestMessage = 1 << 20;
/// How long a started server may take to listen
constexpr auto kStartTime = 3s;
/// How long an answer may take: conversions on a slow processor take most of a second, and the first one loads the models
constexpr auto kAnswerTime = 10s;
/// How long not to try again after the server could not be reached
constexpr auto kRetryTime = 3s;

std::string socketPath() {
    if (const char *path = std::getenv("OGURA_SOCKET"); path != nullptr && path[0] != '\0') {
        return path;
    }
    const char *runtime = std::getenv("XDG_RUNTIME_DIR");
    return runtime != nullptr ? std::string(runtime) + "/ogura/engine.sock" : std::string();
}

/// Waits for `events` on `fd`. False when the time is over
bool waitFor(int fd, short events, std::chrono::steady_clock::time_point deadline) {
    while (true) {
        auto left = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - std::chrono::steady_clock::now()).count();
        if (left <= 0) {
            return false;
        }
        struct pollfd poller = {fd, events, 0};
        int ready = poll(&poller, 1, static_cast<int>(left));
        if (ready > 0) {
            return true;
        }
        if (ready < 0 && errno != EINTR) {
            return false;
        }
    }
}

} // namespace

Connection::Connection(std::string serverPath, Handlers handlers) : serverPath_(std::move(serverPath)), handlers_(std::move(handlers)) {
    if (const char *path = std::getenv("OGURA_SERVER"); path != nullptr && path[0] != '\0') {
        serverPath_ = path;
    }
}

Connection::~Connection() {
    if (fd_ >= 0) {
        handlers_.unwatch();
        close(fd_);
    }
}

bool Connection::ensure() {
    if (fd_ >= 0) {
        return true;
    }
    auto now = std::chrono::steady_clock::now();
    if (retryAfter_ && now < *retryAfter_) {
        return false;
    }
    if (!connectOnce()) {
        handlers_.startServer(serverPath_);
        auto deadline = now + kStartTime;
        while (fd_ < 0 && std::chrono::steady_clock::now() < deadline) {
            std::this_thread::sleep_for(50ms);
            connectOnce();
        }
    }
    if (fd_ < 0) {
        handlers_.warn("ogura-server cannot be reached");
        retryAfter_ = std::chrono::steady_clock::now() + kRetryTime;
        return false;
    }
    retryAfter_.reset();
    auto hello = request({{"kind", "hello"}, {"version", kProtocolVersion}});
    if (!hello || hello->contains("error")) {
        if (hello) {
            handlers_.warn("ogura-server: " + (*hello)["error"].get<std::string>());
        }
        lose();
        retryAfter_ = std::chrono::steady_clock::now() + kRetryTime;
        return false;
    }
    if (auto greeting = handlers_.greeting()) {
        request(std::move(*greeting));
    }
    return fd_ >= 0;
}

bool Connection::connectOnce() {
    auto path = socketPath();
    struct sockaddr_un address = {};
    if (path.empty() || path.size() >= sizeof(address.sun_path)) {
        return false;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (fd < 0) {
        return false;
    }
    address.sun_family = AF_UNIX;
    std::memcpy(address.sun_path, path.c_str(), path.size() + 1);
    if (connect(fd, reinterpret_cast<struct sockaddr *>(&address), sizeof(address)) != 0) {
        close(fd);
        return false;
    }
    fd_ = fd;
    buffer_.clear();
    handlers_.watch(fd_);
    return true;
}

bool Connection::sendMessage(const nlohmann::json &message) {
    auto text = message.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
    std::string bytes;
    for (int shift = 0; shift < 32; shift += 8) {
        bytes.push_back(static_cast<char>((text.size() >> shift) & 0xFF));
    }
    bytes += text;
    auto deadline = std::chrono::steady_clock::now() + kAnswerTime;
    size_t sent = 0;
    while (sent < bytes.size()) {
        ssize_t count = send(fd_, bytes.data() + sent, bytes.size() - sent, MSG_NOSIGNAL);
        if (count > 0) {
            sent += static_cast<size_t>(count);
        } else if (count < 0 && errno == EAGAIN) {
            if (!waitFor(fd_, POLLOUT, deadline)) {
                return false;
            }
        } else if (count < 0 && errno == EINTR) {
            continue;
        } else {
            return false;
        }
    }
    return true;
}

bool Connection::receive() {
    char bytes[65536];
    while (true) {
        ssize_t count = recv(fd_, bytes, sizeof(bytes), 0);
        if (count > 0) {
            buffer_.append(bytes, static_cast<size_t>(count));
        } else if (count < 0 && errno == EINTR) {
            continue;
        } else {
            return count < 0 && errno == EAGAIN;
        }
    }
}

std::optional<nlohmann::json> Connection::nextMessage() {
    while (buffer_.size() >= 4) {
        size_t length = 0;
        for (int index = 0; index < 4; index++) {
            length |= static_cast<size_t>(static_cast<unsigned char>(buffer_[index])) << (8 * index);
        }
        if (length > kLongestMessage) {
            lose();
            return std::nullopt;
        }
        if (buffer_.size() < 4 + length) {
            return std::nullopt;
        }
        auto message = nlohmann::json::parse(buffer_.data() + 4, buffer_.data() + 4 + length, nullptr, false);
        buffer_.erase(0, 4 + length);
        if (message.is_object()) {
            return message;
        }
    }
    return std::nullopt;
}

void Connection::readable() {
    if (fd_ < 0) {
        return;
    }
    bool open = receive();
    while (auto message = nextMessage()) {
        if (!message->contains("id")) {
            handlers_.onUpdate(*message);
        }
    }
    if (!open) {
        lose();
    }
}

std::optional<nlohmann::json> Connection::request(nlohmann::json message) {
    if (fd_ < 0) {
        return std::nullopt;
    }
    int64_t id = nextID_++;
    message["id"] = id;
    if (!sendMessage(message)) {
        lose();
        return std::nullopt;
    }
    auto deadline = std::chrono::steady_clock::now() + kAnswerTime;
    while (fd_ >= 0) {
        // Not more than one at a time: an update's handler may ask the server something of its own
        while (auto reply = nextMessage()) {
            if (!reply->contains("id")) {
                handlers_.onUpdate(*reply);
            } else if ((*reply)["id"] == id) {
                return reply;
            }
        }
        if (fd_ < 0 || !waitFor(fd_, POLLIN, deadline) || !receive()) {
            break;
        }
    }
    lose();
    return std::nullopt;
}

void Connection::lose() {
    if (fd_ < 0) {
        return;
    }
    handlers_.unwatch();
    close(fd_);
    fd_ = -1;
    buffer_.clear();
    handlers_.onLost();
}
