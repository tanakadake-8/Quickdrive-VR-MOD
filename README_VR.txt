================================================================================
  Quickdrive VR MOD (OpenXR) v1.8.0  -  Quick Install Guide (JP / EN)
================================================================================

[日本語 / Japanese]

■ インストール方法（2ステップ）
1. この ZIP の中身をすべて Quickdrive のインストールフォルダ（Quickdrive.exe が
   あるルートフォルダ）にそのまま解凍・コピーします。
   例: C:\Program Files (x86)\Steam\steamapps\common\Quickdrive\
   ※ ゲーム本体（Quickdrive.exe / Quickdrive.pck）は一切改変しません。

2. Steam ライブラリで「Quickdrive」を右クリック → プロパティ → 一般 →
   「起動オプション」の入力欄に、以下の 1 行をそのまま貼り付けます：

       cmd /c vr_wrapper.bat %command%

■ VR / 非VR の切り替え方
Steam の「選択中の起動オプション」（または「ゲーム開始時に確認」ポップアップ）で選ぶだけです：
  - Force Vulkan をプレイ            → VR モード (OpenXR) で起動
  - Quickdrive をプレイ              → 非VR（通常）モードで起動
  - Force DirectX 12 をプレイ        → 非VR（DirectX 12）モードで起動
  - Safe mode をプレイ               → 非VR（セーフモード）で起動

■ 主な操作（VR モード時）
  - コントローラー操作 : 非VR の標準バインドと 1:1 同一
                         （Steam Frame View ボタン = リスタート / 車のリセット）
  - メニューレーザー   : 右 VR コントローラーをメニューに向けて右トリガーでクリック
  - 正面方向リセンター : L3 + R3 同時押し / キーボード F1 または Home
  - ホライゾンロック   : F3（ソフト水平 70% / フル水平 100% / 車体固定 0%）
  - VR HUD 表示切替    : F4（車体固定 / 頭追従 / 非表示）
  - ドライバー表示切替 : F5
  - HUD 距離調整       : F6（近く）/ F7（遠く）
  - 視点位置の微調整   : テンキー 8/2/4/6/+/-（または Ctrl + 矢印 / PgUp / PgDn）
                         テンキー 5（または Ctrl + Home）で初期位置にリセット

■ アンインストール方法
  override.cfg / vr_wrapper.bat / toggle_vr_mod.bat / README_VR.txt / mods フォルダ
  を削除するだけで完全に元に戻ります（起動オプションも空欄に戻してください）。


--------------------------------------------------------------------------------

[English]

■ Installation (2 Steps)
1. Extract all files from this ZIP directly into your Quickdrive root folder
   (the folder containing Quickdrive.exe).
   Example: C:\Program Files (x86)\Steam\steamapps\common\Quickdrive\
   * Completely non-destructive: Quickdrive.exe and Quickdrive.pck are untouched.

2. In Steam, right-click "Quickdrive" -> Properties -> General -> Launch Options,
   and paste this single line:

       cmd /c vr_wrapper.bat %command%

■ Switching Between VR and Non-VR
Simply choose from Steam's Launch Option dropdown (or "Ask when starting game"):
  - Play Force Vulkan               -> Launch in VR Mode (OpenXR)
  - Play Quickdrive                 -> Launch in Non-VR Mode
  - Play Force DirectX 12           -> Launch in Non-VR Mode (DirectX 12)
  - Play Safe mode                  -> Launch in Non-VR Safe Mode

■ Controls (VR Mode)
  - Controller Bindings : 1:1 vanilla non-VR bindings
                          (Supports Steam Frame Controllers, Oculus Touch, Generic & Xbox pads;
                           View / Back button = Restart / Reset Car)
  - Menu Laser Pointer  : Point right VR controller at menus + Right Trigger to click
  - Recenter Direction  : Press L3 + R3 together, or press F1 / Home
  - Horizon Lock        : F3 (Soft 70% / Full 100% / Car-Locked 0%)
  - VR HUD Mode         : F4 (Car-Fixed / Head-Follow / Hidden)
  - Toggle Driver Model : F5
  - HUD Distance        : F6 (closer) / F7 (farther)
  - Camera Position     : Numpad 8/2/4/6/+/- (or Ctrl + Arrows / PgUp / PgDn)
                          Numpad 5 (or Ctrl + Home) to reset to default

■ Uninstall
  Delete override.cfg, vr_wrapper.bat, toggle_vr_mod.bat, README_VR.txt, and the
  mods/ folder, and clear Steam's Launch Options.

For full details, see mods/README_VR.md.
