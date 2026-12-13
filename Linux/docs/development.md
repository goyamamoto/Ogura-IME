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

公開するパッケージは、GitHub の上で作ります（`../.github/workflows/release.yml`）。Ubuntu 26.04 のコンテナの中で上と同じ手順を arm64 と amd64 のそれぞれで動かし、できたパッケージを新しいコンテナに入れて、ファイルの検査と 1 文の変換まで確かめます。モデルのパッケージは、リリース `linux-models-2` に置いたモデルから `tools/models/prepare_models.sh` で作ります。

## 試験

| コマンド | 内容 |
| --- | --- |
| `tools/vm/test_server.sh` | サーバの単体試験（通信の禁止、ソケットの権限、設定、ユーザ辞書、キーの読み替え、入力メソッドが離れたあとに終わること） |
| `tools/vm/test_ibus.sh` | IBus のデーモンを立て、アプリとして打つ。最後に、IBus の標準の候補ウィンドウ（`ibus-ui-gtk3`）を試験用の Xvfb の上で動かし、縦書きの欄では列の左に、横書きの欄ではカーソルの下に出ることを確かめる |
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

## Windows

変換サーバ（`server`）は Windows 11 の ARM64 でもビルドできます。コードは Linux と同じもので、Linux にしかない部分（Unix ソケット、seccomp、プロセッサの選び方、データの場所）にだけ Windows の版があります。入力メソッドの側（テキスト サービス `ogura_tsf.dll` と設定ウィンドウ）、インストーラ、x64 版の作り方、パッケージ、試験は `../Windows` にあります（[Windows/docs/development.md](../../Windows/docs/development.md)）。下の手順は、そこの `tools/build-server.ps1` がまとめて行います。

用意するもの:

- Swift 6.4.3（Windows ARM64 版）と Visual Studio 2022 Build Tools（`VC.Tools.ARM64`、`Windows11SDK.22621`）
- ONNX Runtime 1.23.2: Microsoft の GitHub のリリースにある `onnxruntime-win-arm64-1.23.2.zip`（sha256 `1cfe88b6435df3b5fb0e9f6bd7d6f5df1e887b6174de7f6e2a47bab956f3f168`）を展開したフォルダを、`OGURA_ORT_DIR` で指定します
- Zenzai を入れるときは、azooKey の llama.cpp b4846 の `llama-b4846-bin-win-llvm-arm64.zip` を展開したフォルダを、`OGURA_LLAMA_DIR` で指定します（同じリリースの `win-msvc-arm64` は中身が x64 で、使えません）

```bat
set OGURA_ORT_DIR=C:\ogura\onnxruntime-win-arm64-1.23.2
swift build
swift test
set OGURA_ZENZAI=1
set OGURA_LLAMA_DIR=C:\ogura\llama-b4846-llvm-arm64
swift build -c release --scratch-path .build-zenzai
```

- DLL は、できたプログラムと同じフォルダ（`.build\out\Products\<Debug か Release>-windows-aarch64`）に置きます。`onnxruntime.dll` と、Zenzai を入れたときは `llama.dll`、`ggml.dll`、`ggml-base.dll`、`ggml-cpu.dll` です。`onnxruntime.dll` を置かないと、Windows の `System32` にある別の版が読み込まれます。
- サーバは `\\.\pipe\ogura-engine-<ユーザーの SID>` で待ち受けます。開けるのは同じユーザーとシステムだけで、つないできたプロセスのユーザーも確かめます。別の名前は `--pipe <名前>` か `OGURA_PIPE` で指定します（入力メソッドの DLL も `OGURA_PIPE` を読みます）。
- 2 つめのサーバは、パイプの最初のインスタンスを作れないので、何もせずに終わります。
- ふだんは入力メソッドの DLL が、パイプがないときにサーバを起動します。そのサーバにはコンソールがなく、標準出力も標準エラーもありません。サーバはそのとき、両方を `NUL` に向けます（Foundation の `FileHandle` は、ない標準エラーに書くと落ちるため）。コンソールやファイルが渡されたときは、そのまま書きます。
- モデルと辞書は `OGURA_RESOURCES` か、プログラムの隣の `resources` から読みます。

| 場所 | 内容 |
| --- | --- |
| `%LOCALAPPDATA%\Ogura\memory` | 学習データ |
| `%APPDATA%\Ogura\settings.json` | 設定 |
| `%APPDATA%\Ogura\dictionary.tsv` | ユーザ辞書 |

アプリが伝える前後の文の改行（`\r\n`、`\r`）は、サーバが `\n` にしてから Core に渡します。

ネットワーク: Windows には Linux の seccomp に当たる、プロセスが自分の呼び出しを絞る仕組みがないので、サーバは自分では通信を断ちません。代わりに、インストール（`../Windows/installer/install.ps1`）が Windows Defender ファイアウォールの規則「Ogura conversion server」を送信と受信に 1 つずつ作り、入れた `ogura-server.exe` の通信をすべて止めます（外すと消えます）。サーバは起動するときに、そのことを標準エラーに書きます。規則が効くのは入れたサーバだけで、ビルドしたフォルダから動かすサーバや `ogura-cli` には効きません。

まだないもの:

- **ストア アプリと整合性レベルの低いアプリ**: パイプを開けません。パイプの DACL に ALL APPLICATION PACKAGES を、パイプに低い必須ラベルを加える必要があります。
- **GPU**: 試しません。モデルはプロセッサで動きます。`--gpu`（`OGURA_GPU=1`）は受け付けますが、GPU を確かめも登録もせず、標準エラーに `typing on the processor: the GPU is not tried on Windows` の 1 行を書いて、プロセッサで変換します（`--probe` は何も読み込まずに失敗の行を書きます）。Windows 向けの GPU 版の llama.cpp は配っていないので、断ってサーバを終えるより、変換が止まらない方を選んでいます。
- **速いコアへの限定**: スレッドの数は速い種類のコアから決めますが、Linux のようにプロセスを決めたプロセッサに限ることはしません。
- **サインアウトとシャットダウン**: 学習データを書いて終わるのは、コンソールで動いているとき（Ctrl+C、ウィンドウを閉じる、サインアウト、シャットダウン）です。確かめたのは Ctrl+C だけです。入力メソッドが起動したコンソールのないサーバは、終わりの知らせを受けません（隠しウィンドウが要ります）。学習データは、確定のあと打つのが 2 秒止まったときにも書くので、失うのはその間のものです。

## モデル

配布する 2 つのモデルは、作者が公開しているものから Q8_0 で作ります。

```sh
PYTHON=<tools/models/requirements.txt を入れた Python> tools/models/make_models.sh <元のファイルを置くフォルダ> <出力先>
```

こうして作った 2 つのモデルと、下の手順で書き出した読みの判定機の 2 つのファイル（`judge.onnx` と、読み全体を選ぶための `whole.onnx`）を、リリース `linux-models-2` に置いています（`linux-models-1` は 1.1.4 までのもので、`whole.onnx` がありません。ほかの 3 つは同じファイルです）。パッケージに入れるフォルダは `tools/models/prepare_models.sh` が作ります。リリースの 4 つのファイルを取ってきて SHA-256 を確かめ、リポジトリにある判定機のトークナイザと説明、ScriptModel、語の切れ目の表、補助辞書を足します。補助辞書は Mac 版と同じもので、先に `../Tools/build_supplement_dictionary.sh` で作っておきます。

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

GPU（Vulkan）は、既定では使いません。`--gpu`（または環境変数 `OGURA_GPU=1`）を付けると、サーバは起動するときに、別のプロセス（`--probe`）で GPU を確かめます（`server/Sources/OguraEngine/Startup.swift`）。

1. 本物の GPU があるか。ソフトウェアで描く Vulkan の機器（Mesa の llvmpipe など）は使いません。
2. 固定の 3 文について、正しい書き方と誤った書き方の genmai の対数確率を、GPU と CPU で計算します。どれも有限で、差が 1.5 + 5 % の中に収まり、同じ書き方を選ぶことを確かめます。
3. 長い文をそれぞれ一度計算したあとでもう一度計算して時間を比べ、GPU が CPU の 1.5 倍より速いことを確かめます。内蔵の GPU のように速くないものは使いません。

答えは標準出力の 1 行（`ogura-probe <答え> <GPU の ms> <CPU の ms>`。答えは usable、no-real-gpu、wrong-values、slower）で返します。30 秒で終わらなければ止めて（SIGKILL）、timed-out とします。確かめの間に入力方式がサーバをもう一度起動しても、そのサーバは 1 つだけの鍵が取れないのですぐに終わります。

通れば、llama.cpp の GPU のライブラリを登録し、打鍵の変換に使う言語モデル（genmai と、第二意見の zenz-v3.2-small）を、すべての層を GPU に置いて読みます（変換エンジンの `ZenzaiGraphics.everyLayer`）。GPU の空きにモデルが収まらないときは、そのモデルを CPU に置きます。通らなければ、`--gpu` のないときと同じく CPU だけで変換します。どちらにしたかは、サーバの標準エラーに 1 行出します（`ogura-cli --gpu devices` でも分かります）。確かめのぶん、`--gpu` のサーバは起動に数秒かかります。

genmai の値は、半精度の上限 65,504 を超えます（2 層目の ffn_down が 1.2×10^5、残差が 1.36×10^5、K·Q が 3.7×10^6）。そのため、パッケージの llama.cpp の Vulkan は、半精度も、行列の専用回路（NV_cooperative_matrix2 と KHR_cooperative_matrix）も使わないように手を入れて作ります（`../Tools/patches/llama-cpp-vulkan-fp32.patch` を `tools/build_llama.sh` が当てます）。環境変数は使いません。

- NV_cooperative_matrix2 は、半精度を止めても半精度で足し込みます。
- 半精度だけを止めて KHR_cooperative_matrix を残すと、量子化した重みの掛け算に使う計算が作られず、落ちます。
- 3 つとも止めると、RTX 5060 で値はすべて有限でした。

1.1.4 の `--gpu` は、GPU を登録するだけで、モデルの層は 1 つも GPU に置いていませんでした（llama.cpp の既定）。それでも llama.cpp は、GPU を登録したプロセスでは、CPU に置いたモデルの 32 トークン以上の計算を GPU に回します。しかも `GGML_VK_DISABLE_F16` で半精度だけを止めていたので、NVIDIA の GPU では行列の専用回路が半精度で足し込み、値が壊れていたおそれがあります（RTX 5060 では、その設定でロジットがすべて NaN でした）。以前ここに書いた「941 文のうち 925 文の確定文が CPU と同じ」は、その設定での値なので、取り消します。

GPU で打鍵を変換したときの速さと確定文は、まだ実際の GPU で測っていません。仮想マシン（Mesa の lavapipe しかない）では、`--gpu` は確かめで no-real-gpu となり、CPU で変換します。

読みの判定機は、Mac 版の Core ML と同じ重みから `tools/reading-judge` で ONNX に書き出したものです（`export_onnx_capital.py` のあと `halve_weights.py`）。出力は二つで、`score` は今までの比較に、`score_alone`（大文字一文字の頭）は大文字一文字か名前かを文脈で選ぶ比較に使います（Mac 版の `Ogura/Resources/ReadingJudge/README.md` を参照）。大文字一文字の頭は、それだけで一つのモデルです。Mac 版では別のファイル（`capital.mlmodelc`）で、Linux 版では同じ `judge.onnx` のもう一つの出力です。Mac 版の Core ML との差は、2,726 組の読みで平均 0.03 で、どちらの出力も読みの順位は 2,725 組で同じです（`compare_heads.py`）。`export_onnx_heads.py` は、この頭が判定機の上の 3 層だった以前の版の書き出しです。`first_head_only.py` は `score` だけのモデルを作ります。サーバは `score_alone` のないモデルでは、この比較をしません。

1.1.5 の「読み全体からの選択」（Core の `SegmentsManager.readingClearlyBetter`）に使う読み全体のモデルは、`export_onnx_whole.py` のあと `halve_weights.py` で書き出した `whole.onnx` です。出力は `score` 一つで、Mac 版の `whole.mlmodelc` と同じ重み（半精度に丸めたもの）から作ります。Mac 版と同じく別のファイルにしたのは、ONNX Runtime が、求めた出力にかかわらずファイルの中のモデルをすべて計算するためです（`judge.onnx` に入れると、ほかの比較のたびにこのモデルも動きます。今の `judge.onnx` でも、`score` を求めるたびに大文字一文字の頭も計算しています）。Mac 版の記録にある読み 5,560 個と、それぞれの後ろに「…」をつけたもの（打っている途中の読みとして尋ねる形）の 11,120 個で、PyTorch のモデルとの差は平均 0.004、Mac 版の Core ML との差は平均 0.022（最大 0.18）、同じキーの読みのうち一番を選ぶのは 1,872 組のうち 1,871 組で Core ML と同じです（`compare_whole.py`。点の幅は −18〜18）。サーバは `whole.onnx` がなければ、読み全体からの選択をしません。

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

1.1.5 の読み全体からの選択は、打鍵のたびにいくつかの読みを Zenzai と判定機で採点するので、CPU では 1 打鍵が少し長くなります。同じ仮想マシンで 3 つの文を 3 回ずつ、`whole.onnx` のあるモデルとないモデルで交互に測ると（`ogura-cli --cpu --wait times`、1 回 156 打鍵。プロセスごとの 1 打鍵目の約 220 ms は除く）、次のとおりです。

| | 平均 | 95 パーセンタイル | 最大 | 100 ms を超える打鍵 |
| --- | --- | --- | --- | --- |
| 読み全体からの選択あり（`whole.onnx` あり、配布するもの） | 39 ms | 120 ms | 145 ms | 10.2 % |
| なし（`whole.onnx` なし） | 33 ms | 100 ms | 151 ms | 5.7 % |

サーバは、速いコアを 1 つ残して最大 6 スレッドでモデルを動かし、使うプロセッサもその数＋1 個に限ります。コアのないスレッドが 1 本あるだけで、ほかのスレッドもそれを待つためです。
