#include "engine.h"

#include "connection.h"
#include "settings.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <glib-unix.h>
#include <glib/gi18n.h>
#include <set>
#include <string>
#include <unistd.h>

namespace {

/// How much of the text on each side of the cursor goes to the server, in characters (the conversion reads 30)
constexpr glong kSurroundingLength = 60;
/// The clause being converted: its background and text
constexpr guint kFocusedBackground = 0xD1EAFF, kFocusedText = 0x000000;
/// A panel writes numbers where a label is empty: this is not empty, and shows nothing
constexpr char kNoLabel[] = "​";

/// When what is shown is nudged and put back, in milliseconds one after the other (see nudgePreedit): twice, for a slow frame
constexpr std::array<guint, 4> kNudgeDelays = {60, 25, 250, 25};
/// What the nudge puts at the end: a character that shows nothing (ZERO WIDTH SPACE)
constexpr char kNudge[] = "\u200B";

/// The modifiers as X11 numbers them
constexpr guint kModifiers = 0xFF;

/// How the candidates are listed: one under the other
constexpr IBusOrientation kOrientation = IBUS_ORIENTATION_VERTICAL;

class Input;

/// What all inputs of this process share: the connection, the settings
class Front {
public:
    static Front &shared() {
        static Front front;
        return front;
    }

    std::set<Input *> inputs;
    Settings settings;
    Connection connection;

private:
    Front();

    guint watch_ = 0;
};

/// What an input shows. The server holds the rest
class Input {
public:
    explicit Input(IBusEngine *engine) : engine_(engine) {
        static int count = 0;
        id_ = "ibus-" + std::to_string(getpid()) + "-" + std::to_string(count++);
        lookupTable_ = IBUS_LOOKUP_TABLE(g_object_ref_sink(ibus_lookup_table_new(9, 0, TRUE, FALSE)));
        Front::shared().inputs.insert(this);
        makeProperties();
    }

    ~Input() {
        stopNudging();
        auto &front = Front::shared();
        front.inputs.erase(this);
        if (known_) {
            front.connection.request({{"kind", "close"}, {"context", id_}});
        }
        g_object_unref(properties_);
        g_object_unref(lookupTable_);
    }

    const std::string &id() const { return id_; }

    gboolean key(guint symbol, guint state) {
        if ((state & IBUS_RELEASE_MASK) != 0) {
            held_ = 0;
            return FALSE;
        }
        if (isModifier(symbol) || secret_) {
            return FALSE;
        }
        guint modifiers = state & kModifiers;
        if ((state & IBUS_SUPER_MASK) != 0) {
            modifiers |= IBUS_MOD4_MASK;
        }
        nlohmann::json message = {
            {"kind", "key"},
            {"key",
             {{"symbol", symbol}, {"modifiers", modifiers}, {"isRepeat", held_ == symbol}, {"time", static_cast<double>(g_get_monotonic_time()) / 1e6}}},
        };
        held_ = symbol;
        if (auto around = surrounding()) {
            message["surrounding"] = *around;
        }
        auto reply = ask(std::move(message));
        if (!reply) {
            return FALSE;
        }
        apply(*reply);
        return reply->value("handled", false);
    }

    /// The composition is over and the app has its text: IBus puts the preedit there when the input loses the focus or is
    /// reset (IBUS_ENGINE_PREEDIT_COMMIT). The server learns what it was, and is told nothing more about it
    void over() {
        held_ = 0;
        if (known_ && !shown_.empty()) {
            ask({{"kind", "commit"}});
        }
        clear();
    }

    /// The server is gone, and what was typed with it: the text shown goes into the app
    void lost() {
        known_ = false;
        if (!shown_.empty()) {
            ibus_engine_commit_text(engine_, ibus_text_new_from_string(shown_.c_str()));
        }
        clear();
    }

    void apply(const nlohmann::json &reply) {
        if (reply.contains("commits")) {
            for (const auto &text : reply["commits"]) {
                ibus_engine_commit_text(engine_, ibus_text_new_from_string(text.get<std::string>().c_str()));
            }
        }
        if (reply.contains("view")) {
            show(reply["view"]);
        }
    }

    void pick(int row) {
        if (auto reply = ask({{"kind", "pick"}, {"row", row}})) {
            apply(*reply);
        }
    }

    void clicked(guint index) {
        guint size = ibus_lookup_table_get_page_size(lookupTable_);
        pick(static_cast<int>(ibus_lookup_table_get_cursor_pos(lookupTable_) / size * size + index));
    }

    /// Moves in the candidates by the arrow keys, without going around
    void move(int rows) {
        int count = static_cast<int>(ibus_lookup_table_get_number_of_candidates(lookupTable_));
        int from = static_cast<int>(ibus_lookup_table_get_cursor_pos(lookupTable_));
        int to = std::clamp(from + rows, 0, std::max(0, count - 1));
        for (int step = 0; step < std::abs(to - from); step++) {
            key(to > from ? IBUS_KEY_Down : IBUS_KEY_Up, 0);
            held_ = 0;
        }
    }

    int pageSize() const { return static_cast<int>(ibus_lookup_table_get_page_size(lookupTable_)); }

    void focused() {
        ibus_engine_register_properties(engine_, properties_);
        // The text around the cursor is wanted
        ibus_engine_get_surrounding_text(engine_, nullptr, nullptr, nullptr);
        // Ready for the first key: starting the server takes a moment
        Front::shared().connection.ensure();
    }

    void contentType(guint purpose, guint hints) {
        secret_ = purpose == IBUS_INPUT_PURPOSE_PASSWORD || purpose == IBUS_INPUT_PURPOSE_PIN || (hints & IBUS_INPUT_HINT_PRIVATE) != 0;
        // A field of vertical text, as the app tells it (GTK_INPUT_HINT_VERTICAL_WRITING). IBus's daemon tells the panel
        // too, and the panel places the window: a vertical list to the left of the cursor's column, its top at the cursor,
        // a horizontal one below the column. The engine draws nothing; its part is a vertical list (see orientation)
        verticalWriting_ = (hints & IBUS_INPUT_HINT_VERTICAL_WRITING) != 0;
    }

    /// The candidates' orientation: in vertical writing a vertical list always, so that the panel puts it beside the column
    IBusOrientation orientation() const { return verticalWriting_ ? IBUS_ORIENTATION_VERTICAL : kOrientation; }

    void activateProperty(const std::string &key, guint state) {
        auto dot = key.find('.');
        if (dot == std::string::npos || state != PROP_STATE_CHECKED) {
            // A switch
            if (Front::shared().settings.set(key, state == PROP_STATE_CHECKED ? "true" : "false")) {
                settingsChanged();
            }
            return;
        }
        auto name = key.substr(0, dot), value = key.substr(dot + 1);
        if (name == "InputMode") {
            if (auto reply = ask({{"kind", "mode"}, {"mode", value}})) {
                apply(*reply);
            }
        } else if (Front::shared().settings.set(name, value)) {
            settingsChanged();
        }
    }

    /// Shows the settings as they are now
    void refreshProperties() {
        auto &settings = Front::shared().settings;
        for (const auto &item : Settings::items()) {
            if (item.choices.empty()) {
                update(item.name, settings.value(item.name) == "true");
            }
            for (const auto &choice : item.choices) {
                update(item.name + "." + choice.value, settings.value(item.name) == choice.value);
            }
        }
    }

private:
    static bool isModifier(guint symbol) {
        return (symbol >= IBUS_KEY_Shift_L && symbol <= IBUS_KEY_Hyper_R) || (symbol >= IBUS_KEY_ISO_Lock && symbol <= IBUS_KEY_ISO_Level5_Lock) ||
               symbol == IBUS_KEY_Mode_switch || symbol == IBUS_KEY_Num_Lock;
    }

    /// Asks the server about this input. None when it is gone
    std::optional<nlohmann::json> ask(nlohmann::json message) {
        auto &connection = Front::shared().connection;
        if (!connection.ensure()) {
            return std::nullopt;
        }
        message["context"] = id_;
        auto reply = connection.request(std::move(message));
        known_ = reply.has_value();
        return reply;
    }

    /// The text around the cursor, when the app tells it
    std::optional<nlohmann::json> surrounding() {
        if ((engine_->client_capabilities & IBUS_CAP_SURROUNDING_TEXT) == 0) {
            return std::nullopt;
        }
        IBusText *text = nullptr;
        guint cursor = 0, anchor = 0;
        ibus_engine_get_surrounding_text(engine_, &text, &cursor, &anchor);
        if (text == nullptr) {
            return std::nullopt;
        }
        const char *around = ibus_text_get_text(text);
        glong length = g_utf8_strlen(around, -1);
        std::optional<nlohmann::json> result;
        // Selected text is replaced by what is typed
        glong left = std::min(cursor, anchor), right = std::max(cursor, anchor);
        if (g_utf8_validate(around, -1, nullptr) && right <= length) {
            glong start = std::max(0L, left - kSurroundingLength), end = std::min(length, right + kSurroundingLength);
            result = nlohmann::json{{"left", characters(around, start, left)}, {"right", characters(around, right, end)}};
        }
        g_object_unref(text);
        return result;
    }

    static std::string characters(const char *text, glong start, glong end) {
        const char *from = g_utf8_offset_to_pointer(text, start), *to = g_utf8_offset_to_pointer(from, end - start);
        return std::string(from, to);
    }

    void show(const nlohmann::json &view) {
        auto before = std::make_pair(shown_, cursor_);
        showPreedit(view);
        nudgePreedit(view, before != std::make_pair(shown_, cursor_));
        showCandidates(view);
        if (auto mode = view.value("mode", mode_); mode != mode_) {
            mode_ = mode;
            showMode();
        }
    }

    /// `nudge`: with a character that shows nothing at the end, for the app alone (see nudgePreedit)
    void showPreedit(const nlohmann::json &view, bool nudge = false) {
        shown_.clear();
        std::vector<std::pair<guint, guint>> focused;
        guint position = 0;
        for (const auto &part : view.value("preedit", nlohmann::json::array())) {
            auto text = part.value("text", std::string());
            auto length = static_cast<guint>(g_utf8_strlen(text.c_str(), -1));
            if (part.value("style", std::string()) == "focused") {
                focused.emplace_back(position, position + length);
            }
            shown_ += text;
            position += length;
        }
        IBusText *preedit = ibus_text_new_from_string((nudge ? shown_ + kNudge : shown_).c_str());
        if (position > 0) {
            ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_UNDERLINE, IBUS_ATTR_UNDERLINE_SINGLE, 0, static_cast<gint>(position));
        }
        for (auto [start, end] : focused) {
            ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_BACKGROUND, kFocusedBackground, start, static_cast<gint>(end));
            ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_FOREGROUND, kFocusedText, start, static_cast<gint>(end));
        }
        cursor_ = std::min<guint>(view.value("cursor", position), position);
        converting_ = !focused.empty();
        ibus_engine_update_preedit_text_with_mode(engine_, preedit, cursor_, !shown_.empty(), IBUS_ENGINE_PREEDIT_COMMIT);
    }

    /// GNOME puts the candidates where the app says its cursor is. GTK 4 under Wayland says it only when the text of the
    /// preedit changes, not when the cursor in it moves, and says the place from before the change (gtkimcontextwayland.c,
    /// text_input_done): the candidates came under the clause before. So a little after a clause was gone to, when the
    /// app has laid the text out, the text is changed, by a character that shows nothing, and put back
    void nudgePreedit(const nlohmann::json &view, bool changed) {
        nudged_ = view;
        if (!changed) {
            return;
        }
        stopNudging();
        static const bool needed = [] {
            const char *desktop = g_getenv("XDG_CURRENT_DESKTOP");
            return g_getenv("WAYLAND_DISPLAY") != nullptr && desktop != nullptr && strstr(desktop, "GNOME") != nullptr;
        }();
        if (needed && converting_) {
            scheduleNudge();
        }
    }

    void scheduleNudge() {
        nudge_ = g_timeout_add(kNudgeDelays[nudges_],
                               [](gpointer self) -> gboolean {
                                   static_cast<Input *>(self)->nudgeNow();
                                   return G_SOURCE_REMOVE;
                               },
                               this);
    }

    void nudgeNow() {
        nudge_ = 0;
        showPreedit(nudged_, nudges_ % 2 == 0);
        if (++nudges_ < kNudgeDelays.size()) {
            scheduleNudge();
        }
    }

    void stopNudging() {
        if (nudge_ != 0) {
            g_source_remove(nudge_);
            nudge_ = 0;
        }
        nudges_ = 0;
    }

    void showCandidates(const nlohmann::json &view) {
        const auto &candidates = view.value("candidates", nlohmann::json::array());
        if (candidates.empty()) {
            ibus_lookup_table_clear(lookupTable_);
            ibus_engine_hide_lookup_table(engine_);
            return;
        }
        ibus_lookup_table_clear(lookupTable_);
        auto size = std::clamp(view.value("pageSize", 9), 1, 16);
        bool numbered = view.value("numbered", false);
        ibus_lookup_table_set_page_size(lookupTable_, static_cast<guint>(size));
        ibus_lookup_table_set_orientation(lookupTable_, orientation());
        for (int index = 0; index < size; index++) {
            ibus_lookup_table_set_label(lookupTable_, static_cast<guint>(index),
                                        ibus_text_new_from_string(numbered ? std::to_string(index + 1).c_str() : kNoLabel));
        }
        for (const auto &candidate : candidates) {
            auto text = candidate.value("text", std::string());
            if (candidate.contains("note") && candidate["note"].is_string()) {
                text += "  " + candidate["note"].get<std::string>();
            }
            ibus_lookup_table_append_candidate(lookupTable_, ibus_text_new_from_string(text.c_str()));
        }
        bool isSelected = view.contains("selected") && view["selected"].is_number_integer();
        int selected = isSelected ? view["selected"].get<int>() : 0;
        if (selected < 0 || selected >= static_cast<int>(candidates.size())) {
            isSelected = false;
            selected = 0;
        }
        ibus_lookup_table_set_cursor_visible(lookupTable_, isSelected);
        ibus_lookup_table_set_cursor_pos(lookupTable_, static_cast<guint>(selected));
        ibus_engine_update_lookup_table(engine_, lookupTable_, TRUE);
    }

    void clear() {
        stopNudging();
        shown_.clear();
        cursor_ = 0;
        converting_ = false;
        ibus_lookup_table_clear(lookupTable_);
        ibus_engine_hide_lookup_table(engine_);
        ibus_engine_update_preedit_text_with_mode(engine_, ibus_text_new_from_string(""), 0, FALSE, IBUS_ENGINE_PREEDIT_COMMIT);
    }

    // The menu

    static IBusProperty *makeProperty(const std::string &key, IBusPropType type, const char *label, bool checked, IBusPropList *sub = nullptr) {
        return ibus_property_new(key.c_str(), type, ibus_text_new_from_string(label), nullptr, nullptr, TRUE, TRUE,
                                 checked ? PROP_STATE_CHECKED : PROP_STATE_UNCHECKED, sub);
    }

    void makeProperties() {
        auto &settings = Front::shared().settings;
        properties_ = IBUS_PROP_LIST(g_object_ref_sink(ibus_prop_list_new()));
        auto *modes = ibus_prop_list_new();
        ibus_prop_list_append(modes, makeProperty("InputMode.japanese", PROP_TYPE_RADIO, _("Hiragana"), true));
        ibus_prop_list_append(modes, makeProperty("InputMode.latin", PROP_TYPE_RADIO, _("Latin letters"), false));
        modeProperty_ = makeProperty("InputMode", PROP_TYPE_MENU, _("Input mode"), false, modes);
        ibus_property_set_symbol(modeProperty_, ibus_text_new_from_static_string("あ"));
        ibus_prop_list_append(properties_, modeProperty_);
        for (const auto &item : Settings::items()) {
            if (item.choices.empty()) {
                ibus_prop_list_append(properties_, makeProperty(item.name, PROP_TYPE_TOGGLE, _(item.label), settings.value(item.name) == "true"));
                continue;
            }
            auto *choices = ibus_prop_list_new();
            for (const auto &choice : item.choices) {
                ibus_prop_list_append(choices, makeProperty(item.name + "." + choice.value, PROP_TYPE_RADIO, _(choice.label), settings.value(item.name) == choice.value));
            }
            ibus_prop_list_append(properties_, makeProperty(item.name, PROP_TYPE_MENU, _(item.label), false, choices));
        }
    }

    /// Finds a property, also in the menus
    static IBusProperty *find(IBusPropList *list, const std::string &key) {
        for (guint index = 0; auto *property = ibus_prop_list_get(list, index); index++) {
            if (key == ibus_property_get_key(property)) {
                return property;
            }
            if (ibus_property_get_prop_type(property) == PROP_TYPE_MENU) {
                if (auto *found = find(ibus_property_get_sub_props(property), key)) {
                    return found;
                }
            }
        }
        return nullptr;
    }

    void update(const std::string &key, bool checked) {
        auto state = checked ? PROP_STATE_CHECKED : PROP_STATE_UNCHECKED;
        if (auto *property = find(properties_, key); property != nullptr && ibus_property_get_state(property) != state) {
            ibus_property_set_state(property, state);
            ibus_engine_update_property(engine_, property);
        }
    }

    void showMode() {
        bool latin = mode_ == "latin";
        ibus_property_set_symbol(modeProperty_, ibus_text_new_from_static_string(latin ? "A" : "あ"));
        ibus_engine_update_property(engine_, modeProperty_);
        update("InputMode.japanese", !latin);
        update("InputMode.latin", latin);
    }

    void settingsChanged() {
        auto &front = Front::shared();
        front.settings.save();
        if (front.connection.isConnected()) {
            front.connection.request(front.settings.message());
        }
        for (auto *input : front.inputs) {
            input->refreshProperties();
        }
    }

    IBusEngine *engine_;
    std::string id_;
    IBusLookupTable *lookupTable_ = nullptr;
    IBusPropList *properties_ = nullptr;
    IBusProperty *modeProperty_ = nullptr;
    std::string shown_;
    /// The cursor in what is shown, in characters
    guint cursor_ = 0;
    /// A clause of what is shown is being converted
    bool converting_ = false;
    /// What is nudged (see nudgePreedit), how far that is, and what waits for the next step
    nlohmann::json nudged_;
    size_t nudges_ = 0;
    guint nudge_ = 0;
    std::string mode_ = "japanese";
    /// The key held down, to tell its repeats
    guint held_ = 0;
    /// A password field
    bool secret_ = false;
    /// A field of vertical text (see contentType)
    bool verticalWriting_ = false;
    /// The server knows this input
    bool known_ = false;
};

Front::Front()
    : connection(OGURA_SERVER, {
                                   .onUpdate =
                                       [this](const nlohmann::json &update) {
                                           for (auto *input : inputs) {
                                               if (input->id() == update.value("context", std::string())) {
                                                   input->apply(update);
                                                   break;
                                               }
                                           }
                                       },
                                   .onLost =
                                       [this]() {
                                           for (auto *input : inputs) {
                                               input->lost();
                                           }
                                       },
                                   .greeting = [this]() { return std::optional<nlohmann::json>(settings.message()); },
                                   .startServer =
                                       [](const std::string &path) {
                                           char *arguments[] = {const_cast<char *>(path.c_str()), nullptr};
                                           g_spawn_async("/", arguments, nullptr, G_SPAWN_STDOUT_TO_DEV_NULL, nullptr, nullptr, nullptr, nullptr);
                                       },
                                   .watch =
                                       [this](int fd) {
                                           watch_ = g_unix_fd_add(
                                               fd, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP | G_IO_ERR),
                                               [](gint, GIOCondition, gpointer self) -> gboolean {
                                                   auto *front = static_cast<Front *>(self);
                                                   auto watched = front->watch_;
                                                   front->connection.readable();
                                                   // Not when it was unwatched meanwhile: it is removed already
                                                   return front->watch_ == watched ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
                                               },
                                               this);
                                       },
                                   .unwatch =
                                       [this]() {
                                           // A source being run is removed by what it returns
                                           if (auto *current = g_main_current_source(); watch_ != 0 && (current == nullptr || g_source_get_id(current) != watch_)) {
                                               g_source_remove(watch_);
                                           }
                                           watch_ = 0;
                                       },
                                   .warn = [](const std::string &line) { g_warning("%s", line.c_str()); },
                               }) {
    settings.load();
}

} // namespace

// IBus's object for an input

struct OguraEngine {
    IBusEngine parent;
    Input *input;
};

struct OguraEngineClass {
    IBusEngineClass parent;
};

G_DEFINE_TYPE(OguraEngine, ogura_engine, IBUS_TYPE_ENGINE)

static Input *inputOf(IBusEngine *engine) { return reinterpret_cast<OguraEngine *>(engine)->input; }

static void ogura_engine_init(OguraEngine *self) { self->input = new Input(IBUS_ENGINE(self)); }

static void ogura_engine_destroy(IBusObject *object) {
    auto *self = reinterpret_cast<OguraEngine *>(object);
    delete self->input;
    self->input = nullptr;
    IBUS_OBJECT_CLASS(ogura_engine_parent_class)->destroy(object);
}

static void ogura_engine_class_init(OguraEngineClass *type) {
    IBUS_OBJECT_CLASS(type)->destroy = ogura_engine_destroy;
    auto *engine = IBUS_ENGINE_CLASS(type);
    engine->process_key_event = [](IBusEngine *self, guint symbol, guint, guint state) -> gboolean { return inputOf(self)->key(symbol, state); };
    engine->focus_in = [](IBusEngine *self) { inputOf(self)->focused(); };
    engine->focus_out = [](IBusEngine *self) { inputOf(self)->over(); };
    engine->enable = [](IBusEngine *self) { inputOf(self)->focused(); };
    engine->disable = [](IBusEngine *self) { inputOf(self)->over(); };
    engine->reset = [](IBusEngine *self) { inputOf(self)->over(); };
    engine->page_up = [](IBusEngine *self) { inputOf(self)->move(-inputOf(self)->pageSize()); };
    engine->page_down = [](IBusEngine *self) { inputOf(self)->move(inputOf(self)->pageSize()); };
    engine->cursor_up = [](IBusEngine *self) { inputOf(self)->move(-1); };
    engine->cursor_down = [](IBusEngine *self) { inputOf(self)->move(1); };
    engine->candidate_clicked = [](IBusEngine *self, guint index, guint, guint) { inputOf(self)->clicked(index); };
    engine->property_activate = [](IBusEngine *self, const gchar *key, guint state) { inputOf(self)->activateProperty(key, state); };
    engine->set_content_type = [](IBusEngine *self, guint purpose, guint hints) { inputOf(self)->contentType(purpose, hints); };
}
