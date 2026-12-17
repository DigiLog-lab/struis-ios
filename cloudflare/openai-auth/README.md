# Struis 内部 TestFlight 用 WIF 発行サーバー

初回の目的は GitHub から Cloudflare に公開し、HTTPS の疎通を確認することです。初期設定では認証情報を発行しません。iOS の QR 経路は従来どおりです。

## Workers Builds

このディレクトリが main に入ってから、DigiLog-lab/struis-ios の main を選びます。

| 項目 | 値 |
| --- | --- |
| Project name | `struis-openai-auth` |
| Path | `/cloudflare/openai-auth` |
| Build command | 空欄 |
| Deploy command | `npx wrangler deploy` |
| API token | Cloudflare の自動作成を利用 |
| ビルド変数 | なし |

非本番ブランチのビルドは無効にします。デプロイ後に表示される workers.dev の URL に `/health` を付けると HTTP 200 と `{"service":"struis-openai-auth","status":"ok","enrollment":false}` が返ります。ルートは 404 です。D1 は作成も接続もしません。公開鍵取得と認証の POST は 503 を返します。

## ローカル検証

Node.js 24 で `npm ci`、`npm run check`、`npm test` を実行します。Wrangler の公開前ビルドを Miniflare で実行し、一時鍵と模擬の端末・購読をローカル D1 で検証します。Apple と OpenAI への接続は行いません。

## 自動更新を有効にする前に

- Apple の App Attest 初回検証、Sandbox 購読の署名・有効期限・失効の確認と端末の紐付けは未実装です。公開の端末登録 API はありません。検証済みデータだけを D1 の `DB` に登録できる仕組みを先に用意します。スキーマは migrations にあります。
- Worker 専用の RSA 署名鍵を実行時 Secret の `SIGNING_KEY` に限定します。PKCS#8 DER の Base64 を使います。秘密鍵・JWT・証明をログ、リポジトリ、ビルド変数に入れません。公開情報は `/.well-known/jwks.json` から取得します。
- HTTPS の `ISSUER` を Worker の origin と一致させ、iOS の固定 issuer と OpenAI の登録内容も一致させます。初回の workers.dev URL は疎通用です。検証専用の `PROVIDER_ID` とサービスアカウントの `ACCOUNT_ID`、権限・費用上限・レート制限・鍵の更新手順を確認します。
- iOS の自動更新経路と実機検証が必要です。この Worker に学習内容を送る処理はありません。

## 検証済み端末の再認証

1. `POST /v1/challenge` に device（32 バイトの端末鍵 ID の Base64URL、パディングなし）を渡します。チャレンジの期限は 60 秒です。
2. UTF-8 の `struis-wif-testflight-v1`、改行 LF、challenge の文字列を連結し、SHA-256 を App Attest の clientDataHash にします。`POST /v1/token` に device、challenge、assertion（CBOR の Base64）を渡します。両方とも JSON で上限は 2048 バイトです。
3. 署名を検証し、D1 でカウンター更新とチャレンジ消費を同時に行います。成功時は jwt、provider、account を返します。JWT の期限は最長 300 秒で、購読期限を超えません。

subscriptions.stopped を 1 にするとその購読の全端末、devices.stopped では該当端末の新規発行を停止します。発行済みの JWT や交換済みの OpenAI トークンの即時失効は保証しません。
