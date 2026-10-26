#include "engine.h"

#include <algorithm>
#include <ctime>
#include <fcitx-config/iniparser.h>
#include <fcitx-utils/i18n.h>
#include <fcitx-utils/log.h>
#include <fcitx-utils/misc.h>
#include <fcitx-utils/utf8.h>
#include <fcitx/candidatelist.h>
#include <fcitx/inputpanel.h>
#include <fcitx/text.h>
#include <fcitx/userinterface.h>

using namespace fcitx;

namespace {

/// How much of the text on each side of the cursor goes to the server, in characters (the conversion reads 30)
constexpr size_t kSurroundingLength = 60;

/// `length` characters of `text` from character `start`
std::string characters(const std::string &text, size_t start, size_t length) {
    auto begin = utf8::nextNChar(text.begin(), start);
    return std::string(begin, utf8::nextNChar(begin, length));
}

/// The text around the cursor, when the app tells it
std::optional<nlohmann::json> surrounding(InputContext *context) {
    if (!context->capabilityFlags().test(CapabilityFlag::SurroundingText) || !context->surroundingText().isValid()) {
        return std::nullopt;
    }
    const auto &around = context->surroundingText();
    const auto &text = around.text();
    auto length = utf8::lengthValidated(text);
    if (length == utf8::INVALID_LENGTH || around.cursor() > length || around.anchor() > length) {
        return std::nullopt;
    }
    // Selected text is replaced by what is typed
    size_t left = std::min(around.cursor(), around.anchor()), right = std::max(around.cursor(), around.anchor());
    size_t leftStart = left > kSurroundingLength ? left - kSurroundingLength : 0;
    return nlohmann::json{{"left", characters(text, leftStart, left - leftStart)},
                          {"right", characters(text, right, std::min(kSurroundingLength, length - right))}};
}

class OguraCandidate : public CandidateWord {
public:
    OguraCandidate(OguraEngine *engine, int row, Text text, Text note) : CandidateWord(std::move(text)), engine_(engine), row_(row) {
        setComment(std::move(note));
    }

    void select(InputContext *context) const override { engine_->pick(context, row_); }

private:
    OguraEngine *engine_;
    int row_;
};

} // namespace

// OguraState

OguraState::OguraState(OguraEngine *engine, InputContext *context) : engine_(engine), context_(context) {
    for (auto byte : context->uuid()) {
        constexpr char digits[] = "0123456789abcdef";
        id_.push_back(digits[byte >> 4]);
        id_.push_back(digits[byte & 15]);
    }
    engine_->add(this);
}

OguraState::~OguraState() { engine_->remove(this); }

void OguraState::apply(const nlohmann::json &reply, bool commits) {
    if (commits && reply.contains("commits")) {
        for (const auto &text : reply["commits"]) {
            context_->commitString(text.get<std::string>());
        }
    }
    if (reply.contains("view")) {
        show(reply["view"]);
    }
}

void OguraState::show(const nlohmann::json &view) {
    Text preedit;
    shown_.clear();
    for (const auto &part : view.value("preedit", nlohmann::json::array())) {
        auto text = part.value("text", std::string());
        preedit.append(text, part.value("style", std::string()) == "focused" ? TextFormatFlag::HighLight : TextFormatFlag::Underline);
        shown_ += text;
    }
    auto length = utf8::lengthValidated(shown_);
    if (length != utf8::INVALID_LENGTH && !shown_.empty()) {
        auto cursor = std::min<size_t>(view.value("cursor", length), length);
        preedit.setCursor(static_cast<int>(utf8::nextNChar(shown_.begin(), cursor) - shown_.begin()));
    }
    auto &panel = context_->inputPanel();
    panel.reset();
    if (context_->capabilityFlags().test(CapabilityFlag::Preedit)) {
        panel.setClientPreedit(preedit);
    } else {
        panel.setPreedit(preedit);
    }

    const auto &candidates = view.value("candidates", nlohmann::json::array());
    if (!candidates.empty()) {
        auto list = std::make_unique<CommonCandidateList>();
        bool numbered = view.value("numbered", false);
        list->setPageSize(view.value("pageSize", 9));
        list->setLayoutHint(CandidateLayoutHint::Vertical);
        std::vector<std::string> labels;
        for (int number = 1; number <= list->pageSize(); number++) {
            labels.push_back(numbered ? std::to_string(number) + " " : "");
        }
        list->setLabels(labels);
        int row = 0;
        for (const auto &candidate : candidates) {
            Text note;
            if (candidate.contains("note") && candidate["note"].is_string()) {
                note.append(candidate["note"].get<std::string>());
            }
            list->append(std::make_unique<OguraCandidate>(engine_, row++, Text(candidate.value("text", std::string())), std::move(note)));
        }
        if (view.contains("selected") && view["selected"].is_number_integer()) {
            int selected = view["selected"];
            if (selected >= 0 && selected < list->totalSize()) {
                list->setGlobalCursorIndex(selected);
                list->setPage(selected / list->pageSize());
            }
        }
        panel.setCandidateList(std::move(list));
    }
    context_->updatePreedit();
    context_->updateUserInterface(UserInterfaceComponent::InputPanel);
    if (auto mode = view.value("mode", mode_); mode != mode_) {
        mode_ = mode;
        context_->updateUserInterface(UserInterfaceComponent::StatusArea);
    }
}

void OguraState::commitShown() {
    if (!shown_.empty()) {
        context_->commitString(shown_);
    }
    clear();
}

void OguraState::clear() {
    shown_.clear();
    context_->inputPanel().reset();
    context_->updatePreedit();
    context_->updateUserInterface(UserInterfaceComponent::InputPanel);
}

// OguraEngine

OguraEngine::OguraEngine(Instance *instance)
    : instance_(instance),
      connection_(OGURA_SERVER,
                  {
                      .onUpdate =
                          [this](const nlohmann::json &update) {
                              if (auto found = states_.find(update.value("context", std::string())); found != states_.end()) {
                                  found->second->apply(update);
                              }
                          },
                      .onLost =
                          [this]() {
                              // What was shown is in the app's hands now: it must not vanish with the server
                              for (auto &[id, state] : states_) {
                                  state->known = false;
                                  state->commitShown();
                              }
                          },
                      .greeting = [this]() { return std::optional<nlohmann::json>(settingsMessage(config_)); },
                      .startServer = [](const std::string &path) { startProcess({path}, "/"); },
                      .watch =
                          [this](int fd) {
                              watcher_ = instance_->eventLoop().addIOEvent(fd, IOEventFlag::In, [this](EventSourceIO *, int, IOEventFlags) {
                                  connection_.readable();
                                  return true;
                              });
                          },
                      .unwatch = [this]() { watcher_.reset(); },
                      .warn = [](const std::string &line) { FCITX_WARN() << line; },
                  }),
      factory_([this](InputContext &context) { return new OguraState(this, &context); }) {
    registerDomain("fcitx5-ogura", FCITX_INSTALL_LOCALEDIR);
    instance_->inputContextManager().registerProperty("oguraState", &factory_);
    reloadConfig();
}

void OguraEngine::setConfig(const RawConfig &config) {
    config_.load(config, true);
    safeSaveAsIni(config_, "conf/ogura.conf");
    if (connection_.isConnected()) {
        connection_.request(settingsMessage(config_));
    }
}

void OguraEngine::reloadConfig() {
    readAsIni(config_, "conf/ogura.conf");
    if (connection_.isConnected()) {
        connection_.request(settingsMessage(config_));
    }
}

OguraEngine::~OguraEngine() = default;

void OguraEngine::add(OguraState *state) { states_[state->id()] = state; }

void OguraEngine::remove(OguraState *state) {
    if (state->known) {
        connection_.request({{"kind", "close"}, {"context", state->id()}});
    }
    states_.erase(state->id());
}

std::optional<nlohmann::json> OguraEngine::ask(OguraState *state, nlohmann::json message) {
    if (!connection_.ensure()) {
        return std::nullopt;
    }
    message["context"] = state->id();
    auto reply = connection_.request(std::move(message));
    state->known = reply.has_value();
    return reply;
}

void OguraEngine::keyEvent(const InputMethodEntry &, KeyEvent &event) {
    auto key = event.rawKey();
    if (event.isRelease() || key.isModifier()) {
        return;
    }
    auto *context = event.inputContext();
    if (context->capabilityFlags().testAny(CapabilityFlag::PasswordOrSensitive)) {
        return;
    }
    auto *state = this->state(context);
    struct timespec now = {};
    clock_gettime(CLOCK_MONOTONIC, &now);
    nlohmann::json message = {
        {"kind", "key"},
        {"key",
         {{"symbol", static_cast<uint32_t>(key.sym())},
          {"modifiers", static_cast<uint32_t>(key.states()) & 0xFF},
          {"isRepeat", key.states().test(KeyState::Repeat)},
          {"time", static_cast<double>(now.tv_sec) + static_cast<double>(now.tv_nsec) / 1e9}}},
    };
    if (auto around = surrounding(context)) {
        message["surrounding"] = *around;
    }
    auto reply = ask(state, std::move(message));
    if (!reply) {
        return;
    }
    state->apply(*reply);
    if (reply->value("handled", false)) {
        event.filterAndAccept();
    }
}

void OguraEngine::activate(const InputMethodEntry &, InputContextEvent &) {
    // Ready for the first key: starting the server takes a moment
    connection_.ensure();
}

void OguraEngine::deactivate(const InputMethodEntry &, InputContextEvent &event) {
    finish(event.inputContext(), event.type() != EventType::InputContextSwitchInputMethod);
}

void OguraEngine::reset(const InputMethodEntry &, InputContextEvent &event) { finish(event.inputContext(), true); }

void OguraEngine::finish(InputContext *context, bool byApp) {
    auto *state = this->state(context);
    if (!state->known) {
        state->clear();
        return;
    }
    auto reply = ask(state, {{"kind", "commit"}});
    if (!reply) {
        return;
    }
    // Apps that put the text being typed into the document themselves when they lose the focus would have it twice
    bool appCommits = byApp && context->capabilityFlags().test(CapabilityFlag::ClientUnfocusCommit);
    state->apply(*reply, !appCommits);
}

void OguraEngine::pick(InputContext *context, int row) {
    auto *state = this->state(context);
    if (auto reply = ask(state, {{"kind", "pick"}, {"row", row}})) {
        state->apply(*reply);
    }
}

std::string OguraEngine::subModeLabelImpl(const InputMethodEntry &, InputContext &context) {
    return state(&context)->mode() == "latin" ? "A" : "あ";
}

FCITX_ADDON_FACTORY_V2(ogura, OguraFactory);
