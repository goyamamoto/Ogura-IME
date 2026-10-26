#include "settings.h"

#include <algorithm>
#include <glib.h>
#include <glib/gi18n.h>

namespace {

constexpr char kGroup[] = "Ogura";

std::string folder() { return std::string(g_get_user_config_dir()) + "/ogura"; }

std::string path() { return folder() + "/ibus.conf"; }

bool allows(const Settings::Item &item, const std::string &value) {
    if (item.choices.empty()) {
        return value == "true" || value == "false";
    }
    return std::any_of(item.choices.begin(), item.choices.end(), [&](const auto &choice) { return choice.value == value; });
}

} // namespace

const std::vector<Settings::Item> &Settings::items() {
    static const std::vector<Item> items = {
        {"liveConversion", N_("Convert while typing (live conversion)"), {}, "true"},
        {"halfWidthSpace", N_("Type half-width spaces"), {}, "true"},
        {"halfWidthSymbols", N_("Type half-width symbols"), {}, "true"},
        {"keys", N_("Key bindings"), {{"msIME", N_("MS-IME")}, {"macOS", N_("macOS")}}, "msIME"},
        {"punctuation",
         N_("Punctuation"),
         {{"japanese", N_("Japanese comma and full stop")},
          {"commaKuten", N_("Comma and Japanese full stop")},
          {"toutenPeriod", N_("Japanese comma and period")},
          {"western", N_("Comma and period")}},
         "japanese"},
        {"learning",
         N_("Learning"),
         {{"inputAndOutput", N_("Learn")}, {"onlyOutput", N_("Learn nothing new")}, {"nothing", N_("Do not use what was learned")}},
         "inputAndOutput"},
        {"model", N_("Conversion model"), {{"genmai", N_("genmai (more accurate)")}, {"zenz", N_("zenz-v3.2-small (faster)")}}, "genmai"},
    };
    return items;
}

void Settings::load() {
    GKeyFile *file = g_key_file_new();
    g_key_file_load_from_file(file, path().c_str(), G_KEY_FILE_NONE, nullptr);
    for (const auto &item : items()) {
        char *value = g_key_file_get_string(file, kGroup, item.name.c_str(), nullptr);
        values_[item.name] = value != nullptr && allows(item, value) ? value : item.standard;
        g_free(value);
    }
    g_key_file_free(file);
}

void Settings::save() const {
    GKeyFile *file = g_key_file_new();
    // What another version keeps in the file stays
    g_key_file_load_from_file(file, path().c_str(), G_KEY_FILE_KEEP_COMMENTS, nullptr);
    for (const auto &[name, value] : values_) {
        g_key_file_set_string(file, kGroup, name.c_str(), value.c_str());
    }
    g_mkdir_with_parents(folder().c_str(), 0700);
    GError *error = nullptr;
    if (!g_key_file_save_to_file(file, path().c_str(), &error)) {
        g_warning("the settings could not be saved: %s", error->message);
        g_error_free(error);
    }
    g_key_file_free(file);
}

const std::string &Settings::value(const std::string &name) const { return values_.at(name); }

bool Settings::set(const std::string &name, const std::string &value) {
    for (const auto &item : items()) {
        if (item.name == name && allows(item, value) && values_[name] != value) {
            values_[name] = value;
            return true;
        }
    }
    return false;
}

nlohmann::json Settings::message() const {
    auto settings = nlohmann::json::object();
    for (const auto &item : items()) {
        const auto &value = values_.at(item.name);
        if (item.choices.empty()) {
            settings[item.name] = value == "true";
        } else {
            settings[item.name] = value;
        }
    }
    return {{"kind", "settings"}, {"settings", settings}};
}
