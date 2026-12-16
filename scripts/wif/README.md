# TestFlight で OpenAI WIF の疎通を確認する

この試験は、内部端末が短命の JWT を OpenAI に直接渡し、返された権限で固定の合成問題「2 + 3」を1回送れるかを調べる。学習画面の送信先は変わらない。Cloudflare、App Attest、StoreKit、購読単位の停止、一般配布の許諾は別の検証項目。これだけで本番へ進めない。

## 事前条件

- 自分が管理する検証専用の OpenAI プロジェクト、専用サービスアカウントを使う。既存の学習データを含むプロジェクトは使わない。対象モデル、Responses の生成に必要な範囲に制限し、無料残高と支出制限を確認する。権限や費用が未確認なら実送信しない。
- [公式の WIF 設定](https://developers.openai.com/api/docs/guides/workload-identity-federation) と [SDK の交換処理](https://github.com/openai/openai-python/blob/main/src/openai/auth/_workload.py) を参照。手動 JWKS、RS256、下記の issuer と audience が検証先で許可されることは未確認。issuer は手動登録用の識別子。ドメインの管理権限を確認し、自動検出は使わない。
- カメラのある VisionKit DataScanner 対応の内部端末と、画面共有・録画を止めた信頼できる PC を使う。鍵や JWT をチャット、GitHub、ログに貼らない。

## 検証用の PC

Python 3.11 以降と Tk がある環境でリポジトリ直下から実行する。

```sh
python3 -m venv /tmp/struis-wif-venv
/tmp/struis-wif-venv/bin/python -m pip install cryptography==50.0.0 qrcode==8.2
/tmp/struis-wif-venv/bin/python -m unittest discover -s scripts/wif -v
/tmp/struis-wif-venv/bin/python scripts/wif/probe.py
```

1. 発行画面を開いたまま OpenAI 管理画面に OIDC 発行元を登録する。表示される公開 JWKS のみを手動登録する。秘密鍵は起動ごとに変わり、ファイルに保存しない。
2. issuer は `https://wif-test.digiloglab.com`、audience は `https://api.openai.com/v1`、subject は `struis-testflight-probe`。この subject に限って専用のプロジェクトとサービスアカウントに対応付ける。広い権限で代用しない。
3. 発行画面に Identity provider ID、Service account ID、許可済みのモデル名を入力する。API キーを入力する場所はない。QR は5分以内でも再利用可能な認証情報。撮影、保存、共有しない。
4. 内部版の「設定 → 開発者向け → OpenAI 接続テスト」で QR を読み取る。「1問送る」を押すまでネットワーク送信しない。検証後は発行画面を閉じ、テスト用のルールと発行元を無効化し、使用量を確認する。既発行トークンの即時停止は保証されない。

## 結果の読み方

- 認証 HTTP エラーなら issuer、audience、公開鍵、subject、ID、端末時計を確認。認証が通っても有効期間が5分を超える場合はそこで停止する。
- 問題の送信 HTTP エラーならモデル、権限、残高を確認。429 や通信中断時に自動再試行はしない。料金が発生している可能性がある。
- 完了イベントと使用量を確認できた場合に認証時間、有効期間、回答の正誤、入出力とキャッシュのトークン数を表示する。原価や個別上限の検証は含まない。
- 終了は画面を閉じるだけ。通常の Claude と ChatGPT の選択は変更しない。
