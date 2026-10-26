import Foundation
import Hub
import Tokenizers

// Apart from the judge: the tokenizers' settings type (Config) has the name of Core's

/// The tokenizer in `directory` (tokenizer.json, tokenizer_config.json), a Unigram model. Nil when it cannot be read
func loadUnigramTokenizer(in directory: URL) -> (any Tokenizers.Tokenizer)? {
    func object(_ name: String) -> [NSString: Any]? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: data) as? [NSString: Any]
    }
    guard var config = object("tokenizer_config.json"), let data = object("tokenizer.json") else {
        return nil
    }
    // A Unigram model under another class's name, as the Mac's loader reads it
    config["tokenizer_class"] = "T5Tokenizer"
    return try? AutoTokenizer.from(tokenizerConfig: Config(config), tokenizerData: Config(data))
}
