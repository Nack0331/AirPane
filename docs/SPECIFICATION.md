# AirPane 仕様書

## 1. 概要

`AirPane` は、Sidecar 非対応の旧 iPad（iPadOS 15.x 等）を、ケーブルレスかつ iPad 側ネイティブアプリ（Xcode 署名）不要で macOS の拡張ディスプレイとして利用するシステムである。

- **アプリ名 / Bundle ID**: `AirPane`（`dist/AirPane.app` / `local.airpane`）
- **実行バイナリ / SwiftPM パッケージ名**: `ipad-air2-display`（現時点の `Package.swift` / `CFBundleExecutable`）
- **想定用途**: Gemini チャット、Web サイト閲覧、補助モニター表示
- **利用前提**: 同一ローカルネットワーク（Wi-Fi / LAN）上の個人利用

## 2. システム構成

```mermaid
flowchart LR
  subgraph Mac["macOS Host (AirPane)"]
    VD["VirtualDisplayBridge\n(CGVirtualDisplay)"]
    SC["ScreenCapturer\n(ScreenCaptureKit / NV12)"]
    WR["WebRTCStreamer\n(VideoToolbox H.264)"]
    MJ["MJPEGServer\n(HTTP / WebSocket / MJPEG)"]
    IN["InputInjector\n(CGEvent)"]
    MB["MenuBarApp\n(NSStatusBar / QR)"]
    DC["DisplayController"]
    DC --> VD
    DC --> SC
    DC --> WR
    DC --> MJ
    DC --> IN
    MB --> DC
    SC --> WR
    SC --> MJ
    MJ --> WR
    MJ --> IN
  end

  subgraph iPad["iPad (iPadOS 15+ Safari)"]
    UI["ViewerHTML\n(Standalone Web App)"]
    VID["WebRTC H.264\n(HW Decode)"]
    IMG["MJPEG Fallback"]
    UI --> VID
    UI --> IMG
  end

  WR -- "SRTP (H.264)" --> VID
  MJ -- "HTTP /offer, /, /manifest.webmanifest" --> UI
  MJ -- "HTTP /stream (MJPEG)" --> IMG
  UI -- "WebSocket /ws (Touch JSON)" --> MJ
```

## 3. 動作環境・依存関係

| 項目 | 要件 / 内容 |
| :--- | :--- |
| ホスト OS | macOS 13 以上（ビルド検証環境: macOS 27.3 / arm64） |
| 開発ツール | Swift 5.9+（ビルド検証環境: Swift 6.4.4 / Xcode） |
| クライアント | Sidecar 非対応の旧 iPad（検証環境: iPad Air 2 / iPadOS 15.8.x Safari） |
| 外部依存 | `stasel/WebRTC` `159.0.0`（`WebRTC.xcframework`） |
| 使用フレームワーク | `CoreGraphics`, `CoreImage`, `CoreMedia`, `CoreVideo`, `ScreenCaptureKit`, `Network`, `AppKit`, `ApplicationServices`, `CryptoKit` |

## 4. モジュール構成

| パス | 責務 |
| :--- | :--- |
| `Sources/CGVirtualDisplayBridge/` | 非公開 API `CGVirtualDisplay` の Objective-C ラッパー（9.7 インチ 4:3 相当の物理サイズ設定） |
| `Sources/IPadDisplayServer/AppConfig.swift` | CLI 引数パース、バリデーション、解像度プリセット（`DisplayPreset`）定義 |
| `Sources/IPadDisplayServer/VirtualDisplay.swift` | `VirtualDisplayBridge` の Swift ラッパーおよびライフサイクル管理 |
| `Sources/IPadDisplayServer/ScreenCapturer.swift` | `ScreenCaptureKit` による仮想ディスプレイの NV12 キャプチャと、MJPEG 要求時のみの JPEG 変換 |
| `Sources/IPadDisplayServer/WebRTCStreamer.swift` | VideoToolbox H.264 優先エンコード、Vanilla ICE シグナリング、SDP 並び替えによる H.264 優先化 |
| `Sources/IPadDisplayServer/MJPEGServer.swift` | `Network.framework`（`NWListener` / `TCP_NODELAY`）上の HTTP / WebSocket / MJPEG サーバー |
| `Sources/IPadDisplayServer/WebSocketProtocol.swift` | RFC 6455 準拠のハンドシェイク鍵生成およびマスク付きテキストフレーム解析 |
| `Sources/IPadDisplayServer/InputInjector.swift` | 正規化座標（`0.0〜1.0`）の `CGDisplayBounds` マッピングと `CGEvent` 発火 |
| `Sources/IPadDisplayServer/DisplayController.swift` | 各コンポーネントの起動・停止・プリセット切替の一元管理 |
| `Sources/IPadDisplayServer/MenuBarApp.swift` | `NSStatusBar` UI、URL コピー、`CIQRCodeGenerator` による QR 表示、プリセット切替 |
| `Sources/IPadDisplayServer/ViewerHTML.swift` | iPadOS 15 Safari 向け全画面 UI、WebRTC/MJPEG 再生、メトリクス HUD、タッチ入力送信 |
| `Sources/IPadDisplayServer/NetworkAddress.swift` | `getifaddrs` によるローカル IPv4 アドレス取得（`en0` 優先） |
| `Sources/IPadDisplayServer/main.swift` | エントリポイント（CLI モード / `--menubar` モード分岐、シグナル終了処理） |
| `scripts/build-app.sh` | リリースビルド、`WebRTC.framework`・アイコン同梱、`Info.plist` 生成（`AirPane.app` / `local.airpane` / 実行ファイル `ipad-air2-display`）、アドホック署名（`codesign`） |
| `scripts/generate-icon.swift` | CoreGraphics / AppKit によるアプリアイコン PNG / ICNS 生成スクリプト |
| `assets/` | `app-icon.png`（1024×1024）および `AppIcon.icns` |
| `Tests/IPadDisplayServerTests/AppConfigTests.swift` | 設定解析、HTTP ヘッダ解析、座標変換、WebSocket、SDP 並び替えの単体テスト |

## 5. 機能仕様

### 5.1 仮想ディスプレイ

- `CGVirtualDisplay` を使用し、macOS WindowServer に 4:3 の仮想ディスプレイを登録する（物理サイズ近似: `197mm × 148mm`）。
- 既定名: `iPad Air 2`（`--name` で変更可能）。
- プロセス終了または「停止」操作時に `invalidate()` で即座に破棄される。

### 5.2 映像キャプチャ・配信

- **キャプチャ形式**: `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`（NV12）、`showsCursor = true`、`queueDepth = 2`（低遅延優先）。
- **省リソース & 初期フレーム保持**: WebRTC ピアが 0 台かつ MJPEG クライアントが 0 台のときはフレーム処理をスキップする。WebRTC 視聴時は JPEG エンコードを実行しない。静止画面（`.idle`）中も直近 `CVPixelBuffer` を 0.5 秒ごとに WebRTC へ再送し、新規接続時の無表示を防ぐ。
- **WebRTC（既定）**:
  - コーデック優先度: `H.264`（`H264PreferredEncoderFactory` + Answer SDP の `m=video` 並び替え）。
  - 劣化方針: `RTCDegradationPreference.maintainResolution`（文字の鮮明さ優先）。
  - シグナリング: Vanilla ICE（`iceServers: []`、ICE gathering 完了待機タイムアウト: サーバー側 1.5 秒 / クライアント側 1.2 秒）。新規接続時は古いピアを閉じて残骸セッションを防止。
- **MJPEG（フォールバック）**:
  - `multipart/x-mixed-replace; boundary=frame` で送信。
  - 最新 JPEG パケットをキャッシュし、新規接続直後に即座に 1 枚返却する。
  - クライアントごとに送信中フラグを保持し、未送信フレームを最新フレームで上書きすることで遅延蓄積を抑止する。

### 5.3 タッチ入力逆送

- 同一ポート上の WebSocket（`GET /ws`）で JSON イベントを受信し、`CGDisplayBounds(displayID)` 上の座標に変換して `CGEvent` を送信する。
- クライアント側では `object-fit: contain` のレターボックスを除いた映像描画領域を基準に `0.0〜1.0` へ正規化する。
- `AXIsProcessTrusted()` が `false` の場合は警告ログを出力し、プロセスを落とさず入力処理をスキップする。

| `type` | 必須 / 主なフィールド | Mac 側動作 |
| :--- | :--- | :--- |
| `click` | `x`, `y` | `mouseMoved` → `leftMouseDown` → `leftMouseUp` |
| `down` | `x`, `y` | `leftMouseDown` |
| `drag` | `x`, `y` | `leftMouseDragged` |
| `up` | `x`, `y` | `leftMouseUp` |
| `move` | `x`, `y` | `mouseMoved` |
| `scroll` | `dx`, `dy`（任意で `x`, `y`） | `mouseMoved`（座標指定時）→ ピクセル単位 `scrollWheelEvent2Source` |

### 5.4 メニューバーアプリ

- `LSUIElement = true` で Dock 非表示の常駐アプリとして動作する。`.app` バンドルを引数なしで起動した場合は自動的にメニューバーモードになり、前回選択した解像度プリセット（`UserDefaults`）を復元する。
- 提供機能: 稼働状態・接続数表示、アクセシビリティ権限状態・許可リクエスト（`AXIsProcessTrustedWithOptions`）、接続 URL コピー、QR コード表示ウィンドウ、開始/停止、解像度プリセットの動的切替（`UserDefaults` 永続化・WebSocket `reload` 通知。クライアントは `ws` 接続時にも `/health` を確認し差分があれば自動再読み込み）、終了（`⌘Q`）。

## 6. HTTP / WebSocket エンドポイント仕様

| Method | Path | Content-Type | 内容 |
| :--- | :--- | :--- | :--- |
| `GET` | `/` または `/index.html` | `text/html; charset=utf-8` | iPad Safari 向けビューア HTML |
| `GET` | `/manifest.webmanifest` | `application/manifest+json; charset=utf-8` | スタンドアロン全画面表示用 Web App Manifest（`name` / `short_name`: `AirPane`） |
| `GET` | `/apple-touch-icon.png` | `image/png` | iPad ホーム画面追加用アイコン（1024×1024） |
| `GET` | `/health` | `application/json` | 稼働状態（`status`, `mode`, `displayId`, `width`, `height`, `fps`, `bitrateKbps`, `webrtcPeers`, `mjpegClients`） |
| `GET` | `/stream` | `multipart/x-mixed-replace; boundary=frame` | MJPEG ストリーム配信 |
| `POST` | `/offer` | `application/json` | WebRTC SDP Offer を受信し、Answer（`{"type":"answer","sdp":"..."}`）を返却 |
| `GET` | `/ws` | WebSocket (RFC 6455) | タッチ入力イベント JSON 受信、プリセット切替時の `{"type":"reload"}` 送信 |

## 7. CLI オプション & プリセット

### オプション

| オプション | 既定値 | 範囲 / 説明 |
| :--- | :--- | :--- |
| `--menubar` | `false` | macOS メニューバー常駐モードで起動 |
| `--mode <mode>` | `webrtc` | 既定配信モード（`webrtc` / `mjpeg`） |
| `--width <px>` | `1280` | 仮想ディスプレイ横幅（`320〜4096`） |
| `--height <px>` | `960` | 仮想ディスプレイ縦幅（`240〜3072`） |
| `--fps <n>` | `60` | 目標フレームレート（`1〜60`） |
| `--bitrate <kbps>` | `8000` | WebRTC H.264 最大ビットレート（`500〜40000`） |
| `--quality <f>` | `0.65` | MJPEG 圧縮品質（`0.1〜1.0`） |
| `--port <n>` | `8080` | HTTP / WebSocket 待ち受けポート（`1〜65535`） |
| `--name <text>` | `iPad Air 2` | システム設定上のディスプレイ名（空不可） |
| `--hidpi` | `false` | 2x HiDPI バッキングスケール有効化 |
| `--no-input` | `false` | タッチ入力逆送を無効化 |
| `-h`, `--help` | - | ヘルプ表示 |

### 内蔵解像度プリセット（`DisplayPreset.all`）

| プリセット名 | 解像度 | FPS | 最大ビットレート |
| :--- | :--- | :--- | :--- |
| `1024 × 768 (Fast)` | `1024×768` | `60` | `6000 kbps` |
| `1280 × 960 (Smooth)` | `1280×960` | `60` | `8000 kbps` |
| `1536 × 1152 (Balanced)` | `1536×1152` | `30` | `10000 kbps` |
| `2048 × 1536 (Sharp)` | `2048×1536` | `30` | `18000 kbps` |

## 8. 既知の制約・セキュリティ上の前提

- 認証・TLS は持たないため、信頼できる同一ローカルネットワーク上でのみ使用すること。
- 非公開 API（`CGVirtualDisplay`）を使用しているため、将来の macOS メジャーアップデートで仕様変更される可能性がある。
- iPadOS 15 Safari は通常のタブ上でページ全体の Fullscreen API に制限があるため、完全全画面表示には「ホーム画面に追加」による standalone 起動が必要。
- ビルドスクリプトはアドホック署名（`codesign --sign -`）を使用する。再ビルド後に macOS TCC の再許可が必要になる場合がある。

## 9. テスト仕様

`swift test` で以下 10 件の単体テストを実行する（`Tests/IPadDisplayServerTests/AppConfigTests.swift`）。

- 既定設定の妥当性
- 全 CLI オプションのパース
- `--help` / `-h` の `nil` 返却
- 不正引数・範囲外値のエラー送出
- HTTP メソッド・パス・`Content-Length` 抽出
- 正規化座標のディスプレイ境界クランプ・変換
- RFC 6455 `Sec-WebSocket-Accept` 算出（標準テストベクタ一致）
- マスク付き WebSocket テキストフレームのデコード
- サーバー送信 WebSocket テキストフレームのエンコード・デコード往復
- SDP `m=video` 行の H.264 優先並び替え
