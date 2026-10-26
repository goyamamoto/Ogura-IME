Mac 版は、Apple Silicon の Mac と macOS 15 以降で動きます。Linux 版（試用版）は、Ubuntu 26.04 の arm64 と amd64 で動きます。

## 1.1.4 の変更

英字の見分けと文節の操作を直し、変換を毎回同じ結果に、長い文での打鍵を軽くしました。Linux 版（試用版）を加え、ライセンスを GPLv3 にしました。

- 大文字 1 文字に続く日本語を読みます（A面に、O型、A欄を）。大文字 1 文字か名前かは、文の内容で決めます（血液型はA型です、Itoさんが担当します）
- 大文字で始めて打ったときは地名として読みます（Floridaに。Florid兄 になりません）。国、アメリカ・カナダ・オーストラリアの州、人口 50 万人以上の都市が対象です（GeoNames、CC BY 4.0）
- かなの前の小文字の英単語は、英字のところで終わります（rootユーザー、idフィールド）。英字と数字の組は、かなをはさんでも英字のままです（v1とv2）
- 英字で表示した語の途中で打ったキーは英字のまま入り、カーソルより後ろの表示も変わりません
- 入力の最後の文節にも、その読みの変換が候補に並びます（「公開前に使用するべきです。」の最後の文節に「試用するべきです。」が出ます）
- → で後ろの文節へ移ったあと Shift+← / Shift+→ で文節の長さを変えても、前の文節を踏まえて変換します
- 読みの途中で、Shift+Space は半角、Ctrl+Shift+Space は全角の空白を入れます。Option+Space は、何も打っていないときに Space で入るのと同じ幅の空白を入れます（[docs/usage.md](https://github.com/goyamamoto/Ogura-IME/blob/main/docs/usage.md)）
- 。．？！で文が終わったら、すぐに丁寧な変換を始めます
- 候補から選んだ語が、次の文ですぐに使われます
- 長い文で候補を確かめ直すとき、前と同じ部分は計算し直さないので、引っかかる打鍵が減りました
- 同じキーを打てば、いつも同じ変換と同じ候補の順番になります（これまでは、起動のたびに変わることがありました）
- Linux 版（試用版）: Ubuntu 26.04（arm64、amd64）の IBus と fcitx5 で動きます。Mac と同じ変換エンジンを使い、変換のサーバーは起動したあとネットワークを使いません。英数・かなは Mac と同じで、半角/全角はひらがなと英字を切り替えます
- Ogura 独自のコードのライセンスを GPLv3 にしました（下の「ライセンス」）

## インストール（Mac）

pkg を開いてインストールします（管理者のパスワードを求められます）。pkg は Apple の Developer ID で署名していないので、初めて開くときに macOS が止めます。「システム設定」>「プライバシーとセキュリティ」の一番下に出る「このまま開く」を押すと進みます。ターミナルから入れる場合、この手順は要りません。

```sh
sudo installer -pkg ~/Downloads/Ogura-*-unsigned.pkg -target /
```

インストールしたアカウントでは、すぐに入力ソースの一覧に Ogura が出ます。ほかのアカウントでは、ログインし直すと出ます。一覧に出ないときは、ログアウトして再ログインしてください。

1. 「システム設定」>「キーボード」>「入力ソース」>「編集…」>「+」>「日本語」から Ogura を追加
2. メニューバーの入力メニューから Ogura（「お」のアイコン）を選択

使い方は [README](https://github.com/goyamamoto/Ogura-IME#readme) と [docs/usage.md](https://github.com/goyamamoto/Ogura-IME/blob/main/docs/usage.md) にあります。

## インストール（Linux、試用版）

Ubuntu 26.04 で、`ogura-models`、`ogura-server` と、IBus 用の `ibus-ogura`（Ubuntu 標準の GNOME はこちら）または fcitx5 用の `fcitx5-ogura` を入れます。パッケージは arm64 用と amd64 用があり、`ogura-models` は共通です。

```sh
sudo apt install ./ogura-models_*.deb ./ogura-server_*.deb ./ibus-ogura_*.deb
```

入れたあと一度ログアウトしてログインし直し、「設定」>「キーボード」>「入力ソース」>「+」>「日本語」から Ogura を追加します。キー操作、Mac 版との違い、パスワードを打つときの注意は [Linux/README.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Linux/README.md) にあります。

## ライセンス

Ogura 独自のコードは、1.1.4 から GNU General Public License v3.0（GPLv3）で公開しています（azooKey on macOS 由来の部分は MIT License のままで、全体は GPLv3 の条件で配布しています）。1.1.3 までの版は MIT License です。アプリに同梱している第三者の成果物とそのライセンスは [NOTICE.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Ogura/Resources/Licenses/NOTICE.md) にあります。
