#ifndef OGURA_CONNECTION_H
#define OGURA_CONNECTION_H

#include <chrono>
#include <cstdint>
#include <functional>
#include <nlohmann/json.hpp>
#include <optional>
#include <string>

/// A front end's connection to ogura-server: messages of JSON after their length in four bytes (see the server's
/// Protocol.swift). Starts the server when it does not run. Used from the front end's main thread only; the front end's
/// main loop tells it when there is something to read.
class Connection {
public:
    struct Handlers {
        /// A message the server sent of its own: what an input shows changed
        std::function<void(const nlohmann::json &update)> onUpdate;
        /// The server is gone, and with it what the inputs held
        std::function<void()> onLost;
        /// What the server is told first, after the greeting: the settings. None when there is nothing to tell
        std::function<std::optional<nlohmann::json>()> greeting;
        /// Starts the server's program
        std::function<void(const std::string &path)> startServer;
        /// Calls `readable` whenever there is something to read from `fd`, until `unwatch`
        std::function<void(int fd)> watch;
        std::function<void()> unwatch;
        std::function<void(const std::string &line)> warn;
    };

    Connection(std::string serverPath, Handlers handlers);
    ~Connection();
    Connection(const Connection &) = delete;
    Connection &operator=(const Connection &) = delete;

    /// Connects when not connected, starting the server. False when it cannot be reached (not tried again at once)
    bool ensure();
    bool isConnected() const { return fd_ >= 0; }
    /// Sends a request and waits for its answer. Updates that come first are handed on first. None when the server is gone
    std::optional<nlohmann::json> request(nlohmann::json message);
    /// There is something to read
    void readable();

private:
    bool connectOnce();
    bool sendMessage(const nlohmann::json &message);
    /// Reads what there is. False when the connection is gone
    bool receive();
    std::optional<nlohmann::json> nextMessage();
    void lose();

    std::string serverPath_;
    Handlers handlers_;
    int fd_ = -1;
    int64_t nextID_ = 1;
    std::string buffer_;
    std::optional<std::chrono::steady_clock::time_point> retryAfter_;
};

#endif
