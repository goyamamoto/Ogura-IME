<!-- windows-preview -->
## Windows 版（プレビュー）

Windows 11 の PC で試せるプレビュー版です。変換は Mac 版・Linux 版の 1.1.5 と同じで、CPU で動作します。GPU は次のバージョンから使う予定です。署名がなく、入力できないアプリもあります。

- `Ogura-1.1.5-preview-x64.zip`: Intel や AMD の PC 用
- `Ogura-1.1.5-preview-arm64.zip`: Snapdragon などの ARM64 の PC 用

zip を展開し、フォルダの `install.cmd` をダブルクリックします。「発行元を確認できませんでした」というセキュリティの警告が出たら、「実行」を押します。続いて管理者権限を求められるので、「はい」を押します。`C:\Program Files\Ogura` にインストールされ、日本語の入力方式に Ogura が追加されます。Windows キー + Space で Ogura を選んでください。アンインストールは、設定の「アプリ」>「インストールされているアプリ」で「Ogura (preview)」から行います。

- 変換サーバの `ogura-server.exe` はネットワークを使いません。インストール時に Windows Defender ファイアウォールの規則「Ogura conversion server」を追加し、その通信をすべてブロックします。
- スマート アプリ コントロールを有効に設定してある PC では、署名のないプログラムがブロックされるため、インストールできません。その場合、インストールは何も登録せずに中止します。
- Windows では、ストア アプリの一部など、アプリによっては、ほかのプログラムとのやり取りが制限されていることがあります。スタート メニューの検索や付箋がこれに当たります。そうしたアプリでは、まだ Ogura の変換が使えず、Ogura を選んでいても英字がそのまま入力されます。こうしたアプリでも入力できるようにすることは可能で、次のバージョンで対応する予定です。Edge、設定、エクスプローラー、ターミナル、メモ帳では入力できるはずです。

制限と使い方の詳細は [Windows/README.md](https://github.com/goyamamoto/Ogura-IME/blob/main/Windows/README.md) にあります。
