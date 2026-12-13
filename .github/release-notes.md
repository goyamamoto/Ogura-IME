Mac 版は、Apple Silicon の Mac と macOS 15 以降で動きます。Linux 版は、Ubuntu 26.04 の arm64 と amd64 で動きます。Windows 版はプレビューとして準備中で、用意ができたらこのリリースに加えます。

## 1.1.5 の変更

英字とかなの判断と、文節を直したときの変換を良くしました。Mac 版では、縦書きのとき候補ウィンドウも縦書きで表示します。

- 英字とかなの判断が良くなりました。かなのあとに数字が続くとき（案2。ann2 になりません）、大文字 1 文字と名詞（A案、C社、B欄）、名前と地名（Itouさん、Ibaraki県、海外の地名）、文の中の英単語（err、tabindex など）
- 大文字で始まる英単語のあとに日本語が続くとき、英単語のところで区切りやすくなりました（Win側、Main側、Go側）。ローマ字で打った日本の人名・地名（Ogawaさん、Kanagawa県）は、これまでどおり英字のままです
- 文節の長さを変えてから元に戻すと、変換も元に戻ります。文節を直しても、文全体を見て変換します
- F6〜F8 は、末尾の n を「ん」として読みます
- 打っている途中の判断で重複していた計算をなくし、長い文でも打鍵の反応が遅くなりにくくなりました
- Mac 版では、縦書きのとき変換候補と予測候補のウィンドウも縦書きになり、変換中の文節の左に出ます
- Mac 版の候補ウィンドウの見た目を、横書きでも新しくしました。無地の明るい背景（ダークモードでは濃い灰色）に広めの行と細い区切り線、選択中の候補は丸い帯、番号は小さめです
- Linux 版でも、英字とかなの新しい判断を使います（Mac 版と同じ判定のモデルです）
- Linux 版の GPU（環境変数 OGURA_GPU=1）は、GPU が正しく、CPU より十分速く計算できることを起動のときに確かめてから、変換の言語モデルを GPU で動かします。確かめられないときは CPU で動きます。1.1.4 の GPU の設定では、実際には言語モデルを GPU で動かしていませんでした
- Linux 版の IBus では、アプリが縦書きの欄と知らせてくると候補を縦に並べます（IBus の標準の候補窓で縦に出ます。Ubuntu 標準の GNOME の候補窓では横書きと同じです）
- 判定のモデルが一つ増え、Mac 版のアプリと Linux 版の ogura-models が約 70 MB 大きくなりました

## インストール（Mac）

pkg を開いてインストールします（管理者のパスワードを求められます）。pkg は Apple の Developer ID で署名していないので、初めて開くときに macOS が止めます。「システム設定」>「プライバシーとセキュリティ」の一番下に出る「このまま開く」を押すと進みます。ターミナルから入れる場合、この手順は要りません。

```sh
sudo installer -pkg ~/Downloads/Ogura-*-unsigned.pkg -target /
```

インストールしたアカウントでは、すぐに入力ソースの一覧に Ogura が出ます。ほかのアカウントでは、ログインし直すと出ます。一覧に出ないときは、ログアウトして再ログインしてください。

1. 「システム設定」>「キーボード」>「入力ソース」>「編集…」>「+」>「日本語」から Ogura を追加
2. メニューバーの入力メニューから Ogura（「お」のアイコン）を選択

使い方は [README](https://github.com/goyamamoto/Ogura-IME#readme) と [docs/usage.md](https://github.com/goyamamoto/Ogura-IME/blob/main/docs/usage.md) にあります。

## インストール（Linux）

Ubuntu 26.04 で、`ogura-models`、`ogura-server` と、IBus 用の `ibus-ogura`（Ubuntu 標準の GNOME はこちら）または fcitx5 用の `fcitx5-ogura` を入れます。パッケージは arm64 用と amd64 用があり、`ogura-models` は共通です。

```sh
sudo apt install ./ogura-models_*.deb ./ogura-server_*.deb ./ibus-ogura_*.deb
```

入れたあと一度ログアウトしてログインし直し、「設定」>「キーボード」>「入力ソース」>「+」>「日本語」から Ogura を追加します。キー操作、Mac 版との違い、パスワードを打つときの注意は [Linux/README.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Linux/README.md) にあります。

## ライセンス

Ogura 独自のコードは、1.1.4 から GNU General Public License v3.0（GPLv3）で公開しています（azooKey on macOS 由来の部分は MIT License のままで、全体は GPLv3 の条件で配布しています）。1.1.3 までの版は MIT License です。アプリに同梱している第三者の成果物とそのライセンスは [NOTICE.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Ogura/Resources/Licenses/NOTICE.md) にあります。
