# Struis の全画面を SwiftUI で更新する

一覧の screens.py と同じ起動引数・テストデータを使う。画面ごとに独立した #Preview を作り、iPhoneとiPadサイズの画面ごとに独立したファイルを1つの検証プロジェクトに集約する。製品側のソースは書き換えない。利用者の操作中の端末、ロード画面の比較、注釈は維持する。

## 一覧を用意する

1. 3324 の /screens と配信中の /app.js を確認する。リポジトリの scripts/dev/preview に SwiftUI の表示機能を同梱している。swiftRefresh が見つからない場合は、旧版の一覧が動いていないか確認する。操作中の端末とタブを保護し、別の作業ツリーのサーバーを無断で停止しない。
2. CHECKOUT は製品の画面と scripts/dev/preview/screens.py および SimulatorFixtures.previewScreen を含む作業ツリー。VENDOR には同じ版の NativeOperations.xcframework を用意してある NativeRuntime/Vendor を指定する。インストール済みの端末や本体のビルドへの上書きは不要。
3. ~/Library/Caches/StruisPreview/swiftui/project.txt のパスにある gallery.json を確認する。checkout、画面キー、版が合えばそれを再利用する。初回・構成変更・一時フォルダ消失時は生成し、最後の出力の .xcodeproj の親を HOST_DIR とする。下のコマンドは Codex が実行する。

```sh
CHECKOUT="$(git rev-parse --show-toplevel)"
SKILL_DIR="$CHECKOUT/.agents/skills/ui-compare"
VENDOR="$CHECKOUT/NativeRuntime/Vendor"
python3 -B "$SKILL_DIR/scripts/swiftui_all.py" "$CHECKOUT" --vendor "$VENDOR"
```

出力の末尾にあるプロジェクトの親ディレクトリを `HOST_DIR` に指定し、次を実行する。初回は生成コマンドに `--register` を付けると登録まで行える。再開時は登録済みの場所を `HOST_DIR="$(cat ~/Library/Caches/StruisPreview/swiftui/project.txt)"` で取得できる。キャッシュの保存先を変更した場合は `STRUIS_PREVIEW_CACHE` をすべてのコマンドで揃える。

```sh
python3 -B "$SKILL_DIR/scripts/swiftui.py" register "$HOST_DIR"
```

登録時に全キーと端末・タイトルを一覧と照合する。端末に応じたシミュレータの現行画像をすぐ表示し、Xcodeから届いた画像と区別する。画像配信は127.0.0.1:3327限定。4時間使っていない場合は登録または配信コマンドで再開する。初回はXcodeのパッケージ解決と依存ビルドが必要。端末追加やシミュレータへの再インストールをしない。Xcodeの描画先は1種類だけを使う。iPad用は実アプリのiPad分岐と端末別テストデータを選び、820×1180ptの固定レイアウトとregularのサイズクラスで描く。iPadシミュレータの実表示とは区別する。キーボード、OSのシート、セーフエリアや操作は一覧のiPadで別途確認する。

## 指示を受けたら

- 対象の端末、画面キー、列を選ぶ。開いている比較は維持する。#swiftui/phone/on-result などのリンクへ直接移動できる。再描画は同じ画面をXcodeで作り直す。シミュレータを開くと、一覧用にインストール済みのアプリを操作できる。
- 本体の更新を取り込むときだけ下記の同期を行う。未反映の案を検出した場合は上書きしない。案ごとに変更差分を退避し、本体への反映は採用後に行う。生成先の strius/ 以下は検証専用。プレビュー用の環境変数の置換や生成ファイルを製品の差分に含めない。

```sh
python3 -B "$SKILL_DIR/scripts/swiftui_all.py" "$CHECKOUT" --sync "$HOST_DIR"
```

同期には数式の CSS・JavaScript、画像、フォントなどの同梱リソースも含む。ファイルの追加・削除があった場合や、旧版の生成先にリソースの記録がない場合は、未採用の差分を退避し、新しい検証プロジェクトを生成して登録し直す。

- 現行のまま base を描画し、対象ファイルの原本を検証プロジェクトの外に保存する。HOST_DIR 内で指摘箇所を編集し、A を描画して変更内容を退避する。原本に戻して B を編集・描画し、B も退避して原本に戻す。列の名前は画像の保存先を決める。ソースの切り替えは自動では行われない。別の案の編集中に「再描画」を押すと現行列にその案が入るので注意する。
- 下例は B 案。端末は phone または pad、列は base、A、B。コマンドは Xcode の RenderPreview を使い、対象名と端末・縦横比を検査してから、その列だけを差し替える。比較画面で結果が自動更新される。必要な1枚の確認を全件撮影・別端末・フルテスト待ちにしない。

```sh
python3 -B "$SKILL_DIR/scripts/swiftui.py" --render phone on-result B
```

- Xcode連携ツールを直接使う場合は gallery.json の screens[key].path（pad は tabletPath）と index を使い、preferredRenderDestination は iPhone 18 Pro、displayMode は interactive、snapshotDelay は swiftui_render.py の delay を参照する。初回に時間がかかる場合は XcodeOpenWorkspace と RenderPreview を分け、既存のワークスペースを使う。取得した snapshot.path を目視し、手動配信する場合は次を実行する。

```sh
python3 -B "$SKILL_DIR/scripts/swiftui.py" phone on-result B "$SNAPSHOT"
```

- 再現データの違い、遷移途中、誤画面は掲載しない。履歴は ~/Library/Caches/StruisPreview/swiftui/端末/画面キー/history に残る。エラー時には直前の画像を維持し、ブラウザでの再描画失敗は同キャッシュ直下の last-error.txt で調べる。実際に表示された状態をCodex Appで確認する。実AI・認証・購入の結果として扱わない。
- 全体検証では一覧の両端末で選択肢とカードの一致、各ソースの画面キーとテストデータ、一致する配信画像をチェックする。Xcodeから新しく描いた件数と既存撮影分、指示から表示までの時間とXcodeの描画時間を分けて報告する。

## 画面の抜けを検出する

一覧の撮影完了後に `python3 -B "$SKILL_DIR/scripts/swiftui_check.py"` を実行する。端末を操作せず、生成ファイルと配信中の画像を照合する。画像の内容や操作は対象の画面を実際に開いて確認する。
