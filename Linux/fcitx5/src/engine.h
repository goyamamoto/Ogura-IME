#ifndef OGURA_ENGINE_H
#define OGURA_ENGINE_H

#include "config.h"
#include "connection.h"

#include <fcitx/addonfactory.h>
#include <fcitx/addonmanager.h>
#include <fcitx/inputcontext.h>
#include <fcitx/inputcontextproperty.h>
#include <fcitx/inputmethodengine.h>
#include <fcitx-utils/event.h>
#include <fcitx/instance.h>
#include <memory>
#include <string>
#include <unordered_map>

class OguraEngine;

/// What an input of an app shows. The server holds the rest
class OguraState : public fcitx::InputContextProperty {
public:
    OguraState(OguraEngine *engine, fcitx::InputContext *context);
    ~OguraState() override;

    /// Puts the reply's text into the app and shows its view
    void apply(const nlohmann::json &reply, bool commits = true);
    /// Puts what is shown into the app as it is, for when the server is gone
    void commitShown();
    void clear();

    const std::string &id() const { return id_; }
    const std::string &mode() const { return mode_; }
    /// The server knows this input
    bool known = false;

private:
    void show(const nlohmann::json &view);

    OguraEngine *engine_;
    fcitx::InputContext *context_;
    std::string id_;
    std::string shown_;
    std::string mode_ = "japanese";
};

/// Ogura in fcitx5. It decides nothing about the input: each key goes to ogura-server, which answers what to put into the
/// app and what to show, and sends what changes later (the conversion made in the background).
class OguraEngine : public fcitx::InputMethodEngineV2 {
public:
    explicit OguraEngine(fcitx::Instance *instance);
    ~OguraEngine() override;

    void keyEvent(const fcitx::InputMethodEntry &entry, fcitx::KeyEvent &event) override;
    void activate(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    void deactivate(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    void reset(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    std::string subModeLabelImpl(const fcitx::InputMethodEntry &entry, fcitx::InputContext &context) override;

    const fcitx::Configuration *getConfig() const override { return &config_; }
    void setConfig(const fcitx::RawConfig &config) override;
    void reloadConfig() override;

    void pick(fcitx::InputContext *context, int row);

    void add(OguraState *state);
    void remove(OguraState *state);

private:
    OguraState *state(fcitx::InputContext *context) { return context->propertyFor(&factory_); }
    /// Asks the server about an input. None when it is gone
    std::optional<nlohmann::json> ask(OguraState *state, nlohmann::json message);
    /// Ends the input's composition: what is shown goes into the app
    void finish(fcitx::InputContext *context, bool byApp);

    fcitx::Instance *instance_;
    OguraConfig config_;
    std::unordered_map<std::string, OguraState *> states_;
    std::unique_ptr<fcitx::EventSource> watcher_;
    Connection connection_;
    fcitx::FactoryFor<OguraState> factory_;
};

class OguraFactory : public fcitx::AddonFactory {
    fcitx::AddonInstance *create(fcitx::AddonManager *manager) override {
        return new OguraEngine(manager->instance());
    }
};

#endif
