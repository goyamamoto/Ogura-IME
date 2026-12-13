import Core

extension Settings {
    /// Makes them Core's, for this process only: the front end keeps them
    public func apply() {
        Config.storage.keepsChanges = false
        if let liveConversion {
            Config.LiveConversion().value = liveConversion
        }
        if let halfWidthSpace {
            Config.TypeHalfSpace().value = halfWidthSpace
        }
        if let halfWidthSymbols {
            Config.TypeHalfWidthSymbols().value = halfWidthSymbols
        }
        switch self.keys {
        case .msIME: Config.KeyBindingStyle().value = .msIME
        case .macOS: Config.KeyBindingStyle().value = .macOS
        case nil: break
        }
        switch self.punctuation {
        case .japanese: Config.PunctuationStyle().value = .kutenAndToten
        case .commaKuten: Config.PunctuationStyle().value = .kutenAndComma
        case .toutenPeriod: Config.PunctuationStyle().value = .periodAndToten
        case .western: Config.PunctuationStyle().value = .periodAndComma
        case nil: break
        }
        switch self.learning {
        case .inputAndOutput: Config.Learning().value = .inputAndOutput
        case .onlyOutput: Config.Learning().value = .onlyOutput
        case .nothing: Config.Learning().value = .nothing
        case nil: break
        }
        switch self.model {
        case .genmai: Config.ZenzaiModel().value = .genmai
        case .zenz: Config.ZenzaiModel().value = .zenz
        case nil: break
        }
    }

    /// What Linux has otherwise than Core's defaults, when the settings say nothing
    static func applyLinuxDefaults() {
        Config.storage.keepsChanges = false
        #if os(Windows)
        // Windows' convention, as Microsoft IME types it (measured): the key that makes U+005C (¥ of a Japanese keyboard,
        // ろ, \ of an English one) is ￥ while Japanese is typed with full-width symbols and a backslash in Latin letters
        // and with half-width symbols. TypeBackSlash keeps Core's default (off): a user who sets it gets the backslash
        // everywhere
        if Config.object(forKey: Config.YenSignInJapaneseOnly.key) == nil {
            Config.YenSignInJapaneseOnly().value = true
        }
        #else
        // Linux: a keyboard's backslash key is a backslash in every mode (the Mac's Japanese keyboard has ¥ there).
        // X11's and Mozc's conventions for it are a separate question
        if Config.object(forKey: Config.TypeBackSlash.key) == nil {
            Config.TypeBackSlash().value = true
        }
        #endif
    }
}
