---
license: apache-2.0
base_model: hotchpotch/japanese-reranker-xsmall-v2
language: ja
---
# Reading judge for Ogura

`model.mlmodelc` in this folder is a small encoder that scores readings of typed keys: how likely the reading the user
meant is against the other readings of the same keys (tokenをおくって against とけんをおくって, みねにのぼる against
mineにのぼる). Ogura's naturalness checks for Latin words use it together with Zenzai (see `docs/latin-identification.md`).
`capital.mlmodelc` is its capital head, a second model with the same inputs (see Training). `whole.mlmodelc`, a third
model with the same inputs, scores whole readings for the choice among them (see Training). All three run with Core ML
on the Neural Engine. `tokenizer.json`, `tokenizer_config.json` and `special_tokens_map.json` are the tokenizer of the
model they were trained from.

## Lineage

| Model | Author | License | Relation |
| --- | --- | --- | --- |
| [sbintuitions/modernbert-ja-30m](https://huggingface.co/sbintuitions/modernbert-ja-30m) | SB Intuitions | MIT | Japanese ModernBERT, the base of the two below |
| [cl-nagoya/ruri-v3-pt-30m](https://huggingface.co/cl-nagoya/ruri-v3-pt-30m) | CL Research Group in Nagoya, Japan | Apache License 2.0 | Pre-trained from modernbert-ja-30m |
| [hotchpotch/japanese-reranker-xsmall-v2](https://huggingface.co/hotchpotch/japanese-reranker-xsmall-v2) | hotchpotch | MIT | Reranker (36.8M parameters) fine-tuned from ruri-v3-pt-30m |
| This model | Ogura (Go Yamamoto) | GNU General Public License v3.0 | japanese-reranker-xsmall-v2 fine-tuned on pairs of readings |

## Training

- Pairs of a right reading and a wrong reading of the same keys; the input is the reading alone (hiragana, Latin words as
  typed), at most 64 tokens. Loss `softplus(-(s_right - s_wrong))`, 2 epochs, learning rate 3e-5.
- The pairs come from the sentences used to train Ogura's Latin identification layer (Mozc-dictionary sentences and
  sentences written by a language model run locally; see `docs/latin-identification.md`), with words chosen by English
  word frequency and the readings of common nouns in the Mozc dictionary.
- A second round teaches a capital on its own before a Japanese noun (Aらんをみてください against Arannをみてください,
  for A欄を見てください) while names typed from a capital stay in letters (Alanさんです against Aらんさんです). The weights
  of the first round are frozen. A copy of the top three layers, the final norm and the head is trained on these pairs
  (loss `softplus(-(s_right - s_wrong - 4))` on the copy's scores, 3 passes, learning rate 2e-5), and held near the frozen
  model's scores on the readings of the first round's pairs and on names read as their first letters and kana (Shiへじ
  for Shihezi).
  The model's score is the frozen model's score `s` plus the part of the copy's difference `r = s_copy - s` beyond 2:
  `s + (r - clamp(r, -2, 2))`. A reading whose two scores are within 2 of each other keeps the frozen model's score
  exactly.
- A third part, the capital head, gives a second score (`score_alone`) for the readings the naturalness checks
  compare only because of it: a capital on its own the identification model finds unlikely (A型 for Agata in
  血液型はAgataです) and a capital on its own read on as a name (Itoさん for I都さん). The checks also ask it where
  the first score keeps a word that could be a capital on its own (O型 for the second Ogata in
  Ogataさんの血液型はOgataです). It is a model of its own:
  japanese-reranker-xsmall-v2 fine-tuned whole on pairs of readings with a capital (loss
  `softplus(-(s_right - s_wrong))`, 3 passes, learning rate 2e-5, at most 64 tokens). Its pairs: the second round's
  and the first round's pairs with a capital on its own or a run of capitals before kana, then sentences with names
  that are also a capital and a noun (Agata: A型, Atou: A棟, Itou: I棟), with names and places inside a sentence, with
  a name and its label together (Agataさんの血液型はA型です), with a label and no name (A局の番組), with a place and its
  kind (Ebetsu市), and with a word in capitals before a surname (KEN石川). Which reading each such sentence means was
  decided by reading it (reviewers; a sentence that does not tell was left out), not by its words. Sentences on which
  models trained from different random seeds decided differently were read the same way and added, in three rounds.
  The score is multiplied by a constant, so that its differences are as large as those the checks' margins were set
  with.
- A third model, for the choice among whole readings (see `docs/latin-identification.md`): the readings the
  identification layer proposes for the same typed keys are scored together by the layer, Zenzai, this model and the
  capital head, and the one meant has to come out first. The model is taught with that same question: a softmax over
  the readings proposed for the same keys, on their weighted sum with the other scores fixed. It starts from the judge's
  first score (japanese-reranker-xsmall-v2 trained as above) and goes on training. Its sentences have numbers after kana
  (案2), English words in Japanese sentences, capitals, place and product names before a noun of one kanji (Mac機) and
  Japanese words typed in romaji; a sentence still being typed is a reading that ends in "…". Its weights are the mean
  of six runs that saw the sentences in different orders.
- The weights were exported to Core ML, a model each: `model.mlmodelc` gives `score` (the first two rounds),
  `capital.mlmodelc` gives `score_alone` (the capital head) and `whole.mlmodelc` gives `score` (the third model).

## Licenses and notices

The weights of this model are part of Ogura and licensed under the GNU General Public License v3.0, Copyright Go
Yamamoto; its text is `LICENSE` at the top of the repository and `Licenses/LICENSE-ogura.txt` in the app. They derive from
the three models above, whose license notices are reproduced here, with the Apache License 2.0 of ruri-v3-pt-30m in
`LICENSE-apache-2.0.txt` in this folder; whoever redistributes this model keeps the notices and the license texts.

- modernbert-ja-30m: MIT License, Copyright (c) 2025 SB Intuitions.
- ruri-v3-pt-30m: Apache License, Version 2.0, CL Research Group in Nagoya, Japan. Changes in Ogura's model: fine-tuning
  on reading pairs and export to Core ML.
- japanese-reranker-xsmall-v2: MIT License (as its model card states), hotchpotch.
