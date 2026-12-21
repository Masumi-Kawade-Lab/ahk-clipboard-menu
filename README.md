# ahk-clipboard-menu

**Ctrl または Shift を「2回ポン」と押すだけで、クリップボード履歴・定型文・テキスト変換・読み上げ・翻訳のメニューが出る、AutoHotkey v2 の個人用ユーティリティです。**

> English summary: A single-file AutoHotkey v2 script for Windows. Double-tap **Ctrl** for clipboard history, double-tap **Shift** for a menu of snippets, text conversions, text-to-speech (Japanese / English), Google Translate and voice input. Personal data (addresses, e-mails, file paths) lives in a separate, git-ignored `.ini` file. This is shared as an idea / reference implementation — **no support or maintenance is promised** (see below).

## これは何か

普段の作業で「こういうことができると便利」と思ったものを、1つの AutoHotkey スクリプトにまとめたものです。
「AutoHotkey でここまでできる」という**アイデアの紹介**として公開しています。

- 本体は **`AutoHotkeyUX.ahk` の1ファイル**です。
- 住所・メール・ファイルの場所などの**個人情報は本体に含まれず**、別の ini ファイルに書きます。
- 公式の「AutoHotkey UX」（AutoHotkey 付属のランチャー）とは**無関係**です。ファイル名が似ていますが、別物です。

## 機能

| 操作 | できること |
| --- | --- |
| **Ctrl を2回ポン** | クリップボード履歴メニュー（最新30件）。選ぶとそのまま貼り付け。FIFO ペースト（古い順に貼る）、履歴の閲覧・復元・クリアも |
| **Shift を2回ポン** | 下記のメインメニュー |
| **F1** | 範囲選択スクリーンショット（Win+Shift+S）を起動 |

Shift ×2 のメインメニュー:

- **ペースト** … ini に書いた定型文（住所・メールなど）と、日付（4桁・6桁）を貼り付け
- **ファイル操作** … ini に登録したファイルを開く、空のメモ帳を開く
- **テキスト変換・修飾** … 引用記号・コメントの付け外し、括弧で囲む、大文字/小文字・全角/半角・ひらがな/カタカナ変換、行ソート、連番、HTML エスケープ、置換 など
  - **改行整形（文字数を指定して折り返し）** … 選ぶと「何文字で折り返すか」を聞かれ、その文字数で改行します（初期値は 80、2回目以降は前回の値）
  - **改行整形（文ごとに改行）** … 選択範囲の改行をいったんすべて詰め、「。」「！」「？」や英文のピリオドのあとで改行します。`3.14` のように数字の途中の点、`Dr.` `e.g.` などの略語、`J. Smith` のイニシャルでは改行しません
- **和文読上 / 英文読上 / 読上停止** … 選択した文章を読み上げ（日本語は Nanami、英語は Sonia）
- **日本翻訳** … 選択した文章を日本語に翻訳して、日本語音声で読み上げ（クリップボードにも入る）
- **英語翻訳** … 選択した文章を英語に翻訳して、英語音声で読み上げ（クリップボードにも入る）
- **音声入力** … Windows の音声入力（Win+H）用の小窓。話した文字が小窓に入り、確定すると貼り付け
- **その他** → Google検索（選択した文字列で検索）、フルパス（エクスプローラーで選択中のファイルのパスをコピー）

## 動かすために必要なもの

- Windows 10 / 11
- [AutoHotkey v2](https://www.autohotkey.com/)

  ```
  winget install --id AutoHotkey.AutoHotkey --exact
  ```

読み上げ機能を使う場合のみ、次も必要です（クリップボード履歴・定型文・テキスト変換などは不要）。

- [NaturalVoiceSAPIAdapter](https://github.com/gexgd0419/NaturalVoiceSAPIAdapter) … Windows の「自然な音声」を SAPI 経由で使うために必要。別途ダウンロードして手動インストールします（winget では入りません）。DLL は消えない場所に置いてください。
- Windows の自然な音声 **Nanami（日本語）** と **Sonia（英語・英国）** … 設定 → アクセシビリティ → ナレーター →「自然な音声を追加」

## インストール

1. このリポジトリをダウンロードして、好きなフォルダ（書き込みできる場所）に置きます。
2. `AutoHotkeyUX_ini_template.txt` をコピーして、**`AutoHotkeyUX_<あなたの名前>.ini`** という名前にし、中身を自分用に書き換えます（UTF-8 で保存）。
   - 例: `AutoHotkeyUX_Taro.ini`
   - ini が無くても動きますが、ペーストメニューの定型文とファイル操作の登録は空になります。
3. `AutoHotkeyUX.ahk` をダブルクリックして起動します。
4. ini を書き換えたら、タスクトレイの AutoHotkey アイコン →「Reload Script」で反映されます。

Windows 起動時に自動で始めたいときは、`AutoHotkeyUX.ahk` のショートカットを次のフォルダに置きます。

```
%AppData%\Microsoft\Windows\Start Menu\Programs\Startup
```

## 個人設定（ini）

住所・メール・電話番号・ファイルの場所など、人に見せたくないものは**すべて ini に書きます**。
書き方の見本は [`AutoHotkeyUX_ini_template.txt`](AutoHotkeyUX_ini_template.txt) にあります（ダミー値のみ）。

- `[Paste]` … ペーストメニューの定型文（`表示名=貼る文字`、改行は `\n`、`---` で区切り線）
- `[Files]` … ファイル操作メニューのファイル（`表示名=フルパス`）
- `[Settings]` … 使うエディタ、ダブルタップの速さ、DeepL API キー（任意）

`.gitignore` により、`AutoHotkeyUX_*.ini` は **Git に入らない**ようにしてあります。

## 翻訳について

- 既定では Google 翻訳の**非公式エンドポイント**（`translate.googleapis.com`）を使います。公式 API ではないため、**予告なく使えなくなる**ことがあります。利用は自己責任でお願いします。
- Google 翻訳が失敗したときだけ、ini の `[Settings]` に `DeepLApiKey=` があれば DeepL で翻訳します（無料版キーで可）。**API キーはパスワードと同じ**です。ini を他人に渡さないでください。
- 翻訳する文章は、Google（または DeepL）のサーバーに送信されます。機密情報の翻訳には使わないでください。

## プライバシーと注意

- コピーしたテキストは、スクリプトと同じフォルダの **`clip_history.txt` に平文で保存**されます。パスワードなどをコピーする場合は注意してください（KeePass・Bitwarden・1Password など、履歴に残さない指定を付けるソフトのコピーは記録しません）。`clip_history.txt` も `.gitignore` 済みです。
- エラーログは `%TEMP%\AutoHotkeyUX.log` に出ます。
- キーボードフックを使うため、セキュリティソフトが反応することがあります。ソースは1ファイルなので、中身を確認してから使ってください。

## メンテナンスについて（重要）

このリポジトリは「**こういうことができる**」という**アイデア・参考実装**として公開しています。

- 作者の環境（Windows 11・日本語環境）でしか確認していません。
- **サポート、質問への回答、Issue / Pull Request への対応は約束しません。**
- 自由に fork して、ご自身の環境に合わせて改造してください。

## ライセンス

[The Unlicense](LICENSE)（パブリックドメイン相当。自由に使ってかまいません。無保証です）。

ただし、別途導入する [NaturalVoiceSAPIAdapter](https://github.com/gexgd0419/NaturalVoiceSAPIAdapter) や AutoHotkey 本体は、それぞれのライセンスに従います。
