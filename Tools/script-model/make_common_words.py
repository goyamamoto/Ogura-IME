"""Builds common_words.tsv for Ogura/Resources/ScriptModel: common English words, where a word typed with a capital may
end before Japanese (Go側: Go is common and Gogawa is unknown; see KnownCapitalWords.commonWordEnds).

Taken: the words of lexicon.tsv of ASCII letters, two or more, whose English frequency in wordfreq is Zipf 4.5 or more,
lower-cased, without the function words of function_words.txt (written by hand: a word such as "is" or "the" is no word
a name ends at). wordfreq (Robyn Speer, https://github.com/rspeer/wordfreq) 3.1.1; its data is CC BY-SA 4.0, and so is
the list made here.

Usage: python3 -I make_common_words.py <lexicon.tsv> <function_words.txt> <common_words.tsv to write>
"""
import sys

from wordfreq import zipf_frequency

lexicon_path, function_words_path, out_path = sys.argv[1:4]
MIN_ZIPF = 4.5

function_words = set(open(function_words_path, encoding='utf-8').read().split())
words = set()
for line in open(lexicon_path, encoding='utf-8'):
    word = line.split('\t', 1)[0]
    if word.isascii() and word.isalpha() and len(word) >= 2 and zipf_frequency(word.lower(), 'en') >= MIN_ZIPF:
        words.add(word.lower())
with open(out_path, 'w', encoding='utf-8') as out:
    out.write(''.join(word + '\n' for word in sorted(words - function_words)))
