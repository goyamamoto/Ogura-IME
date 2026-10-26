#ifndef OGURA_CONFIG_H
#define OGURA_CONFIG_H

#include <fcitx-config/configuration.h>
#include <fcitx-config/enum.h>
#include <fcitx-config/option.h>
#include <fcitx-utils/i18n.h>
#include <nlohmann/json.hpp>

enum class KeyStyle { MSIME, MacOS };
FCITX_CONFIG_ENUM_NAME_WITH_I18N(KeyStyle, N_("MS-IME"), N_("macOS"));
enum class PunctuationStyle { Japanese, CommaKuten, ToutenPeriod, Western };
FCITX_CONFIG_ENUM_NAME_WITH_I18N(PunctuationStyle, N_("Japanese comma and full stop"), N_("Comma and Japanese full stop"), N_("Japanese comma and period"),
                                 N_("Comma and period"));
enum class LearningKind { InputAndOutput, OnlyOutput, Nothing };
FCITX_CONFIG_ENUM_NAME_WITH_I18N(LearningKind, N_("Learn"), N_("Learn nothing new"), N_("Do not use what was learned"));
enum class ConversionModel { Genmai, Zenz };
FCITX_CONFIG_ENUM_NAME_WITH_I18N(ConversionModel, N_("genmai (more accurate)"), N_("zenz-v3.2-small (faster)"));

FCITX_CONFIGURATION(
    OguraConfig,
    fcitx::Option<bool> liveConversion{this, "LiveConversion", _("Convert while typing (live conversion)"), true};
    fcitx::OptionWithAnnotation<KeyStyle, KeyStyleI18NAnnotation> keys{this, "Keys", _("Key bindings"), KeyStyle::MSIME};
    fcitx::Option<bool> halfWidthSpace{this, "HalfWidthSpace", _("Type half-width spaces"), true};
    fcitx::Option<bool> halfWidthSymbols{this, "HalfWidthSymbols", _("Type half-width symbols"), true};
    fcitx::OptionWithAnnotation<PunctuationStyle, PunctuationStyleI18NAnnotation> punctuation{this, "Punctuation", _("Punctuation"), PunctuationStyle::Japanese};
    fcitx::OptionWithAnnotation<LearningKind, LearningKindI18NAnnotation> learning{this, "Learning", _("Learning"), LearningKind::InputAndOutput};
    fcitx::OptionWithAnnotation<ConversionModel, ConversionModelI18NAnnotation> model{this, "Model", _("Conversion model"), ConversionModel::Genmai};);

/// The settings as the server takes them (its Protocol.swift)
inline nlohmann::json settingsMessage(const OguraConfig &config) {
    const char *keys[] = {"msIME", "macOS"};
    const char *punctuation[] = {"japanese", "commaKuten", "toutenPeriod", "western"};
    const char *learning[] = {"inputAndOutput", "onlyOutput", "nothing"};
    const char *model[] = {"genmai", "zenz"};
    return {{"kind", "settings"},
            {"settings",
             {{"liveConversion", *config.liveConversion},
              {"keys", keys[static_cast<int>(*config.keys)]},
              {"halfWidthSpace", *config.halfWidthSpace},
              {"halfWidthSymbols", *config.halfWidthSymbols},
              {"punctuation", punctuation[static_cast<int>(*config.punctuation)]},
              {"learning", learning[static_cast<int>(*config.learning)]},
              {"model", model[static_cast<int>(*config.model)]}}}};
}

#endif
