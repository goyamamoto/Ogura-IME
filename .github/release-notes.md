Mac 版は、Apple Silicon の Mac と macOS 15 以降で動きます。Linux 版は、Ubuntu 26.04 の arm64 と amd64 で動きます。Windows 版はプレビューとして準備中で、用意ができたらこのリリースに加えます。

## 1.1.5 の変更

英字とかなの取り違えを減らし、文節を直したときの変換を良くしました。Mac 版は候補ウィンドウの見た目が変わり、縦書きに対応しました。Linux 版は、この版から普段の使用を想定しています。著者も普段から便利に使っています。

- 英字とかなを取り違えることが減りました。良くなったのは、かなのあとに数字が続く場合、A案、C社、B欄 のように大文字 1 文字に名詞が続く場合、Itouさん、Ibaraki県 や海外の地名のように名前や地名に日本語が続く場合、err や tabindex のように文の中に小文字の英単語がある場合です
- 大文字で始まる英単語のあとに日本語が続くとき、英単語のところで区切りやすくなりました。たとえば Win側、Main側、Go側 です。Ogawaさん、Kanagawa県 のように大文字から始まるローマ字で打った日本の人名・地名は、これまでどおり英字のままです
- 判断が増えたので、打鍵が重くならないように、打っている途中の重複した計算をなくしました
- 文節の長さを変えてから元に戻すと、変換も元に戻ります。文節を直しても、文全体を見て変換します
- F6〜F8 で文字種を変更する場合、末尾の n を「ん」として読みます
- 候補から一度選んだ語が、学習によって、その後の変換に強く出すぎることを減らしました
- Mac 版: 候補ウィンドウの見た目が変わりました。無地の背景に広めの行と細い区切り線で、選択中の候補は丸い帯で示します。背景は明るい色で、ダークモードでは濃い灰色です
- Mac 版: 縦書きの文書では、変換候補と予測候補のウィンドウも縦書きになり、変換中の文節の左に出ます。縦書きであることを伝えてくるアプリで働きます。テキストエディットと Word で確かめています
- Linux 版: 環境変数 OGURA_GPU=1 で GPU を使う設定にすると、言語モデルを GPU で動かします。GPU で動作させられることを確認できないときは CPU で動きます
- Linux 版: IBus の標準の候補窓は、縦書きの欄で候補を縦に並べます。Ubuntu 標準の GNOME の候補窓は、横書きのときと同じです
- 判定のモデルが一つ増えたので、Mac 版のアプリと Linux 版の ogura-models が約 70 MB 大きくなりました

## インストール（Mac）

pkg を開いてインストールします。管理者のパスワードを求められます。pkg は Apple の Developer ID で署名していないので、初めて開くときに macOS が止めます。「システム設定」>「プライバシーとセキュリティ」の一番下に出る「このまま開く」を押すと進みます。


インストールしたアカウントでは、すぐに入力ソースの一覧に Ogura が出ます。ほかのアカウントでは、ログインし直すと出ます。一覧に出ないときや、追加してもかなが打てないときは、一旦ログアウトして再ログインしてください。macOS 27 では、インストールや更新のあと、一度ログアウトして再ログインするまで、かなが打てないことがあります。

1. 「システム設定」>「キーボード」>「入力ソース」>「編集…」>「+」>「日本語」から Ogura を追加
2. メニューバーの入力メニューから、「お」のアイコンの Ogura を選択

使い方は [README](https://github.com/goyamamoto/Ogura-IME#readme) と [docs/usage.md](https://github.com/goyamamoto/Ogura-IME/blob/main/docs/usage.md) にあります。

## インストール（Linux）

Ubuntu 26.04 で、`ogura-models`、`ogura-server` と、IBus 用の `ibus-ogura` または fcitx5 用の `fcitx5-ogura` を入れます。Ubuntu 標準の GNOME では `ibus-ogura` です。パッケージは arm64 用と amd64 用があり、`ogura-models` は共通です。

```sh
sudo apt install ./ogura-models_*.deb ./ogura-server_*.deb ./ibus-ogura_*.deb
```

入れたあと一度ログアウトしてログインし直し、「設定」>「キーボード」>「入力ソース」>「+」>「日本語」から Ogura を追加します。キー操作、Mac 版との違い、パスワードを打つときの注意は [Linux/README.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Linux/README.md) にあります。

## ライセンス

Ogura 独自のコードは、1.1.4 から GNU General Public License v3.0（GPLv3）で公開しています。azooKey on macOS 由来の部分は MIT License のままで、全体は GPLv3 の条件で配布しています。1.1.3 までの版は MIT License です。アプリに同梱している第三者の成果物とそのライセンスは [NOTICE.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Ogura/Resources/Licenses/NOTICE.md) にあります。
