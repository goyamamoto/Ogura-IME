"""The dictionary entries whose part-of-speech ids differ at the two ends (phrases: はいい, に行き), one a line:
word, reading, left id, right id, value. Ogura cuts these into words (SegmentsManager.firstClause).

    python3 phrase_entries.py <Dictionary folder>... > phrases.tsv
"""
import glob
import struct
import sys

seen = set()
for folder in sys.argv[1:]:
    for path in sorted(glob.glob(glob.escape(folder) + "/louds/*.loudstxt3") + glob.glob(glob.escape(folder) + "/*.loudstxt3")):
        data = open(path, "rb").read()
        nodes = struct.unpack_from("<H", data, 0)[0]
        starts = list(struct.unpack_from(f"<{nodes}I", data, 2)) + [len(data)]
        for start, end in zip(starts, starts[1:]):
            block = data[start:end]
            if len(block) < 2:
                continue
            count = struct.unpack_from("<H", block, 0)[0]
            offset = 2 + count * 10
            fields = block[offset:].decode("utf-8").split("\t")
            if count == 0 or not fields[0]:
                continue
            ruby = fields[0]
            for index in range(count):
                lcid, rcid, _, value = struct.unpack_from("<HHHf", block, 2 + index * 10)
                word = fields[1 + index] if 1 + index < len(fields) and fields[1 + index] else ruby
                if lcid != rcid and (word, ruby) not in seen:
                    seen.add((word, ruby))
                    print(f"{word}\t{ruby}\t{lcid}\t{rcid}\t{value:.2f}")
