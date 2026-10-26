# 開発

Ubuntu 26.04（GNOME、arm64）の仮想マシンで開発しています。Mac では Lima を使い、このリポジトリの作業ツリーだけを仮想マシンから見えるようにしています。以下のパスは、リポジトリの `Linux` フォルダから見たものです。

## 置き場所

| 場所 | 内容 |
| --- | --- |
| `server` | 変換サーバと、試すためのコマンド `ogura-cli`（Swift） |
| `common` | 入力メソッドとサーバの接続（C++） |
| `ibus`、`fcitx5` | 入力メソッド（C++） |
| `../Core` | 打鍵の処理と変換の中核。Mac 版と同じもの |
| `converter/AzooKeyKanaKanjiConverter` | 変換エンジンの作業ツリー。変換エンジンを直して試すときだけ置く（あればそちらを使う）。リポジトリには入れない |
| `resources` | モデルと辞書。大きなものはリポジトリに入れない |
| `tools` | ビルド、計測、資料を作る道具 |
| `packaging` | deb パッケージ |

## ビルド

```sh
tools/vm/provision.sh                # 仮想マシンの用意（一度だけ）
tools/build_llama.sh ~/ogura         # llama.cpp（azooKey 版 b4846）
tools/vm/build_server.sh             # サーバと ogura-cli
cmake -S ibus -B ~/ogura/ibus-build -G Ninja && cmake --build ~/ogura/ibus-build
cmake -S fcitx5 -B ~/ogura/fcitx5-build -G Ninja && cmake --build ~/ogura/fcitx5-build
```

配布するパッケージは、ビルドしたフォルダの名前がプログラムに残るので、ホームの外で作ります（ホームの名前が残っていると `build_deb.sh` が止まります）。

```sh
tools/build_llama.sh /var/tmp/ogura-build
OGURA_WORK=/var/tmp/ogura-build packaging/build_deb.sh /var/tmp/ogura-build/stage /var/tmp/ogura-build/packages
packaging/build_models_deb.sh /var/tmp/ogura-build/stage-models /var/tmp/ogura-build/packages
```

llama.cpp は azooKey 版の決まった版を使います。通常の llama.cpp は genmai と zenz の語彙を読めません。

公開するパッケージは、GitHub の上で作ります（`../.github/workflows/release.yml`）。Ubuntu 26.04 のコンテナの中で上と同じ手順を arm64 と amd64 のそれぞれで動かし、できたパッケージを新しいコンテナに入れて、ファイルの検査と 1 文の変換まで確かめます。モデルのパッケージは、リリース `linux-models-1` に置いたモデルから `tools/models/prepare_models.sh` で作ります。

## 試験

| コマンド | 内容 |
| --- | --- |
| `tools/vm/test_server.sh` | サーバの単体試験（通信の禁止、ソケットの権限、設定、ユーザ辞書、キーの読み替え、入力メソッドが離れたあとに終わること） |
| `tools/vm/test_ibus.sh` | IBus のデーモンを立て、アプリとして打つ |
| `tools/vm/test_addon.sh` | fcitx5 の試験用の入力欄に打つ |
| `tools/vm/desktop/run.sh <打つもの>...` | 画面のない GNOME を立て、GTK の入力欄に打って画面を写す |

どの試験も、自分専用のフォルダでサーバを動かします。試験の途中や終わりに止めるのは、そのフォルダのソケットで待ち受けているサーバだけです（`tools/vm/stop_own_server.py`。ソケットの相手のプロセスを OS に尋ねて決めます）。同じ仮想マシンのデスクトップや、ほかの試験のサーバは止めません。

Core の試験は `../Core` にあり、Linux でも動きます（macOS の綴り検査などに頼るものは飛ばします）。

## 試用

Mac の画面で試すための仮想マシンは、配布するパッケージから作ります。開発用の仮想マシンとは別で、新しい Ubuntu にデスクトップとパッケージだけを入れます。

```sh
tools/vm/trial/create.sh ogura-desktop <パッケージと SHA256SUMS を置いたフォルダ>   # 一度だけ
limactl start ogura-desktop    # ウィンドウが開き、ログインした状態になる
limactl stop ogura-desktop
```

入力ソースは Ogura と英語（US）で、画面右上のメニューか、Super（Mac の ⌘）+ Space で切り替えます。⌘ + Space で Mac の Spotlight が開くときは、メニューを使ってください。

## x86_64

Mac では、x86_64 のパッケージをコンテナ（Rosetta）で作り、確かめます。速さは分かりません。

| コマンド | 内容 |
| --- | --- |
| `tools/x86/build.sh` | x86_64 の Ubuntu のコンテナの中で、パッケージを作る |
| `tools/x86/check_conversions.sh` | 新しいコンテナに入れて打ち、変換を確かめる。Rosetta には seccomp がなく、サーバは起動を断るので、その呼び出しだけを差し替える |
| `tools/x86/check_network.sh` | QEMU でまるごと模した PC で、動いているサーバの中から通信を試す（32 ビットと x32 のシステムコールも） |

同じ 298 文の確定文は、297 文が arm64 と同じです（途中の表示まで同じなのは 282 文）。

## モデル

配布する 2 つのモデルは、作者が公開しているものから Q8_0 で作ります。

```sh
PYTHON=<tools/models/requirements.txt を入れた Python> tools/models/make_models.sh <元のファイルを置くフォルダ> <出力先>
```

こうして作った 2 つのモデルと、下の手順で書き出した読みの判定機（`judge.onnx`）を、リリース `linux-models-1` に置いています。パッケージに入れるフォルダは `tools/models/prepare_models.sh` が作ります。リリースの 3 つのファイルを取ってきて SHA-256 を確かめ、リポジトリにある判定機のトークナイザと説明、ScriptModel、語の切れ目の表、補助辞書を足します。補助辞書は Mac 版と同じもので、先に `../Tools/build_supplement_dictionary.sh` で作っておきます。

```sh
tools/models/prepare_models.sh <リリースのファイルを置くフォルダ> build/models
```

| モデル | 元にするもの |
| --- | --- |
| genmai | 作者の genmai-310M v1.0.0（単精度の重み） |
| zenz-v3.2-small | 作者の GGUF（Q5_K_M。作者が公開しているのはこれだけ） |

Q8_0 にするのは、CPU での掛け算が速く、しかも元の重みに近いためです。genmai の 1 文のスコアが、作者の重みを丸めずに計算した値からどれだけずれるか（対数確率、AJIMEE-Bench の 200 文の平均）は次のとおりです。

| 重み | 計算 | 作者の重みからのずれ |
| --- | --- | --- |
| 作者の重みから作った Q8_0（**配布するもの**） | CPU | 0.032 |
| 作者の重みから作った Q8_0 | Mac の GPU | 0.020 |
| Q5_K_M（Mac 版） | Mac の GPU | 0.082 |
| Q5_K_M | CPU | 0.102 |
| Q5_K_M から書き直した Q8_0 | CPU | 0.089 |

Mac 版は genmai の Q5_K_M を使うので、その重みの丸めのぶん、配布する Q8_0 とは結果が少し違います。評価に使った 6,397 文の確定文は次のとおりです。

| | 正解 | Mac 版と違う文 | 正解から誤りになった文 | 誤りから正解になった文 |
| --- | --- | --- | --- | --- |
| Mac 版 | 3,454 | – | – | – |
| Linux 版、Mac 版の重みを単精度に展開したもの（丸めなし） | 3,453 | 1 | 1 | 0 |
| Linux 版、Mac 版の重みから書き直した Q8_0 | 3,451 | 102 | 23 | 20 |
| **Linux 版、作者の重みから作った Q8_0（配布するもの）** | 3,458 | 290 | 64 | 68 |

- 重みを丸めなければ、Linux 版の結果は 6,396 文で Mac 版と一致します。違う 1 文は、モデルが 2 つの書き方をほぼ同じ確率に見ている文です。
- 正解数の差は、どれも偶然の範囲です（符号検定の p 値は 0.6 以上）。
- 英字の地名に続く「市」が「し」になることがあります（私はOsaka市に行きます → 私はOsakaしに行きます）。モデルの判断がほぼ五分五分の文で、作者の重みを丸めずに使っても同じように起きます。zenz-v3.2-small は「市」を推しますが、第二意見として採るしきい値には届きません。評価に使っていない 40 の地名で作った 420 文では、正解は次のとおりです（市 240 文、駅・県 80 文、動詞の「し」100 文）。市では、Mac 版の重みから変わった 11 文がすべて悪いほうで（符号検定の p 値は 0.001）、うち 8 文は「私は…市に行きます」の形の 40 文にあります（この形は、Osaka の文の失敗に合わせて選んだもの）。

| | 市 | 駅・県 | 動詞の「し」 |
| --- | --- | --- | --- |
| Mac 版の重み（丸めなし） | 201 | 74 | 99 |
| 作者の重みから作った Q8_0（配布するもの） | 190 | 73 | 99 |
| 作者の重み（丸めなし） | 191 | 73 | 99 |

Q5_K_M のまま CPU で動かすと、Mac の GPU とのずれは 0.065 になります。重みではなく、掛ける相手の値の丸めが原因です。CPU は掛ける相手の値も 8 ビットに丸め、目盛りは Q5_K_M では 256 個に 1 つ、Q8_0 では 32 個に 1 つです。重みを単精度にして掛ける相手だけを丸めると、Mac の CPU で、256 個に 1 つの目盛りでは 0.066（Q5_K_M の実測は 0.063）、32 個に 1 つでは 0.026 になります。

genmai は注意機構の値が半精度の範囲を超えるため、K/V キャッシュを単精度にしないと、エラーなしに誤った変換になります。変換エンジンは、CPU 専用のビルドと、Apple 以外のシステムでそうします。

GPU（Vulkan）は、既定では使いません（`OGURA_GPU=1` で使います）。Vulkan の半精度の計算でも同じ桁あふれが起き、長い文で値が壊れるので、サーバは `GGML_VK_DISABLE_F16` で半精度を止めます。実際の GPU（NVIDIA の GeForce RTX、x86_64）では、941 文のうち 925 文の確定文が CPU と同じで、違う 16 文は 1〜6 文字の違いでした。ただし 1 打鍵の時間は CPU とほぼ変わらなかったので、既定は CPU のままです。

読みの判定機は、Mac 版の Core ML と同じ重みから `tools/reading-judge` で ONNX に書き出したものです（`export_onnx_capital.py` のあと `halve_weights.py`）。出力は二つで、`score` は今までの比較に、`score_alone`（大文字一文字の頭）は大文字一文字か名前かを文脈で選ぶ比較に使います（Mac 版の `Ogura/Resources/ReadingJudge/README.md` を参照）。大文字一文字の頭は、それだけで一つのモデルです。Mac 版では別のファイル（`capital.mlmodelc`）で、Linux 版では同じ `judge.onnx` のもう一つの出力です。Mac 版の Core ML との差は、2,726 組の読みで平均 0.03 で、どちらの出力も読みの順位は 2,725 組で同じです（`compare_heads.py`）。`export_onnx_heads.py` は、この頭が判定機の上の 3 層だった以前の版の書き出しです。`first_head_only.py` は `score` だけのモデルを作ります。サーバは `score_alone` のないモデルでは、この比較をしません

## 速さ

`tools/vm/time_keys.sh` が、打鍵ごとに変換を待たせて時間を測ります。ほかに何も動いていないときに測らないと、スレッドどうしの待ち合わせで値が何倍にもなります。

1 打鍵あたりの平均は次のとおりです（Apple シリコンの Mac の上の、Ubuntu 26.04 arm64 の仮想マシン。`tools/vm/time_models.sh` で交互に 3 回ずつ）。

| モデル | 短い文 | 長い文 |
| --- | --- | --- |
| 作者の重みから作った Q8_0（配布するもの） | 35 ms | 31 ms |
| Mac 版の重みから書き直した Q8_0 | 34 ms | 30 ms |
| Q5_K_M | 50 ms | 49 ms |
| 丸めなし | 64 ms | 55 ms |

読み込んだ直後の 1 打鍵目は、Q8_0 で約 300 ms、丸めなしで約 490 ms です。

サーバは、速いコアを 1 つ残して最大 6 スレッドでモデルを動かし、使うプロセッサもその数＋1 個に限ります。コアのないスレッドが 1 本あるだけで、ほかのスレッドもそれを待つためです。
