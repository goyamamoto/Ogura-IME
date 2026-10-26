#ifndef OGURA_IBUS_SETTINGS_H
#define OGURA_IBUS_SETTINGS_H

#include <map>
#include <nlohmann/json.hpp>
#include <string>
#include <vector>

/// The user's settings, changed in the input method's menu and kept in ~/.config/ogura/ibus.conf
class Settings {
public:
    struct Choice {
        std::string value;
        /// What the menu says, not yet translated
        const char *label;
    };
    struct Item {
        /// The name in the file and in the server's message
        std::string name;
        const char *label;
        /// Empty for a switch, whose values are "true" and "false"
        std::vector<Choice> choices;
        std::string standard;
    };

    static const std::vector<Item> &items();

    /// Reads the file. What is missing or not among the choices is as standard
    void load();
    void save() const;
    const std::string &value(const std::string &name) const;
    /// False when there is no such setting or value, or it is the one already chosen
    bool set(const std::string &name, const std::string &value);
    /// The settings as the server takes them (its Protocol.swift)
    nlohmann::json message() const;

private:
    std::map<std::string, std::string> values_;
};

#endif
