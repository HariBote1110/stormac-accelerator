# StorMac Accelerator

Stormworks を Mac（Apple Silicon）で快適に動かすための統合ブースターアプリ。
最適化ライブラリとフレーム生成を、ひとつのネイティブアプリにまとめました。

## 機能

- **フレーム生成**: RIFE v4.25 Lite（CoreML）による補間フレーム生成。バックエンドは ANE / GPU を切替可能
- **最適化ライブラリ**: `libsw_mac_opt`（mimalloc 同梱）による描画・メモリまわりの最適化
- **プリセット**: ネイティブ60 / ANE 60fps / 完全無劣化 / カスタム
- **グローバルホットキー**（アクセシビリティ権限不要、Carbon ベース）
  - `Option + Shift + F`: フレーム生成 ON/OFF
  - `Option + Shift + B`: ANE ⇔ GPU バックエンド切替

## 動作環境

- macOS 14 以降
- Apple Silicon

## ビルド

依存プロジェクトを隣のフォルダに用意してから `make` してください。

```
~/GitHub/
├── stormac-accelerator/   ← このリポジトリ
├── stormworks-mac-opt/    ← 最適化ライブラリ（libsw_mac_opt / libmimalloc）
└── stormworks-mac-fg-poc/ ← フレーム生成（libsw_gl_capture / sw_metal_helper / RIFE モデル）
```

```sh
make          # 依存のビルド + アプリのビルド
make install  # /Applications へインストール
```

## 構成

- `src/main.swift` — アプリ本体（SwiftUI）
- `Info.plist` — バンドル情報（`com.yuki.stormac-accelerator`）
- `scripts/make_icon.py` — アイコン生成
- `Makefile` — ビルド定義

## 沿革

旧名「Stormworks Mac Booster」から **StorMac Accelerator** に改名（2026-12-20）。
