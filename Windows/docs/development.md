# Windows 版の開発

Windows 版のビルド、パッケージ作成、テストの方法と設計について説明します。ユーザー向けの説明は [../README.md](../README.md) にあります。パスは、特に断りがなければこのリポジトリの `Windows/` からの相対パスです。

## 構成

```
アプリ（メモ帳など）
  └ ogura_tsf.dll        Rust。Text Services Framework のテキスト サービス。キーを送り、応答を表示するだけ
        │  名前付きパイプ \\.\pipe\ogura-engine-<ユーザーの SID>。Linux 版と同じメッセージ（長さ 4 バイト + JSON）
  ogura-server.exe       Swift。Ogura の Core と変換エンジン。../Linux/server を Windows でビルドしたもの
```

判断はすべてサーバ（Ogura の Core）が行います。テキスト サービスは、キーを Linux 版と同じ形式（X11 のキー シンボルと修飾キー）に変換して送り、返ってきた未確定文字列と確定文字列、候補をアプリに表示するだけです。サーバのコードは Linux と同じもので、Linux にしかない部分（Unix ソケット、seccomp、プロセッサの選び方、データの場所）にだけ Windows 用の実装があります（`../Linux/docs/development.md` の「Windows」）。

| 場所 | 内容 |
| --- | --- |
| `rust/ogura-protocol` | サーバとのメッセージとフレーミング。`../Linux/server` の `Protocol.swift` と `MessageFraming.swift` と同じもの |
| `rust/ogura-keys` | Windows の仮想キー コードと修飾キーを、サーバが受け付けるキーに変換する |
| `rust/ogura-candidates` | 候補ウィンドウに何をどこに表示するか（ページ、行、サイズと色、スクロールのインジケーター、画面内での位置）。どの OS でもテストできる純粋関数 |
| `rust/ogura-store` | 設定の保存場所（`HKCU\Software\Ogura`）と、それをサーバの設定（`settings`）に変換する処理。DLL と設定ウィンドウの両方が使う |
| `rust/ogura-settings` | 設定ウィンドウ（`ogura-settings.exe`。Windows でのみビルドできる） |
| `rust/ogura-tsf` | テキスト サービスの DLL（Windows でのみビルドできる） |
| `installer/package.ps1` | パッケージ（インストールするファイル一式、その一覧と SHA-256、インストール・アンインストールのスクリプト）を作成する |
| `installer/install.ps1`、`install.cmd` | パッケージから `C:\Program Files\Ogura` にインストールする（管理者） |
| `installer/uninstall.ps1`、`uninstall.cmd` | それをアンインストールする（インストール先のフォルダにも置かれ、設定の「インストールされているアプリ」から実行される） |
| `installer/dev-install.ps1`、`dev-uninstall.ps1` | 開発中のビルドを 1 つのフォルダ（既定は `C:\ogura\install`）にインストール・アンインストールする |
| `tools/` | ビルドの手順（ツールのインストール、ライブラリのダウンロード、サーバのビルド、パッケージの作成、入力のテスト）。リリースのワークフローも同じものを使う |
| `tests/` | インストールした Ogura をアプリで確認するテスト（下の「テスト」） |

Rust のワークスペースの `cargo test` は、Windows 以外でも実行できます（`ogura-protocol`、`ogura-keys`、`ogura-candidates`、`ogura-store`）。DLL と設定ウィンドウは Windows でのみビルドできます。

## ツール

ARM64 版は ARM64 の Windows 11 で、x64 版は x64 の Windows でビルドします（x64 版は ARM64 のマシンでもクロス ビルドできます。下の「x64」）。どれもベンダーの公式の配布元からダウンロードします。

| ツール | バージョン | インストール方法 |
| --- | --- | --- |
| Git for Windows | 2.56 で確認済み | `core.autocrlf` は `false` にします（インストーラの `/o:CRLFOption=CRLFCommitAsIs`）。テストと `ogura-cli` が読み込む表は、改行が LF のままである必要があります |
| Visual Studio 2022 Build Tools | 17.14 で確認済み | コンポーネント `Microsoft.VisualStudio.Component.VC.Tools.ARM64`、`Microsoft.VisualStudio.Component.VC.Tools.x86.x64`、`Microsoft.VisualStudio.Component.Windows11SDK.22621`。Visual Studio 2026 では、v14.44 のツールセットもインストールして `-Toolset 14.44` でビルドします（表の下） |
| Swift | 6.4.3 | `tools/install-swift.ps1`（swift.org のインストーラ。SHA-256 と Apple の署名を検証する） |
| Rust | 1.100.1 | rustup で。x64 版をクロス ビルドするときは `rustup target add x86_64-pc-windows-msvc` |
| ONNX Runtime | 1.23.2 | `tools/dependencies.ps1`（Microsoft の GitHub のリリースの zip。SHA-256 は GitHub が記録している値） |
| llama.cpp | azooKey の b4846 | `tools/dependencies.ps1`（ARM64 は `win-llvm-arm64`、x64 は `win-avx2-x64`。同じリリースの `win-msvc-arm64` は中身が x64 で、使えない） |

```powershell
curl.exe -sSfL -o vs_buildtools.exe https://aka.ms/vs/17/release/vs_buildtools.exe
Start-Process -Wait .\vs_buildtools.exe -ArgumentList '--quiet','--wait','--norestart','--nocache',
    '--add','Microsoft.VisualStudio.Component.VC.Tools.ARM64',
    '--add','Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
    '--add','Microsoft.VisualStudio.Component.Windows11SDK.22621'
powershell -NoProfile -ExecutionPolicy Bypass -File tools\install-swift.ps1 -Arch arm64 -Downloads C:\ogura\downloads
powershell -NoProfile -ExecutionPolicy Bypass -File tools\dependencies.ps1 -Arch arm64 -Folder C:\ogura\dependencies
```

- Swift はユーザーごとに `%LOCALAPPDATA%\Programs\Swift` にインストールされ、ユーザーの `Path` と `SDKROOT` を設定します。新しいセッションから使えます。Python は別途インストールする必要はありません（Swift のインストーラがインストールします）。
- `vcvars` は不要です。何も設定していない PowerShell で、`swift build` も `cargo build` も、MSVC と Windows SDK を自動で検出します。
- Visual Studio 2026 の MSVC（14.50 以降）の標準ライブラリは Clang 22 以降を要求し、Swift 6.4.3 の clang を `error STL1000: Unexpected compiler version` で拒否します。Swift Build は、環境変数にかかわらず、いちばん新しい Visual Studio のいちばん新しい MSVC を使います。Visual Studio 2026 しかないマシンでは、VS 2022 の v14.44 のツールセット（ARM64 は `Microsoft.VisualStudio.Component.VC.14.44.17.14.ARM64`、x64 は `Microsoft.VisualStudio.Component.VC.14.44.17.14.x86.x64`）を Visual Studio Installer で追加し、`tools/build-server.ps1` に `-Toolset 14.44` を渡します。そのスクリプトは、そのツールセットの環境（`vcvarsall.bat -vcvars_ver`）を自身のプロセスに取り込み、そのフォルダを `swiftc`（`-visualc-tools-root`）と clang（`-Xmicrosoft-visualc-tools-root`）にも渡します。Visual Studio 2022 と 2026 の両方があるマシンでも同じです（Swift Build は 2026 のものを選ぶため）。
- Windows の Swift には ABI の安定性がありません。パッケージには、ビルドに使ったのと同じバージョンのランタイムの DLL を含めます。
- スクリプトは Windows PowerShell 5.1 で実行します: `powershell -NoProfile -ExecutionPolicy Bypass -File <スクリプト>`。5.1 は BOM のない `.ps1` をシステムのコード ページで読み込むので、スクリプトの中身は ASCII にして、日本語は UTF-8 のファイルから `Get-Content -Encoding UTF8` で読み込みます。
- 5.1 の `2>&1` や `>` は、ネイティブ プログラムの標準エラーをエラー レコードに変え、出力を UTF-16 に書き換えます。ログを取るときは `cmd /c "prog.exe > log.txt 2>&1"` を使います。
- 管理者のセッションでは、開発者モードなしでシンボリック リンクを作成できます（Swift のビルドが使います）。

## ビルド

### 変換サーバ

`tools/build-server.ps1` が、`../Linux/server` を Zenzai ありでビルドし、DLL をプログラムと同じフォルダに置き、テストを実行します。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\build-server.ps1 -Arch arm64 `
    -Dependencies C:\ogura\dependencies -Resources C:\ogura\models
```

内部で行っている処理は次のとおりです（`../Linux/server` で）。

```bat
set OGURA_ORT_DIR=C:\ogura\dependencies\onnxruntime-arm64
set OGURA_ZENZAI=1
set OGURA_LLAMA_DIR=C:\ogura\dependencies\llama-arm64
swift build -c release --scratch-path .build-zenzai
rem onnxruntime.dll、llama.dll、ggml*.dll を .build-zenzai\out\Products\Release-windows-aarch64 と Debug-windows-aarch64 にコピーする
swift build --build-tests --scratch-path .build-zenzai
set OGURA_RESOURCES=C:\ogura\models
swift test --skip-build --scratch-path .build-zenzai
```

- 変換エンジン（AzooKeyKanaKanjiConverter の Ogura 版）は、`Package.swift` が固定しているリビジョンを SwiftPM が GitHub から取得します。変換エンジンをローカルで変更して試すときは、そのチェックアウトを `OGURA_CONVERTER` で指定します。
- `onnxruntime.dll` をプログラムと同じフォルダに置かないと、Windows の `System32` にある別のバージョンが読み込まれます。
- llama.cpp は `.systemLibrary`（`link "llama"`）としてリンクします。`OGURA_LLAMA_DIR` の `llama.lib` を使い、`llama.dll` と `ggml*.dll` を実行ファイルと同じフォルダに置きます。`llama.dll` は `MSVCP140.dll` と `VCRUNTIME140.dll` も読み込みます。
- テストは Swift Testing の 43 件です。`OGURA_RESOURCES` にモデルのフォルダを指定すると、読みの判定機を開くテストも実行されます。
- ビルドされるのは `ogura-server.exe`（サーバ）と `ogura-cli.exe`（同じエンジンにキー入力を送るコマンド）です。リソースは Swift Build の `*.bundle` です。

サーバを手動で実行するとき:

- `ogura-server.exe` はコンソールで動作し、`\\.\pipe\ogura-engine-<ユーザーの SID>` で待ち受けます。モデルは `OGURA_RESOURCES` か、プログラムと同じフォルダの `resources` から読み込みます。Ctrl+C で停止すると、学習データを保存してから終了します。
- `ogura-server.exe --check` は、プログラムとライブラリとモデルの実行環境を読み込むだけで終了します（パイプもユーザーのデータも使わない）。インストーラがこれを使います。
- `ogura-cli.exe --cpu --wait type kyouhagithubnipushsita.` でキー入力を送れます（`今日はGitHubにpushした。`）。`ogura-cli.exe --cpu --wait --memory <フォルダ> sentences <file.tsv> <out.jsonl>` は、Linux 版の評価と同じ形式の文のセットを入力し、1 文 1 行の JSON を出力します。`tools/check-typing.ps1` がこれで `tests/typing-check.tsv` を入力し、確定文が期待どおりかを確認します。

### テキスト サービスと設定ウィンドウ

```powershell
cd rust
cargo test --locked --target aarch64-pc-windows-msvc
cargo build --locked --release --target aarch64-pc-windows-msvc -p ogura-tsf -p ogura-settings
```

- ビルドされるのは `rust\target\aarch64-pc-windows-msvc\release` の `ogura_tsf.dll` と `ogura-settings.exe` です。
- C ランタイムは静的にリンクします（`rust/.cargo/config.toml`）。COM はテキスト サービスの DLL を、その DLL のフォルダから先に依存 DLL を探す方法で読み込みます。インストール先にはサーバ用の `vcruntime140.dll` があるので、動的にリンクすると、それがエクスプローラーなどのアプリに読み込まれてしまいます。
- `dumpbin /exports` の結果は `DllCanUnloadNow`、`DllGetClassObject`、`DllMain`、`DllRegisterServer`、`DllUnregisterServer` です。
- サーバに接続して 1 キーずつ入力するテスト（`rust/ogura-tsf/src/live_server_test.rs`）は、実行中のサーバが必要なので、通常はスキップします: `cargo test -p ogura-tsf live_server -- --ignored --nocapture`。

### x64

x64 の Windows では、上と同じ手順を `-Arch x64` と `--target x86_64-pc-windows-msvc` で行います（スクラッチ フォルダは `.build-x64`、成果物は `Release-windows-x86_64`）。

ARM64 のマシンでクロス ビルドすることもできます。

- ARM64 版の Swift のインストーラには、x86_64 の SDK も含まれています。`swift build -c release --arch x86_64` でビルドします（`--triple` ではなく）。
- Swift Build は Core の `GitInfoPlugin` のツールを、ビルドしているマシンの `Products\<構成>-windows-aarch64` から実行しようとしますが、そのツールを x86_64 向けにしかビルドしません。新しいスクラッチ フォルダではその段階で失敗するので、同じツリーの ARM64 のビルドの `git-info-generator.exe` を先に配置します（`tools/build-server.ps1 -Arch x64 -HostTool <ARM64 のビルドの git-info-generator.exe>`）。このツールは、ビルドした Git のバージョンをソースに書き込むだけのものです。
- x64 の Swift のランタイムの DLL は、x64 版のインストーラ（`swift-6.4.3-RELEASE-windows10.exe`）から、インストールせずに取り出します。WiX の Burn のバンドルなので、中の `rtl.amd64.msi` を `msiexec /a`（管理用の展開。何も登録しない）で展開します。パッケージを作成するとき、そのフォルダを `-SwiftRuntime` で渡します。テストの実行ファイルを x64 のエミュレーションで実行するには、`windows.msi` の `Testing.dll` と `XCTest.dll` も `Path` に必要です（`tools/build-server.ps1` は、クロス ビルドではテストをスキップします）。
- `--build-system native --triple x86_64-unknown-windows-msvc` でもビルドできますが、そのビルドではユーザー辞書のテストが 1 件失敗するので、パッケージには Swift Build のものを使います。
- x64 の llama.cpp の `ggml-cpu.dll` は、OpenMP のランタイム `vcomp140.dll` を読み込みます。Visual C++ の再頒布可能パッケージのない PC にはないので、パッケージに含めます（Visual Studio の `VC\Redist\MSVC\<版>\x64\Microsoft.VC*.OpenMP`）。ARM64 の Windows の `System32` には ARM64X の `vcomp140.dll` があるので、ARM64 のマシンで x64 版を実行するだけでは気づきません。

ARM64 の PC で x64 のアプリ（エミュレーション）にも読み込ませるには ARM64X の DLL が必要です。現在は、PC と同じアーキテクチャのパッケージをインストールする仕様です。

## パッケージ

`tools/make-package.ps1` が `installer/package.ps1` でパッケージのフォルダを作成し、zip に圧縮します。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-package.ps1 -Arch arm64 `
    -Server ..\Linux\server\.build-zenzai\out\Products\Release-windows-aarch64 -Resources C:\ogura\models `
    -Dependencies C:\ogura\dependencies -Out C:\ogura\packages
```

- 作成されるのは `Ogura-<版>-<arch>\`（`install.cmd`、`install.ps1`、`uninstall.cmd`、`uninstall.ps1`、`files\`）と、それを Windows の `tar.exe` で圧縮した `Ogura-<版>-<arch>.zip` です。バージョンは `rust/Cargo.toml` の `[workspace.package]` の `version`（`1.1.5-preview`）です。設定ウィンドウのマニフェスト（`rust/ogura-settings/ogura-settings.manifest`）には、その数字の部分を 4 つの数（`1.1.5.0`）で書きます。
- `files\` に含まれるもの: `ogura-server.exe` と、それとビルドした DLL（`onnxruntime.dll`、`llama.dll`、`ggml*.dll`）、変換エンジンなどのリソースの `*.bundle`、Swift のランタイムの DLL のうちサーバが読み込むもの（`dumpbin /dependents` をたどったもの）、Visual C++ のランタイム（`msvcp140.dll`、`msvcp140_1.dll`、`vcruntime140.dll`、x64 では `vcruntime140_1.dll` も。Visual Studio の再頒布用のフォルダ `VC\Redist\MSVC\<版>\<arch>\Microsoft.VC*.CRT` のうち、いちばん新しいバージョンのもの。Swift のランタイムに付属するものより古ければ拒否する。そのフォルダがないときは、警告を出して Swift のランタイムに付属するものを含める）、x64 では `vcomp140.dll`（同じフォルダの `Microsoft.VC*.OpenMP`）、`resources\`（モデル）、`ogura_tsf.dll`、`ogura-settings.exe`、`LICENSE`、`THIRD_PARTY_NOTICES.md`、`copyright`（`packaging/copyright`。パッケージの中身とそのライセンス）、`copyright-models`（`../Linux/packaging` のもの）、`licenses\`（`copyright` が挙げるライセンスの本文。`../Ogura/Resources/Licenses` のうちサーバにも含まれている部分のもの、`packaging/licenses`、`-Dependencies` の ONNX Runtime と llama.cpp のアーカイブにあるもの）、`VERSION`、`uninstall.ps1` と `uninstall.cmd`、`manifest.txt`（ほかのすべてのファイルの相対パス、サイズ、SHA-256）。
- `package.ps1` は、`files\` のプログラムと DLL を `dumpbin` で調べ、サーバと同じアーキテクチャ用であること、読み込む DLL がすべてパッケージにあるか Windows のものであることを確認します。Visual C++ の再頒布用のもの（vcruntime、msvcp、vcomp、concrt、vccorlib）は、ビルドしているマシンの `System32` にあっても Windows のものとはみなしません。
- `package.ps1` は、`copyright` が挙げる `licenses\` と `resources\` のファイルがパッケージにあること、`licenses\` のファイルがすべて `copyright` に挙がっていることも確認します。ONNX Runtime と llama.cpp のライセンスのファイルは `-Dependencies` のアーカイブから取得するので、サーバと同じフォルダの `onnxruntime.dll` と `llama.dll` がそのアーカイブのものと同じであることも確認します。
- モデルのフォルダは、Linux 版の `ogura-models` パッケージと同じ中身です。`../Linux/tools/models/prepare_models.sh`（リリース `linux-models-2` のモデルと、リポジトリの判定機のトークナイザ、ScriptModel、語の切れ目の表、補助辞書）で作成します。`package.ps1` は、サーバが読み込むモデル（`whole.onnx`、`common_words.tsv` を含む 10 個）がないか空のフォルダを拒否します。前のバージョンのフォルダを渡すと、それらを含まないパッケージがエラーなしで作成されてしまうためです。
- パスはすべて ASCII です（zip ツールによっては、ほかの文字を別の表記で記録するため。`make-package.ps1` が確認する）。

## リリースのワークフロー

`../.github/workflows/release.yml` を手動で実行するとき（workflow_dispatch）、入力 `windows` をオンにすると Windows 版をビルドします。タグを push したときの Mac 版と Linux 版のリリースは、Windows 版のジョブを待ちません。

| ジョブ | ランナー | 処理内容 |
| --- | --- | --- |
| `windows-models` | `macos-26` | 補助辞書を pkg のジョブと同じように作成して、コミットしてある一覧と照合し（`Tools/check_supplement_dictionary.sh`）、`linux-models-2` のモデルと合わせてモデルのフォルダを作成する（`prepare_models.sh`）。成果物 `windows-models` |
| `windows-arm64` | `windows-11-arm` | Visual Studio 2026 の v14.44 のツールセットで（`-Toolset 14.44`）。Swift 6.4.3、Rust 1.100.1、ONNX Runtime と llama.cpp をインストールし、サーバをビルドしてテストし、テキスト サービスと設定ウィンドウをテストしてビルドし、`check-typing.ps1` で入力をテストし、パッケージを作成する。成果物 `windows-preview-arm64`（zip）。そのあとランナーにパッケージをインストールし、`tests/firewall.ps1` で規則を確認し、アンインストールして、規則も何も残らないことを確認する |
| `windows-x64` | `windows-2022` | 同じことを x64 で（Visual Studio 2022 のランナー。`windows-latest` は Visual Studio 2026） |
| `windows-attach` | `ubuntu-24.04` | 入力 `attach_to` にタグ（`v1.1.5` など）を書いたときだけ。zip をそのタグのリリース（公開済みでも下書きでも）に追加し、リリース ノートに `.github/release-notes-windows.md` の節を一度だけ追加する（「ライセンス」の節の前） |

入力 `mac_linux` をオフにすると、Mac 版と Linux 版のジョブは実行されません。Windows 版をあとから追加するときは、Windows/ のあるブランチから `mac_linux` をオフにし、`windows` をオンにし、`attach_to` にタグを書いて実行します。

ARM64 の GitHub のランナーは Visual Studio 2026 で、v14.44 のツールセットもインストールされています。ジョブは、ランナーの Visual Studio のツールセットと再頒布用のフォルダを、ログに書き出してからビルドします。

## インストールとアンインストール

`install.ps1`（管理者。`install.cmd` が昇格を求める）の処理:

1. パッケージのファイルを `files\manifest.txt` と照合する（サイズと SHA-256）
2. そのフォルダから実行されているサーバを停止する
3. ファイルを配置する。使用中のファイル（アプリが読み込んだテキスト サービス）は `<名前>.<n>.old` に名前を変えてから新しいものを配置し、次のインストールかアンインストールのときに削除する。前のバージョンにあって新しいバージョンにないファイルは削除する。ファイルの「Web のマーク」は外す（`Unblock-File`）
4. `ogura-server.exe --check` を一度実行する。Windows は新しいプログラムとその DLL を初めて実行するときに検査するので、インストール直後のアプリでの最初の起動に時間がかかることがあります。ここで済ませておけば、その時間はかかりません。動作しないとき（スマート アプリ コントロール、DLL がない）は、終了コードとともに 1 行で表示して中止し、何も登録しない。初回のインストールでは、配置したフォルダも削除する
5. ファイアウォールの規則（下の「ネットワークの制限」）
6. `ogura_tsf.dll` を `regsvr32` で登録する（クラス、日本語のプロファイル、カテゴリ）
7. 実行したユーザーの言語の一覧で、日本語の入力方式に Ogura を追加する（`Set-WinUserLanguageList`。日本語がなければ日本語も）
8. 設定の「インストールされているアプリ」に「Ogura (preview)」を表示する（`uninstall.ps1` を実行する。バージョンは `VERSION`）

`uninstall.ps1` は、言語の一覧から削除し（Windows がこのユーザーについて残す `HKCU\Software\Microsoft\CTF\TIP\{クラス}` も削除する）、登録を解除し、そのフォルダから実行されているサーバを停止し、ファイアウォールの規則を削除し、一覧にあるファイルと `.old` を削除し、空になったフォルダとアンインストールの項目を削除します。削除できない DLL（アプリが読み込んだまま）は、`MoveFileEx` の `MOVEFILE_DELAY_UNTIL_REBOOT` で次の起動時に削除されるようにし、`install.ps1` はその再起動まで同じフォルダへのインストールを拒否します。

開発中は `installer/dev-install.ps1`（サーバのビルド フォルダ、モデル、DLL を 1 つのフォルダに配置して登録する）と `dev-uninstall.ps1` を使います。登録した DLL は読み込まれると削除もビルドし直しもできなくなるので、`target` からコピーして登録します。IME がクラッシュすると Windows 全体がフリーズすることがあるので、仮想マシンで試すときは先に状態を保存しておきます。

### ネットワークの制限

Linux のサーバは、起動時に seccomp で自身の通信を遮断します。Windows にはプロセスが自身の呼び出しを制限する仕組みがないので、`install.ps1` が Windows Defender ファイアウォールの規則を 2 つ作成します。

| 名前（`Name`） | 表示名 | グループ | 方向 | 操作 | プロファイル | プログラム |
| --- | --- | --- | --- | --- | --- | --- |
| `Ogura-ConversionServer-Out` | Ogura conversion server | Ogura | 送信 | ブロック | すべて | インストールした `ogura-server.exe` |
| `Ogura-ConversionServer-In` | Ogura conversion server | Ogura | 受信 | ブロック | すべて | インストールした `ogura-server.exe` |

- 規則はサーバの確認（手順 4）が通ってから作成します。前の規則は名前とグループで探して削除してから作成するので、上書きインストールしても 1 つずつです。規則が指すのは、最後にインストールしたフォルダのサーバです。
- 規則を作成できないときは、インストールは中止します（初回のインストールでは、配置したフォルダも削除する）。ファイアウォールが無効なプロファイルがあれば、その旨を表示します（規則はそのプロファイルでは適用されない）。
- ブロックの規則は、許可の規則より優先されます。名前付きパイプはネットワーク通信ではないので、規則の影響を受けません。
- サーバは起動時に、標準エラーに `on Windows the server does not give the network up itself: the firewall rules of the install (Ogura conversion server) block its connections` と書き込みます。`ogura-cli` や開発中のビルドなど、インストール先のフォルダの外のプログラムには規則は適用されません。
- `tests/firewall.ps1` が、インストール後の規則（2 つだけであること、その設定内容、プログラムがインストールしたサーバであること、ファイアウォールが有効であること）と、同じ種類の規則の下ではプログラムが外部に接続できないこと（`curl.exe` のコピーで試す）、アンインストール後に規則が残っていないことを確認します。

## テスト

テスト スクリプトは、Ogura をインストールした Windows で、管理者の PowerShell（SSH のセッションなど）から実行します。キー入力のテストは、サインインしているユーザーの対話セッションで実行する必要があるので（`SendInput` は対話デスクトップにしか届かない）、`tests/run-in-session.ps1` が「ユーザーがログオンしているときのみ実行」のタスクを作成して実行し、ステータス ファイルの最後の行（`done` か `failed`）を待ちます。入力する文のファイルは 1 行 1 文の UTF-8 です: `<番号> TAB <打つキー> TAB <期待する確定文>`。

| テスト | 確認内容 |
| --- | --- |
| サーバの `swift test` | 43 件（パイプの ACL と接続相手のユーザー、サーバが 1 つだけであること、設定、ユーザー辞書、キーの読み替え、読みの判定機、Windows では GPU を試さないこと など） |
| `cargo test` | メッセージの形式（Swift のサーバが実際に書き出すものと照合する）、キーの表、候補ウィンドウのレイアウト、設定の読み書き |
| `tools/check-typing.ps1` | `ogura-cli` で `tests/typing-check.tsv` を入力し、確定文が期待どおりか |
| `tests/install-check.ps1` | 動作しないサーバ（引数を受け付けないもの、DLL のないもの）のパッケージで、`install.ps1` が 1 行で表示し、何も登録せずに中止すること |
| `tests/firewall.ps1` | 上の「ネットワークの制限」。`-Expect Uninstalled` でアンインストール後 |
| `tests/installed.ps1` | このコンピューターにある Ogura のもの（インストール先のフォルダ、レジストリ、言語の一覧、実行中のサーバ、再起動で削除されるファイル）を列挙し、`traces: <数>` を出力する。インストール前とアンインストール後に 0 |
| `tests/type-in-notepad.ps1` | メモ帳に実際のキー入力（`SendInput`、仮想キーとスキャン コード）で文を入力し、UI オートメーションで読み返す。`-PerKey` でキーごとの表示も `ogura-cli` と比較する |
| `tests/type-in-edit.ps1`、`tests/edit-app` | 従来の Win32 のアプリ（エディット コントロール）に入力する。TSF がキーごとに `OnTestKeyDown` を呼んでから `OnKeyDown` を呼ぶ経路（メモ帳は `OnKeyDown` だけ）。アプリはテキスト サービスと同じアーキテクチャ用にビルドする |
| `tests/japanese-keys.ps1`、`japanese-keys.tsv` | 日本語キーボードのキーを、未入力・入力中・変換中の 3 つの状態でメモ帳に押し、`ogura-cli` と同じ文になること、表どおりのキーがサーバに送られること、入力モードの表示がサーバのモードに追従すること。`-Table japanese-keys-henkan-switch.tsv` で、変換・無変換で切り替える設定の 9 行 |
| `tests/alt-grave.ps1`、`tests/backslash-101.ps1` | 英語キーボード（101/102）の Alt+` と \ キー。Windows のハードウェアのキーボード レイアウトを英語にして再起動してから（下の「キー」） |
| `tests/candidates-in-notepad.ps1`、`candidate-shots.ps1` | 候補ウィンドウを開き、動かし、数字で選び、Esc で閉じる。表示（幅、高さ、位置、スクロールのインジケーター）をスクリーンショットで確認する |
| `tests/settings-window.ps1` | 設定ウィンドウを開いて変更し、開いたままのメモ帳で次のキーから反映されること、サーバが入れ替わっても残ること |
| `tests/server-gone.ps1` | 開いたままのアプリで、サーバが終了したあと、キーを押すだけでサーバが再起動し、日本語入力に戻ること |
| `tests/first-start.ps1` | インストール直後や Windows の起動直後の最初の起動: 起動処理を行うサーバが 1 つだけか、パイプがすぐに作成されるか、アプリが有効化で長く止まらないか、開き直さずに入力できるか |
| `tests/elevated-start.ps1`、`elevated-app.ps1`、`process-level.ps1` | 管理者として実行されているアプリから選んだとき、サーバが通常の権限で、シェルの子プロセスとして起動すること |
| `tests/keys-in-notepad.ps1` | キーをスキャン コードで押し、メモ帳の文字とテキスト サービスのキーのログを残す（キーを調べるためのツール） |

パッケージを確認するときは、クリーンな Windows（Swift も Visual Studio もない）にインストールし、`installed.ps1`（0）、`install.ps1`、`firewall.ps1`、`install-check.ps1`、入力のテスト、`uninstall.ps1`、`firewall.ps1 -Expect Uninstalled`、再起動後に `installed.ps1`（0。残るのは学習データのフォルダだけ）の順に確認します。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-in-session.ps1 -Script tests\type-in-notepad.ps1 `
    -Status C:\ogura\typed\status.txt -Arguments '-Rows C:\ogura\rows.tsv -Out C:\ogura\typed\out.jsonl -Status C:\ogura\typed\status.txt'
```

- メモ帳を前面に出すのを、応答を求める Windows の通知が妨げることがあります。テストはその通知を通知センターに移してから、もう一度前面に出します。
- `SendInput` で速く入力するときは `-FineTimer` を付けます。`Start-Sleep` はシステムのタイマーの分解能（約 15.6 ミリ秒）より短くスリープできません。
- テストは Windows の画面を `BitBlt`（`SRCCOPY | CAPTUREBLT`）でキャプチャします。

## 設計

### サーバの起動

- アプリで Ogura が有効になると（`ActivateEx`）、DLL はサーバのパイプに接続します。パイプがなく、サーバのロック（名前付きミューテックス `Local\ogura-server-<パイプの名前>`）もなければ、DLL と同じフォルダの `ogura-server.exe` を `CreateProcessW` で起動し（ウィンドウもコンソールもなし。ハンドルは継承しない。ジョブからの離脱を許可しないアプリでは、離脱せずに起動し直す）、最大 2 秒接続を待ちます。それまでに待ち受けが始まらなければ、キーはアプリに渡り、パイプができたあとの最初のキーで接続します。
- Ogura を選ぶと、開いているアプリのすべてで同時に有効になり、それぞれがサーバを起動しようとします。サーバは最初にロックを取得し、取得できなかったものは何もせずに終了します。DLL は、ロックがあればサーバを起動せず、パイプができるのを待ちます。
- サーバが終了したあと（再インストール、クラッシュしたとき）も、開いたままのアプリでは、パイプがないことを検出したキーがサーバを起動し、次のキーからまた日本語入力になります。
- AppContainer のアプリと、整合性レベルが中より低いアプリからは起動しません（サーバがそのアプリの制限のまま動作してしまう。そうしたアプリはパイプも開けない）。
- 管理者として実行されているアプリからは、DLL はサーバをセッションのシェル（explorer.exe）の子プロセスとして起動します。サーバはシェルと同じく、ユーザーの通常の権限（整合性レベルが中）で動作し、プロセスの所有者、DACL、ラベルもシェルが起動したものと同じなので、通常のプログラムから終了できます。シェルのウィンドウがない、シェルが別のユーザーのもの、Windows がいずれかの段階で拒否する、というときは、アプリから直接起動します（そのときサーバは管理者の権限で動作する）。
- コンソールなしで起動したサーバは、標準出力と標準エラーを `NUL` にリダイレクトします（Foundation の `FileHandle` は、存在しない標準エラーに書き込むとクラッシュするため）。どのアプリとも接続されないまま 5 分たつと、サーバは自動で終了します。
- ユーザーの辞書を初めて作成するところでは、変換エンジンは辞書のフォルダのうち必要なファイルだけを開きます。フォルダのファイルをすべて開くと、Defender がそれぞれを検査するので時間がかかるためです。
- ログ: `HKCU\Software\Ogura` の値 `KeyLog`（ファイルのパス）があると、テキスト サービスがキー シンクに届いたもの、サーバに送ったキーと応答（モード、確定と未確定の文字数。文字そのものは書かない）、オンとオフの値の変化、サーバの起動方法を書き込みます（`rust/ogura-tsf/src/key_log.rs`）。値 `StartLog` があると、サーバが起動の各段階を、プロセスの作成からのミリ秒とともに書き込みます（`../Linux/server` の `StartLog.swift`）。

### 表示

- キーを押すと、そのキーへのサーバの応答を、その場で未確定文字列として表示します。キーの合間にサーバが自発的に送る更新（バックグラウンドで進む変換の結果）も表示します。DLL の読み取りスレッドがパイプを読み続け、更新が届くとテキスト サービスのスレッドのウィンドウにメッセージを送り、非同期の編集セッション（`TF_ES_ASYNC | TF_ES_READWRITE`）で表示します。キーの処理が更新を待つことはありません。更新をすぐに表示できないあいだに次のキーの応答が届いたら、それより前の更新は表示しません（確定する文字列だけは応答の前に入れます）。
- 変換中の文節は太い下線と薄い青の背景、ほかの部分は細い下線です。
- 候補ウィンドウは、変換中の文節の下に表示する縦の一覧です（1 行に 1 候補。左に小さな番号、選択中の候補は角の丸い帯）。1 ページの件数（9）、並び順、選択中の候補、ページ送りは、Linux 版と同じくサーバが決めます。幅はページでいちばん広い候補に合わせ（作業領域の幅の半分まで。長い候補は「…」で 1 行に収める）、1 ページに収まらないときは右端にスクロールのインジケーターを表示します。サイズと色は Mac 版の `CandidateWindowStyle` から取り、モニタの拡大率と、Windows の「アプリ モード」の明暗に従います。位置は `ITfContextView::GetTextExt` で文節の位置を取得して決め、画面の下に収まらなければ文節の上に表示します。ウィンドウはフォーカスを取りません（`WS_EX_NOACTIVATE`）。

### 設定

- タスク バーの あ/A を右クリックすると、設定ウィンドウが開きます。Windows 11 のタスク バーは右クリックをボタンに伝えるだけで、メニュー（`ITfLangBarItemButton::InitMenu`）を要求しないので、メニューを出さずにウィンドウを開きます。ウィンドウは 1 つだけです。
- 設定は `HKCU\Software\Ogura` に 1 つずつ、サーバの設定と同じ名前で保存します（スイッチは DWORD の 0 か 1、選択肢はサーバの名前の文字列）。値がないもの、読み込めないものはサーバの既定値です。OK か 適用 でウィンドウはこれを書き込み、実行中のサーバに `settings` を送ります。DLL はサーバに接続するたびに設定を送るので、あとから起動したサーバも同じ設定になります。
- 項目と文言と順序は Linux 版と同じで、Windows 版で「変換キー・無変換キー」を追加しています。

### 入力モード

- ひらがなと英字のどちらで入力するかは、Linux 版と同じくサーバが入力欄ごとに保持しています。DLL は TSF の値 `GUID_COMPARTMENT_KEYBOARD_OPENCLOSE` をサーバのモードに合わせ、ほかの誰か（Windows、アプリ、タスク バーのボタン）が値を変えたら、サーバに `mode` を送ります。
- タスク バーの あ/A は言語バーのボタン（`GUID_LBI_INPUTMODE`）です。オンとオフの値だけでは、タスク バーには何も表示されませんでした。
- 開いたばかりのメモ帳では、Ogura が有効になった直後に Ogura 以外の誰かが値をオフ（英字）にします。Ogura はそれに従うので、メモ帳は英字から始まります。Microsoft IME のように「いつもひらがなで始める」ようにはしていません。

### キー

日本語 106/109 キーボードの配列で、スキャン コードで送ったキーがテキスト サービスにどう届くかを記録して決めました（`tests/keys-in-notepad.ps1`）。サーバに送るのは、Linux 版が同じキーで送るもの（X11 のキー シンボル）です。キーが何をするかはサーバが決めます。

| キー | スキャン コード | 届く仮想キー | サーバに送るもの |
| --- | --- | --- | --- |
| 半角/全角 | 0x29 | `VK_OEM_ENLW`（0xF4）と `VK_OEM_AUTO`（0xF3）が交互 | `Zenkaku_Hankaku` |
| Alt+半角/全角、英語キーボードの Alt+` | 0x29（Alt） | `VK_KANJI`（0x19） | `Zenkaku_Hankaku`（Alt は外す） |
| 変換 | 0x79 | `VK_CONVERT`（0x1C） | `Henkan_Mode` |
| 無変換 | 0x7B | `VK_NONCONVERT`（0x1D） | `Muhenkan` |
| カタカナ/ひらがな | 0x70 | `VK_OEM_COPY`（0xF2） | `Hiragana_Katakana` |
| Shift+カタカナ/ひらがな | 0x70（Shift） | `VK_OEM_FINISH`（0xF1） | `Katakana` と Shift |
| Alt+カタカナ/ひらがな | 0x70（Alt） | 0xF6 と 0xF5 が交互 | 送らない |
| 英数 | 0x3A | `VK_OEM_ATTN`（0xF0） | `Eisu_toggle` |
| Shift+英数 | 0x3A（Shift） | `VK_CAPITAL`（Caps Lock） | 送らない |
| IME オン（Lang1） | 0x72 | `VK_IME_ON`（0x16） | `Hangul`（Linux での Lang1 の名前） |
| IME オフ（Lang2） | 0x71 | `VK_IME_OFF`（0x1A） | `Hangul_Hanja`（Lang2） |
| ¥ | 0x7D | `VK_OEM_5`（0xDC）、文字は `\` | `backslash`（Shift つきは `bar` と Shift） |
| ろ | 0x73 | `VK_OEM_102`（0xE2）、文字は `\` | `backslash`（Shift つきは `underscore` と Shift） |

- Alt+半角/全角 と英語キーボードの Alt+` は、どちらも `VK_KANJI` として届きます（キーボードの配列が入力方式の切り替えのためだけに生成するキー）。Microsoft IME も、どちらの配列でもこのキーで切り替えます。ほかのキーの Alt はそのままで、アプリのメニュー（Alt+F など）に届きます。
- ¥ キーと ろ キーは、Windows の日本語配列ではどちらも `\` の文字になり、Linux の jp 配列でもどちらも `backslash` です。Windows のサーバは Microsoft IME と同じく、ひらがなで記号を全角で入力するときは `￥`、英字のときと記号を半角で入力するときは `\` にします（Core の設定 `YenSignInJapaneseOnly`。Windows のサーバでは既定でオン）。
- テキスト サービスがキーを処理しないとき、キーはそのままアプリに渡ります。
- キーのテスト（`OnTestKeyDown`）でもサーバはキーを処理し、その応答を同じキーの `OnKeyDown` で使います。同じキーかどうかは `wParam` と `lParam` のビット 16〜31 で判定します（繰り返しの回数のビットは、テストと本番で違う）。保持しておいた応答は 1 回だけ使います。
- 英語キーボードでテストするときは、日本語のハードウェアのキーボード レイアウトを英語にして（`HKLM\SYSTEM\CurrentControlSet\Services\i8042prt\Parameters` の `LayerDriver JPN` = `kbd101.dll`、`OverrideKeyboardIdentifier` = `PCAT_101KEY`、`OverrideKeyboardType` = 7、`OverrideKeyboardSubtype` = 0。設定の「キーボード レイアウトの変更」と同じ）、再起動します。

### 今後の課題

- キーのテスト（`OnTestKeyDown`）のあとに同じキーの `OnKeyDown` が来ないと、サーバはアプリより 1 キー先に進んだままになります。副作用のない問い合わせ（Mozc の `TestSendKey` のようなもの）は、まだサーバにありません。
- キーの時刻は送っていません（サーバと同じ時刻の取得方法を決めていない）。
- 前後の文（surrounding text）は送っていません。
- ストア アプリ（AppContainer）と整合性レベルの低いアプリから入力するには、パイプの DACL に ALL APPLICATION PACKAGES を、パイプに低い必須ラベルを追加し、サーバの起動方法も決める必要があります。
- GPU（Windows 向けの GPU 版の llama.cpp）、ARM64X の DLL、32 ビットのアプリ用の x86 の DLL、署名、MSI などのインストーラ。
- サインアウトとシャットダウン: 学習データを保存して終了するのは、コンソールで実行しているとき（Ctrl+C など）です。テキスト サービスが起動したコンソールのないサーバは、終了の通知を受け取りません。学習データは、確定のあと入力が 2 秒止まったときにも保存するので、失われるのはその間のものです。
