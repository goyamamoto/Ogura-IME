# The word lists of the script model

Two of the lists in `Ogura/Resources/ScriptModel` are made from data with a stated licence, by the tools here:

- `capital_names.tsv`: `build_capital_names.py`, from GeoNames (CC BY 4.0). GeoNames changes its files daily, so a list
  made again may differ a little from the one in the tree.
- `common_words.tsv`: `make_common_words.py` with `function_words.txt`, from wordfreq 3.1.1 (its data CC BY-SA 4.0). Made
  again from the `lexicon.tsv` of the tree, it is the same file.

The other files there (the word list `lexicon.tsv`, the letter statistics `latin.tsv` and `romaji.tsv`, and the models
`tagger.bin` and `neural.bin`) were made from many public texts together, and their sources are not kept apart; see
`Ogura/Resources/Licenses/NOTICE.md`.
