// Types keys into fcitx5 with the Ogura addon loaded and no display, and checks what an app would receive and show. The
// conversion server is started by the addon as usual (OGURA_SERVER, OGURA_SOCKET, OGURA_RESOURCES name a build of it).

#include <csignal>
#include <cstdlib>
#include <cstring>
#include <fcitx-utils/capabilityflags.h>
#include <fcitx-utils/event.h>
#include <fcitx-utils/eventdispatcher.h>
#include <fcitx-utils/key.h>
#include <fcitx-utils/log.h>
#include <fcitx-utils/testing.h>
#include <fcitx-utils/utf8.h>
#include <fcitx/addonmanager.h>
#include <fcitx/candidatelist.h>
#include <fcitx/inputcontextmanager.h>
#include <fcitx/inputmethodgroup.h>
#include <fcitx/inputmethodmanager.h>
#include <fcitx/inputpanel.h>
#include <fcitx/instance.h>
#include <functional>
#include <iostream>
#include <sys/socket.h>
#include <sys/un.h>
#include <testfrontend_public.h>
#include <unistd.h>
#include <vector>

using namespace fcitx;

namespace {

int failures = 0;

void check(bool holds, const std::string &what) {
    std::cout << (holds ? "ok    " : "FAIL  ") << what << std::endl;
    failures += holds ? 0 : 1;
}

template <typename Value>
void equalTo(const Value &got, const Value &wanted, const std::string &what) {
    check(got == wanted, what);
    if (!(got == wanted)) {
        std::cout << "        got    " << got << "\n        wanted " << wanted << std::endl;
    }
}

/// Kills, as a crash would, the server this test's addon talks to: the one listening on its socket (OGURA_SOCKET, or
/// $XDG_RUNTIME_DIR/ogura/engine.sock, where the addon looks), found by the socket's peer credentials. No other
/// ogura-server of the user (a desktop session's) is touched
void killOwnServer() {
    std::string path;
    if (const char *socketPath = std::getenv("OGURA_SOCKET"); socketPath != nullptr && socketPath[0] != '\0') {
        path = socketPath;
    } else if (const char *runtime = std::getenv("XDG_RUNTIME_DIR"); runtime != nullptr) {
        path = std::string(runtime) + "/ogura/engine.sock";
    }
    struct sockaddr_un address = {};
    if (path.empty() || path.size() >= sizeof(address.sun_path)) {
        return;
    }
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        return;
    }
    address.sun_family = AF_UNIX;
    std::memcpy(address.sun_path, path.c_str(), path.size() + 1);
    struct ucred peer = {};
    socklen_t length = sizeof(peer);
    if (connect(fd, reinterpret_cast<struct sockaddr *>(&address), sizeof(address)) == 0 && getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &length) == 0 &&
        peer.pid > 0) {
        kill(peer.pid, SIGKILL);
    }
    close(fd);
}

/// One input of an app, and what it received
struct App {
    Instance *instance;
    AddonInstance *frontend;
    ICUUID id{};
    std::string text;
    std::unique_ptr<HandlerTableEntry<EventHandler>> watcher;

    App(Instance *instance, const std::string &name) : instance(instance) {
        frontend = instance->addonManager().addon("testfrontend");
        id = frontend->call<ITestFrontend::createInputContext>(name);
        watcher = instance->watchEvent(EventType::InputContextCommitString, EventWatcherPhase::PreInputMethod, [this](Event &event) {
            auto &commit = static_cast<CommitStringEvent &>(event);
            if (commit.inputContext()->uuid() == id) {
                text += commit.text();
            }
        });
        context()->setCapabilityFlags(CapabilityFlags{CapabilityFlag::Preedit, CapabilityFlag::SurroundingText});
        context()->focusIn();
    }

    InputContext *context() { return instance->inputContextManager().findByUUID(id); }

    /// Whether the key was the input method's
    bool press(const Key &key) { return frontend->call<ITestFrontend::sendKeyEvent>(id, key, false); }

    void type(const std::string &keys) {
        for (char key : keys) {
            auto shift = key >= 'A' && key <= 'Z' ? KeyStates(KeyState::Shift) : KeyStates();
            press(Key(static_cast<KeySym>(key), shift));
        }
    }

    std::string shown() { return context()->inputPanel().clientPreedit().toString(); }

    int candidates() {
        auto list = context()->inputPanel().candidateList();
        return list ? list->toBulk()->totalSize() : 0;
    }

    std::string taken() {
        auto result = text;
        text.clear();
        return result;
    }

    void setSurrounding(const std::string &around) {
        context()->surroundingText().setText(around, utf8::length(around), utf8::length(around));
        context()->updateSurroundingText();
    }
};

/// Steps with time between them, so that what the server sends of its own arrives
struct Step {
    uint64_t milliseconds;
    std::function<void()> run;
};

} // namespace

int main() {
    setupTestingEnvironment(OGURA_BUILD_DIR, {"src", FCITX_ADDON_DIR}, {"share", FCITX_PKGDATA_DIR "/testing"});
    char program[] = "testogura", disable[] = "--disable=all", enable[] = "--enable=testfrontend,ogura";
    char *arguments[] = {program, disable, enable};
    Instance instance(3, arguments);
    instance.addonManager().registerDefaultLoader(nullptr);
    std::unique_ptr<App> app, other;
    std::vector<Step> steps;

    steps.push_back({0, [&]() {
        auto group = instance.inputMethodManager().currentGroup();
        group.inputMethodList().clear();
        group.inputMethodList().push_back(InputMethodGroupItem("ogura"));
        group.setDefaultInputMethod("ogura");
        instance.inputMethodManager().setGroup(group);
        app = std::make_unique<App>(&instance, "testapp");
        check(instance.inputMethod(app->context()) == "ogura", "Ogura is the input method");
    }});
    steps.push_back({200, [&]() {
        check(!app->press(Key(FcitxKey_Return)), "Enter with nothing typed is the app's");
        check(!app->press(Key("Alt+f")), "Alt+F is the app's");
        app->type("kyouhagithubnipushsita");
        check(!app->shown().empty(), "what is typed is shown at once");
    }});
    // The thorough conversion comes once typing stops
    steps.push_back({4000, [&]() {
        equalTo(app->shown(), std::string("今日はGitHubにpushした"), "the conversion is shown");
        check(app->press(Key(FcitxKey_Return)), "Enter is the input method's");
        equalTo(app->taken(), std::string("今日はGitHubにpushした"), "Enter commits it");
        equalTo(app->shown(), std::string(""), "nothing is shown after it");
        app->type("atsuihonnwoyomu");
        app->press(Key(FcitxKey_space));
        check(app->candidates() > 1, "Space shows candidates");
        app->press(Key(FcitxKey_Escape));
        app->press(Key(FcitxKey_Escape));
        app->press(Key(FcitxKey_Escape));
        equalTo(app->taken(), std::string(""), "Escape commits nothing");
    }});
    steps.push_back({500, [&]() {
        // Whatever Escape left, gone
        while (!app->shown().empty()) {
            app->press(Key(FcitxKey_BackSpace));
        }
        app->type("katakana");
        app->press(Key(FcitxKey_Muhenkan));
        equalTo(app->shown(), std::string("カタカナ"), "無変換 writes katakana");
        app->press(Key(FcitxKey_Muhenkan));
        equalTo(app->shown(), std::string("ｶﾀｶﾅ"), "無変換 again writes half-width katakana");
        app->press(Key(FcitxKey_Muhenkan));
        equalTo(app->shown(), std::string("かたかな"), "無変換 once more writes hiragana");
        app->press(Key(FcitxKey_Return));
        equalTo(app->taken(), std::string("かたかな"), "and Enter commits that");
        app->type("toukyou");
        app->context()->focusOut();
        check(!app->taken().empty(), "losing the focus commits what is shown");
        equalTo(app->shown(), std::string(""), "and shows nothing any more");
        app->context()->focusIn();
        // An app that puts the text in itself does not get it twice
        app->context()->setCapabilityFlags(CapabilityFlags{CapabilityFlag::Preedit, CapabilityFlag::ClientUnfocusCommit});
        app->type("toukyou");
        app->context()->focusOut();
        equalTo(app->taken(), std::string(""), "an app that commits for itself gets nothing more");
        app->context()->setCapabilityFlags(CapabilityFlags{CapabilityFlag::Preedit, CapabilityFlag::SurroundingText});
        app->context()->focusIn();
        app->context()->setCapabilityFlags(CapabilityFlags{CapabilityFlag::Preedit, CapabilityFlag::Password});
        check(!app->press(Key("a")), "a password field gets the keys themselves");
        app->context()->setCapabilityFlags(CapabilityFlags{CapabilityFlag::Preedit, CapabilityFlag::SurroundingText});
    }});
    steps.push_back({200, [&]() {
        // Two inputs do not mix
        other = std::make_unique<App>(&instance, "otherapp");
        other->type("nihon");
        app->context()->focusIn();
        app->type("amerika");
        app->press(Key(FcitxKey_Return));
        check(app->taken().find("日本") == std::string::npos, "another input's text stays its own");
        other->taken();
    }});
    steps.push_back({200, [&]() {
        app->context()->focusIn();
        app->taken();
        app->type("tadasii");
        auto shown = app->shown();
        check(!shown.empty(), "typing again");
        killOwnServer();
    }});
    steps.push_back({500, [&]() {
        auto taken = app->taken();
        check(!taken.empty(), "the server's death commits what was shown (" + taken + ")");
        equalTo(app->shown(), std::string(""), "and shows nothing any more");
    }});
    steps.push_back({500, [&]() {
        app->type("nihonngo");
        app->press(Key(FcitxKey_Return));
        check(!app->taken().empty(), "a new server takes the next keys");
        app.reset();
        other.reset();
    }});

    size_t next = 0;
    std::unique_ptr<EventSourceTime> timer;
    std::function<void()> schedule = [&]() {
        if (next == steps.size()) {
            instance.exit();
            return;
        }
        timer = instance.eventLoop().addTimeEvent(CLOCK_MONOTONIC, now(CLOCK_MONOTONIC) + steps[next].milliseconds * 1000, 0,
                                                  [&](EventSourceTime *, uint64_t) {
                                                      steps[next++].run();
                                                      instance.eventDispatcher().schedule(schedule);
                                                      return true;
                                                  });
    };
    instance.eventDispatcher().schedule(schedule);
    instance.exec();
    std::cout << (failures == 0 ? "all passed" : std::to_string(failures) + " failed") << std::endl;
    return failures == 0 ? 0 : 1;
}
