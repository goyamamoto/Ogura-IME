"""Builds capital_names.tsv for Ogura/Resources/ScriptModel: place names the identifier knows only when typed starting
with a capital (see ScriptLexicon), from GeoNames (CC BY 4.0, https://www.geonames.org).

Without them a name like Florida, unknown to the lexicon, ends where a known word ends (Florid) and its last letters go
to the kana after it (Florid兄旅行 for Floridaniryokou). Known only with a capital, a name typed in lower case reads as
before: kennya is けんや whatever names there are, and a capital marks letters.

Taken: the countries, the states and provinces of the US, Canada and Australia, and the cities of at least 500,000
people, by their ASCII name, single words of 4 letters or more, lower-cased, that the lexicon does not know. Japanese
cities are left out: they are Japanese typed in romaji.

Fetch the three files from https://download.geonames.org/export/dump/ into <geonames dir> (countryInfo.txt,
admin1CodesASCII.txt, cities15000.zip unzipped to cities15000.txt); GeoNames changes them daily, so keep the copy used.

Usage: python3 -I build_capital_names.py <geonames dir> <lexicon.tsv> <capital_names.tsv to write>
"""
import re
import sys

geonames, lexicon_path, out_path = sys.argv[1:4]
MIN_POPULATION = 500_000
STATES_OF = ('US', 'CA', 'AU')

known = {line.split('\t', 1)[0] for line in open(lexicon_path, encoding='utf-8')}
names = set()
for line in open(f'{geonames}/countryInfo.txt', encoding='utf-8'):
    if not line.startswith('#'):
        names.add(line.split('\t')[4])
for line in open(f'{geonames}/admin1CodesASCII.txt', encoding='utf-8'):
    code, _, ascii_name, _ = line.rstrip('\n').split('\t')
    if code.split('.')[0] in STATES_OF:
        names.add(ascii_name)
for line in open(f'{geonames}/cities15000.txt', encoding='utf-8'):
    fields = line.split('\t')
    # ascii name (2), country code (8), population (14)
    if int(fields[14] or 0) >= MIN_POPULATION and fields[8] != 'JP':
        names.add(fields[2])

words = sorted({name.lower() for name in names} - known)
words = [word for word in words if re.fullmatch('[a-z]{4,}', word)]
with open(out_path, 'w', encoding='utf-8') as out:
    for word in words:
        out.write(f'{word}\t{word}\n')
print(f'{out_path}: {len(words)} names')
