# Quickdrive VR MOD (OpenXR) v1.8.0

Steam版 **Quickdrive**（Godot Engine 4.7.2）をゲーム本体（`.exe` / `.pck`）を一切改変せずに OpenXR で VR 化する非破壊 MOD です。  
Non-destructive OpenXR VR MOD for Steam **Quickdrive** (Godot Engine 4.7.2).

---

## 主な特徴 / Features
- **完全非破壊・ポータブル構成**：任意のドライブ・インストールパスでそのまま動作（絶対パス設定不要）
- **位置固定 3DoF VR 視点**：頭の位置にかかわらず非VR準拠の最適視点（わずかに前方へ調整済み）に固定し、頭の向き（回転）のみを HMD とリンク。車内固定シェーダー（`seat_clip`）も VR 中は自動無効化され、頭を傾けても車体が傾きません
- **Steam 起動オプションで VR / 非VR 切替**：Steam の標準起動選択（`Force Vulkan`＝VR、その他＝非VR）に統合
- **非VR準拠コントローラー＆メニューレーザー**：Steam Frame Controllers（View＝リスタート / ABXY / D-pad / LB・RB バンパー対応）、Oculus Touch、Generic VR コントローラー、Xbox ゲームパッドに対応。メニュー画面では右コントローラーのレーザーポインターで直接クリック可能
- **酔い軽減ホライゾンロック＆快適化設定**：ソフト水平 70%（デフォルト）/ フル水平 100% / 車体固定 0% 切替、HUD 距離・位置調整、設定自動保存

---

## 導入手順 / Installation

1. **[Releases](../../releases/latest)** ページから最新の `Quickdrive_VR_MOD_v1.8.0.zip` をダウンロードし、**Quickdrive のルートフォルダ**（`Quickdrive.exe` がある場所）にそのまま解凍します。
2. Steam で **Quickdrive を右クリック → プロパティ → 一般 → 起動オプション** に以下の 1 行を貼り付けます：
   ```text
   cmd /c vr_wrapper.bat %command%
   ```
3. 起動時に **「Force Vulkanをプレイ」** を選ぶと VR モード、**「Quickdriveをプレイ」** 等を選ぶと通常の非VRモードで起動します。

> **OpenXR ランタイムについて**
> - SteamVR をアクティブランタイムにしている場合、SteamVR 未起動なら自動で SteamVR を立ち上げてヘッドセット接続を待機します。
> - Meta Quest Link / Virtual Desktop (VDXR) 等がアクティブランタイムの場合は、SteamVR を挟まずそのまま OpenXR で起動します。

---

## コントローラー操作 / Controller Bindings（非VR標準と 1:1 同一）

### メニューレーザー操作
- メニュー表示中に **右 VR コントローラーをメニュー画面へ向ける** とレーザーとカーソルが表示されます。
- **右トリガー** でクリックできます。走行中はレーザーが自動で消え、右トリガーは 100% アクセル専用になります。

### ボタン対応表
| コントローラー操作 | 機能（非VR標準バインド） |
|---|---|
| 左スティック | ステアリング / メニュー移動 |
| 右スティック | 右スティック |
| 左トリガー / 右トリガー | ブレーキ・バック (LT) / アクセル (RT)・メニューレーザー決定 |
| A / B / X / Y | 決定 / 戻る・ポーズ / ビーム・リプレイ一時停止 / カメラ視点切替 |
| 十字キー（D-pad） | メニュー移動 / ウインカー・ハザード・ワイパー |
| LB / RB バンパー（またはグリップ） | クラクション (LB) / パッシング (RB) |
| View ボタン（Touch は左 Menu） | **リスタート / 車のリセット (`Back`)** |
| Menu ボタン | `Start` |
| **`L3 + R3` 同時押し** | **VR 正面方向リセンター** |

---

## キーボード・ホットキー / Keyboard Shortcuts

| キー | 機能 |
|---|---|
| `F1` / `Home` | VR 正面方向リセンター |
| `F2` | VR モード ON / OFF 切替 |
| `F3` | ホライゾンロック切替（Soft 70% / Full 100% / Car-Locked 0%） |
| `F4` | VR HUD モード切替（車体固定 / 頭追従 / 非表示） |
| `F5` | ドライバーモデル表示切替 |
| `F6` / `F7` | VR HUD 距離（近く / 遠く） |
| `テンキー 8/2, 4/6, +/-`（または `Ctrl + 矢印 / PgUp / PgDn`） | 視点位置の手動微調整 |
| `テンキー 5`（または `Ctrl + Home`） | 視点オフセットを初期値にリセット |

※ 設定は `%APPDATA%\Godot\app_userdata\Quick Drive\quickdrive_vr_config.cfg` に自動保存されます。

---

## アンインストール / Uninstall
ゲームフォルダから以下のファイル・フォルダを削除し、Steam の起動オプションを空欄に戻してください：
- `override.cfg`
- `vr_wrapper.bat`
- `toggle_vr_mod.bat`
- `README_VR.txt`
- `mods/`
