# AirPane

Sidecar 非対応の旧 iPad（iPadOS 15.x 等）を、ケーブルレス・アプリ署名不要で Mac の拡張ディスプレイとして利用するツールです。

- **Mac 側**: `CGVirtualDisplay` + `ScreenCaptureKit`（NV12）+ **`WebRTC`（VideoToolbox H.264）** + HTTP/WebSocket サーバー（`Network.framework`）+ タッチ入力逆送（`CGEvent`）+ メニューバー常駐 UI & QR コード
- **iPad 側**: Safari で URL を開くだけ（H.264 ハードウェアデコード + タッチ/スクロール操作）

## 使い方

### 1. メニューバーアプリとして使う（おすすめ）

```bash
open "/Users/msmt_k/Develop/AirPane/dist/AirPane.app"
```

メニューバーの iPad アイコンから以下を操作できます。
- 稼働状態・接続台数の確認 / 開始・停止
- 接続 URL のコピー / **QR コード表示**
- 解像度プリセットの動的切替（`1024×768` / `1280×960` / `1536×1152` / `2048×1536`）

再ビルドする場合：

```bash
cd /Users/msmt_k/Develop/AirPane
./scripts/build-app.sh
```

### 2. CLI として使う

※ 現時点の SwiftPM パッケージ / 実行バイナリ名は `ipad-air2-display` です。

```bash
cd /Users/msmt_k/Develop/AirPane
swift run -c release ipad-air2-display
```

### 必要な権限（初回のみ）

macOS の **システム設定 → プライバシーとセキュリティ** で、実行するアプリ（`AirPane.app` またはターミナル）に以下を許可してください。
- **画面収録**: 仮想ディスプレイの映像配信に必須
- **アクセシビリティ**: iPad からのタッチ・スクロール操作を使う場合に必須

## iPad 側の操作

画面右上の **`⋯` ボタン** で HUD を開閉できます。
- **操作モード切替**: `スクロール`（タップ=クリック、1本指/2本指スライド=スクロール）/ `ドラッグ`（選択・移動）/ `OFF`（閲覧専用）
- **配信モード切替**: `WebRTC H.264` ⇄ `MJPEG`
- **実測メトリクス**: 解像度・FPS・ビットレート

## 主なオプション

| オプション | 既定値 | 説明 |
| :--- | :--- | :--- |
| `--menubar` | `false` | macOS メニューバー常駐モードで起動 |
| `--mode` | `webrtc` | 既定の配信モード（`webrtc` または `mjpeg`） |
| `--width` | `1280` | 仮想ディスプレイの横解像度 |
| `--height` | `960` | 仮想ディスプレイの縦解像度 |
| `--fps` | `60` | フレームレート（1〜60） |
| `--bitrate` | `8000` | WebRTC H.264 最大ビットレート（kbps, 500〜40000） |
| `--quality` | `0.65` | MJPEG フォールバック時の JPEG 画質（0.1〜1.0） |
| `--port` | `8080` | HTTP / WebSocket サーバーポート |
| `--name` | `iPad Air 2` | システム設定に表示されるディスプレイ名 |
| `--hidpi` | `false` | 2x HiDPI モードを有効化 |
| `--no-input` | `false` | iPad からのタッチ入力逆送を無効化 |

## テスト

```bash
swift test
```

## ドキュメント

- [仕様書](docs/SPECIFICATION.md)
- [ユーザーマニュアル](docs/MANUAL.md)
