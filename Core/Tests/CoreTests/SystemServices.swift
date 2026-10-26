/// Whether the system has the spell checker the rules of the identification layer ask (NSSpellChecker). The learned
/// identification layer, the default, asks none
#if canImport(AppKit)
let systemHasSpellChecker = true
#else
let systemHasSpellChecker = false
#endif
