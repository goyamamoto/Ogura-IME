"""Cuts the dictionary's phrase entries into words by the dictionary itself: the likeliest run of its one-word entries
(the same part-of-speech id at both ends) that writes the phrase with its reading, starts with the phrase's left id and
ends with its right id.

    python3 cut_by_dictionary.py <cuts.tsv of compare_cutters> <Dictionary folder> [<supplement folder>] > cuts-all.tsv
    (word, reading, value, macOS's cuts, ICU's cuts, the dictionary's cuts; "-" when no run of words writes the phrase)
"""
import glob
import struct
import sys

cuts_path, dictionary, *others = sys.argv[1:]


def is_kana(text):
    return all(0x3041 <= ord(c) <= 0x309F or 0x30A0 <= ord(c) <= 0x30FF for c in text)


def joined(cuts, word):
    """SegmentsManager.splitting: the words from the first one not in kana to the last one stay together"""
    bounds = [0] + cuts + [len(word)]
    surfaces = [word[i:j] for i, j in zip(bounds, bounds[1:])]
    others_at = [i for i, s in enumerate(surfaces) if not is_kana(s)]
    if not others_at or others_at[0] == others_at[-1]:
        return cuts
    return [cut for i, cut in enumerate(cuts) if not others_at[0] <= i < others_at[-1]]


lines = [line.rstrip("\n").split("\t") for line in open(cuts_path, encoding="utf-8")]
ids = {}
words = {}     # (word, reading) -> [(id, value)]
phrase_ids = {}
for folder in [dictionary] + others:
    for path in glob.glob(glob.escape(folder) + "/louds/*.loudstxt3") + glob.glob(glob.escape(folder) + "/*.loudstxt3"):
        data = open(path, "rb").read()
        nodes = struct.unpack_from("<H", data, 0)[0]
        starts = list(struct.unpack_from(f"<{nodes}I", data, 2)) + [len(data)]
        for start, end in zip(starts, starts[1:]):
            block = data[start:end]
            if len(block) < 2:
                continue
            count = struct.unpack_from("<H", block, 0)[0]
            fields = block[2 + count * 10:].decode("utf-8").split("\t")
            if count == 0 or not fields[0]:
                continue
            ruby = fields[0]
            for index in range(count):
                lcid, rcid, _, value = struct.unpack_from("<HHHf", block, 2 + index * 10)
                word = fields[1 + index] if 1 + index < len(fields) and fields[1 + index] else ruby
                if lcid == rcid:
                    words.setdefault((word, ruby), []).append((lcid, value))
                else:
                    phrase_ids.setdefault((word, ruby), []).append((lcid, rcid, value))

connection = {}


def connect(former, latter):
    if former not in connection:
        data = open(f"{dictionary}/cb/{former}.binary", "rb").read()
        pairs = [struct.unpack_from("<if", data, i) for i in range(0, len(data), 8)]
        connection[former] = (pairs[0][1], dict(pairs[1:])) if pairs else (-25.0, {})
    default, values = connection[former]
    return values.get(latter, default)


def katakana(text):
    return "".join(chr(ord(c) + 0x60) if 0x3041 <= ord(c) <= 0x3096 else c for c in text)


by_word_start = {}


def cut(word, ruby, lcid, rcid):
    """The likeliest cuts, or None"""
    best = {}  # (word position, ruby position, id) -> (score, cuts)
    start = [(0, 0)]
    best[(0, 0, None)] = (0.0, [])
    for position in range(len(word)):
        states = [(key, value) for key, value in best.items() if key[0] == position]
        for (w, r, former), (score, cuts) in states:
            for w_end in range(w + 1, len(word) + 1):
                surface = word[w:w_end]
                if w == 0 and w_end == len(word):
                    continue
                if is_kana(surface):
                    r_ends = [r + len(surface)] if katakana(surface) == ruby[r:r + len(surface)] else []
                else:
                    r_ends = range(r + 1, len(ruby) + 1)
                for r_end in r_ends:
                    if (w_end == len(word)) != (r_end == len(ruby)):
                        continue
                    for cid, value in words.get((surface, ruby[r:r_end]), ()):
                        if w == 0 and cid != lcid or w_end == len(word) and cid != rcid:
                            continue
                        total = score + value + (connect(former, cid) if former is not None else 0.0)
                        key = (w_end, r_end, cid)
                        if key not in best or best[key][0] < total:
                            best[key] = (total, cuts + ([w_end] if w_end < len(word) else []))
    ends = [value for key, value in best.items() if key[0] == len(word) and key[1] == len(ruby)]
    return max(ends)[1] if ends else None


for word, ruby, value, mac, icu in lines:
    found = None
    for lcid, rcid, _ in sorted(phrase_ids.get((word, ruby), []), key=lambda p: -p[2]):
        found = cut(word, ruby, lcid, rcid)
        if found is not None:
            break
    text = "-" if found is None else ",".join(map(str, joined(found, word)))
    print("\t".join([word, ruby, value, mac, icu, text]))
