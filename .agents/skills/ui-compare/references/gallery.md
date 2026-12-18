# 画面一覧の生成

## 入力を用意する

対象アプリ名、画面キー、分類、表示名、端末別の起動条件と画像を集める。画面数や分類名は対象アプリから決める。端末ごとに対応する画面だけを登録する。データの取得、認証、課金、送信が必要な場面は開発用の隔離されたデータを使う。テストデータであることは報告する。製品と無関係な画像を補完に使わない。

### 既存のStruis形式のサーバーから生成

元の一覧にない比較を足したい場合や、別の作業場所で一覧を再生成する場合に使う。既存のURL・タブは維持する。以下のコマンドは登録済みの実画像と画面定義を新規フォルダへ取得し、元のサーバーに操作を委ねる。元のサーバーは起動したままにする。

```bash
WORK="$(mktemp -d)"
python3 -B "$SKILL_DIR/scripts/collect.py" "$WORK/gallery" --source http://localhost:3324
python3 -B "$SKILL_DIR/scripts/gallery.py" "$WORK/gallery/gallery.json" --port 0
```

収集対象は `GET /screens` が `key, group, title, only, images` の配列を返すStruis形式。画像は `GET /<device>/<key>` のJPEG。取得後に追加撮影した画像は該当ファイルだけ差し替える。元の比較案は別管理なので必要な案を下記の形式で加える。

SwiftUI で作った同じ画面の 3 列を使う例。対象の端末とキーに置き換えて、すべての画像を用意してから実行する。しおりを引き継ぐときは同じフォルダとポートを使う。

```sh
SCENE=phone/signIn
SOURCE="${STRUIS_PREVIEW_CACHE:-$HOME/Library/Caches/StruisPreview}/swiftui/$SCENE"
DEST="$WORK/gallery/variants/$SCENE"
mkdir -p "$DEST"
cp "$SOURCE/base.png" "$DEST/0-現行.png"
cp "$SOURCE/A.png" "$DEST/A-案1.png"
cp "$SOURCE/B.png" "$DEST/B-案2.png"
python3 -B "$SKILL_DIR/scripts/gallery.py" "$WORK/gallery/gallery.json" --port 0
```

### 新しいアプリから生成

1. 画面と状態の候補をルート定義、SwiftUIの遷移先、モーダル、初回設定、権限、結果画面、プレビュー、テスト起動引数から収集する。部品単体を独立した画面として数えない。アプリを起動して対応関係を確かめる。
2. Webならローカル開発サーバーの実ルートと再現用データを使う。iOSなら開発ビルドで画面キーからテスト用状態を復元できるようにする。既存のテスト起動引数やDebug限定のルーターを優先する。未対応時は依頼範囲で必要な起動経路を用意する。認証情報や実ユーザーの記録を含めない。
3. 端末ごとに同じ状態を一つずつ開き、描画完了後に実画像を撮る。Webではプロジェクトのブラウザテストや許可されたプレビュー機能、iOSでは指定の専用端末で `xcrun simctl io "$UDID" screenshot --type=jpeg "$OUTPUT"` を使用できる。画面キーと画像を紐付ける。画像は専用フォルダ内の相対パスにする。
4. そのフォルダにCodexが `gallery.json` を生成する。次は形式の例。実際のキー、URL、寸法、名称、画像を使用する。

```json
{
  "name": "アプリ名",
  "devices": {
    "phone": {"label":"iPhone","width":402,"height":874},
    "pad": {"label":"iPad","width":820,"height":1180}
  },
  "screens": [
    {"key":"results","group":"採点と解説","title":"ページの結果","views":{
      "phone":{"image":"phone/results.jpg","url":"http://localhost:3000/results"}
    }}
  ]
}
```

`views` は端末キーごとに指定する。ローカルのWebルートを埋め込む場合は各端末に `url` を設定する。画面内で操作可能なことを実際に確かめる。端末表示を別サーバーに委ねる場合は、最上位に `"bridge":"http://localhost:ポート番号"` を指定し、対象の `url` を省く。既存の端末表示がない場合、専用のローカル開発サーバーを用意し、以下の契約を満たす。

- `POST /open/<device>/<key>` で許可済みの端末と場面を照合し、事前に決めた起動引数とデータで起動する。表示準備後に `{"url":"http://localhost:端末表示ポート/"}` を返す。アプリを操作できるシミュレータの配信URLを使う。
- `POST /release` でそのタブの操作権のみを解放する。両経路ともループバック、Origin、`X-Struis: preview` と `X-Struis-Tab` を確認する。外から任意のコマンド・環境変数を受け取らない。
- 操作中は同じ端末の撮影を休止する。連続して開いた場合は後の要求を優先し、古い要求は204で終了する。端末側を動かせない場合は未検証の理由を伝える。

```bash
python3 -B "$SKILL_DIR/scripts/gallery.py" "$WORK/gallery/gallery.json"
```

既定は `http://localhost:3324/`。別のサービスが使っているときは止めずに `--port 0` で空きポートを使う。定義を変更した場合は専用の一覧サーバーだけを再起動する。画像・案の差し替えは自動反映される。URLを開いたまま、画面の操作とフィルターの復元を試す。

## 現行と2案を一覧の「比較」へ追加する

`gallery.json` と同じ階層の `variants/<端末キー>/<画面キー>/` に `0-現行.jpg`、`A-短い名前.html`、`B-短い名前.html` を置く。記号は固定し、案を増やすときはC以降を使う。拡張子は jpg、jpeg、png、webp、html に対応。現行とA・Bを揃えると、その端末の「比較」に現れる。画面を開いた状態ではその画面だけが対象になる。

各案には実画像または自作の静的HTML断片を使う。CSS・SVG・data URIを埋め込み、外部参照・スクリプト・リダイレクトは入れない。CSSアニメーションを使うとき、経過秒を表示するなら `<time data-seconds></time>` を置く。時間は比較用。しおりは同一ブラウザ、オリジン、設定パス、端末、場面に紐付く。前版はページを開いている間だけ残るため、残したい版のソースは別途保存する。

比較だけを求められた場合は `$SCENES_DIR/<画面名>/` に同じ案を揃え、`python3 -B "$SKILL_DIR/scripts/compare.py" "$SCENES_DIR" --size 402x874 --seconds 12` を使える。静止画なら秒数を省く。レスポンシブなHTMLでは複数の `--size` を渡せる。静止画像を別端末の実画面の代用にしない。
