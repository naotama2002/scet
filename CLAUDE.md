# scet（アプリ名 Shot）開発メモ（Claude 向け）

自作の macOS スクリーンショット＋編集アプリ。Shottr の代わり。Linear の TSU-166。

## 守ること
- 外部と通信するコードを入れない（URLSession、Network、WebKit など）。`./scripts/check-no-network.sh` が通ること。
- 外部パッケージを足さない（Package.swift に dependencies を書かない）。
- 使う権限は画面収録だけ。アクセシビリティ・入力監視が要る作りにしない（自動スクロール、キー操作の送信などはしない）。
- 画面の文言は日本語。
- 公開リポジトリなので、秘密情報・個人情報をコミットしない。

## コマンド
- テスト: `swift test`
- ビルド: `swift build -c release`
- アプリにする: `./scripts/build-app.sh`（`INSTALL=1` で ~/Applications に入れて起動、`SIGN_IDENTITY` で署名を指定）

## 構成
- `Sources/ShotCore`: AppKit を使わない中核。変更したらテストを足す。
  - `Annotation.swift` 注釈と編集状態（座標はすべて元の画像の画素、左上原点）
  - `ScrollStitcher.swift` スクロール撮影のつなぎ合わせ、`EdgeFinder.swift` 定規と範囲の自動調整
- `Sources/Shot`: メニューバーアプリ。
  - `AreaSelector` 画面を止めて範囲・ウィンドウを選ぶ、`CaptureCoordinator` 撮影の入口と撮ったあとの処理
  - `EditorDocument` 編集の状態と取り消し、`CanvasView` 表示とマウス操作、`Renderer` 描画（表示と書き出しで共通）
