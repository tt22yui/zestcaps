# ZestCaps

> **[简体中文](README.md) | English**

> v0.5.19 — [AGPL-3.0](LICENSE)

[![license](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

A macOS-style CapsLock input method switching tool: short-press to toggle between Chinese and English, long-press to toggle CapsLock. It also bundles everyday utilities such as an app launcher, an input state indicator, clipboard history, and screenshots (including scrolling capture and OCR). Built with AutoHotkey v2, portable and no installation required.

## Background

The CapsLock-based input method switching on macOS has always been a great experience, but there was no good equivalent on Windows. So I built this CapsLock input switching tool with the help of AI, and packed in handy daily utilities such as screenshot and clipboard history.

## Features

> Except for the CapsLock enhancement and the launcher hotkey, all other features are **off by default** on first run; enable them in the settings window as needed.

### 1. CapsLock Enhancement

- **Short press** (released within 0.3 s): switch between Chinese and English input methods
- **Long press** (hold over 0.3 s): toggle CapsLock on/off
- Regular windows get an IME message, so no synthetic keystrokes are injected. Browser-engine apps
  (WebView2 / Tauri / Electron, e.g. VS Code, zgit) handle input through TSF, where that message cannot
  change the real state — for those it automatically falls back to a real keystroke
  (`Ctrl+Space` by default; set `IME_TSF_TOGGLE_KEY` in `src\Config\Config.ahk` to use `Shift` instead)

### 2. Input State Indicator

- While the cursor is in a text-input context, shows the current input method state `中` / `英` / `A` in real time next to the cursor
- **Two detection channels**: regular windows read the true state through `WM_IME_CONTROL`; for WebView2 / Tauri
  windows without a classic IMM context, it reads the open/close bit of the **focused child window's own IME
  window** (same message, but it must be the child window — the top-level one is only a shadow that neither
  follows the real state nor accepts writes)
- **Remembers the input method per process** and restores it automatically when switching windows (windows of one process share a single state; tracking is by process name because window handles are unstable in WebView2/Tauri apps)
- State caching + repaint only on change, flicker-free and low resource usage
- Toggleable in the settings window (off by default)

### 3. Clipboard History (Ctrl+Shift+V)

- Press the hotkey to pop up the clipboard history window at the cursor's **lower right — exactly where the input-state indicator appears** (10 rows by default, scrollable when longer); the indicator hides while the window is open and comes back once it closes, so the two never overlap; **clicking a row pastes it as-is** (original format) back into the previous window
- Rows are numbered and highlight as a whole on hover; each row also offers two buttons: "paste as plain text" (strips formatting and leading/trailing whitespace) and "edit" (rewrite in place), both with hover tooltips
- The edit view stacks, top to bottom, a header (entry number + live character count) → a text card → an action bar: **edits are saved as you type** (there is no Save button, and closing the window does not lose them). The action bar's right side has "Back" (return to the list to keep browsing) and "Paste" (accent-colored: pastes the edited text back into the previous window). The card has inner padding and shows a scrollbar on its right when text overflows (draggable / click the track to page; auto-hidden for short text); the wheel and keyboard scrolling also work, plus `Ctrl+Enter` to paste and `Esc` to go back. Clearing the box only deletes the entry once you leave edit mode (so select-all-and-retype does not wipe it mid-way)
- Supports **pinning favorites**: pinned entries always stay on top, are excluded from the item limit, and are kept forever
- History is **stored as plain text** (at `Data\clipboard.txt`, UTF-8 without BOM) and restored across restarts
- The item limit defaults to 50 and is adjustable in the settings window (10–500); duplicates are automatically "moved to the top" instead of added again
- Supports **retention time** (`1 day / 3 days / 7 days / unlimited`, default `3 days`, adjustable in the settings window): regular entries older than the retention are cleaned up automatically at startup, on each new capture, and when the window opens; pinned entries are favorites kept forever (unaffected by the item limit or retention time)
- Text only; `↑`/`↓` move a highlighted selection, `Enter` pastes the selected entry, `Home`/`End` jump to the first/last, `PgUp`/`PgDn` page by screen, and the wheel only scrolls the view (the selection stays visible); closes on `Esc` or focus loss, and after 30 s of inactivity (edit mode ends the same way: content is already saved, so nothing is lost)
- Toggleable in the settings window (off by default)

### 4. Region Screenshot (F1)

- Gray translucent mask with a cut-out highlight on the selection + sky-blue border; hover to snap to windows, drag to select any rectangular region
- **Freeze frame**: the whole desktop (all monitors) is frozen the moment F1 is pressed; selection happens on the frozen image and the live view resumes immediately after confirming (built in and on by default)
- Double-click the selection to copy it to the clipboard and close, or annotate/save/pin/copy via the toolbar; `Esc` or right-click to cancel, auto-cancel on timeout
- After confirming, an **annotation editor** opens automatically: six tools — rectangle / arrow / ellipse / text / mosaic / pen — plus undo and clear, and copy/save/pin
- One-key **pin** (always-on-top, draggable, resizable from all four corners, top-right pin badge, no taskbar entry, right-click to close) with a soft fade/pop transition from editing, or copy/save as PNG
- Toggleable in the settings window (off by default)

### 5. Text Recognition (OCR)

- Click "文字识别" in the screenshot toolbar (present both in the selection phase and in the annotation editor): the selection phase recognises the selected area, the editor phase recognises the merged image; the result lands in an **editable** result window, so you can fix OCR mistakes before copying
- **Two engines**: the built-in `Windows.Media.Ocr` is the default (zero footprint, offline, nothing to install); unzip RapidOCR-json into `Runtime\Ocr\` and it is preferred automatically (model + runtime ≈ 30 MB, **not committed** — the portable build stays small)
- If the external module fails or times out (8 s), it falls back to the system engine; the final failure reason is shown in a dialog instead of failing silently
- When the system has no Chinese language pack, the result window warns at the top that Chinese text may be dropped entirely (the system engine only recognises Latin letters and digits in that case)
- Chinese output drops the per-character spaces the system engine inserts ("截 图 工 具" → "截图工具"); spaces between Chinese and English are kept
- Engine choice and related parameters are hardcoded in `src\Config\Config.ahk` (`OCR_ENGINE`, …); there is no settings-page switch

### 6. Scrolling Screenshot (Long Screenshot)

- Click "Scrolling Screenshot" (`↕`) in the screenshot toolbar; from then on **you scroll the page yourself** (wheel, keyboard or scrollbar) and the tool only captures a frame every 100 ms and stitches it — posting wheel messages does not work with Chromium smooth scrolling, virtual lists or custom-drawn controls, and it fights with manual scrolling
- Each frame is placed with **per-row hash voting**, so sticky headers/footers and page animations do not skew the stitch; when a segment cannot be matched the tip bar says "往回滚一点" (scroll back a bit)
- The tip bar under the selection shows the stitched height plus Finish / Cancel, and a thumbnail strip on the right shows overall progress
- It finishes automatically after 3 s of a static picture, or immediately when you click Finish; `Esc` or right-click cancels; a 3-minute safety timeout applies
- The input-state indicator stays hidden and the cursor does not move, so no badge, hover highlight or tooltip ends up in the capture; suits scrollable content such as web pages, chat logs and documents — downward only

### 7. Startup Splash Animation

- Shows a dark rounded card at startup: title + `中/英/A` chips cycling through colors (green → blue → orange) at the bottom
- Fades in and out and closes automatically, timer-driven, does not block hotkey registration
- Drawn with GDI+ layered windows, requires no image assets

### 8. Startup Options

- **Run at startup**: implemented via a shortcut in the Start menu startup folder, one-click toggle in the settings window; disabled by default
- **Create desktop shortcut**: creates `ZestCaps.lnk` on the desktop, one-click toggle in the settings window; disabled by default (check to create, uncheck to delete)

### 9. Scheduled Recycle Bin Cleanup

- Automatically empties, at a fixed daily time, items in the Recycle Bin whose **deletion time exceeds the retention days** (a "keep recent N days" policy)
- Configurable in the settings window: toggle, retention days (7 / 15 / 30 common presets, or any custom value ≥ 1), and daily execution time (hour/minute steppers, 24-hour format)
- The timer is a one-shot dynamic schedule that wakes only near the execution time, with zero load when idle
- Catch-up on startup: if the daily time was missed since the last run (shutdown / sleep / not running), it cleans up once immediately at startup, so a missed run is never skipped
- Disabled by default

### 10. GitHub Auto-Update (compiled builds only)

- The settings window has a dedicated "Update" page with a "Check for Updates / Download and Update" button; clicking asynchronously queries the latest GitHub release
- Semantic-version comparison + SHA256 verification, then download with a delayed auto-replace and restart after confirmation
- Silent check at startup (always on in compiled builds, no toggle): nothing is shown when already up to date or when the check fails; a new version only puts a **red dot on the tray icon** (hover tooltip shows the version, and a "New version vX — click to update" entry appears at the top of the tray menu) — **no dialog**
- Download/verification/replace failures are shown right in the settings window (and written to the debug log) instead of silently doing nothing
- Self-replaces via the running executable's real path, so it works even if you rename the exe
- Takes effect only in compiled builds; source runs show a "not available" notice

### 11. Idle Auto-Reset to English

- When enabled (the input-state indicator must also be on), after the keyboard is idle beyond the configured duration it automatically **turns CapsLock off and switches back to English**, avoiding a stuck Chinese/uppercase state that breaks shortcuts; the duration offers three fixed options — `10 minutes / 30 minutes / 60 minutes` — defaulting to `10 minutes`
- The indicator flashes once as feedback on reset; only keyboard idle time triggers it (mouse movement does not count), and a single idle period resets only once
- Disabled by default

### 12. App Launcher (Alt+Space, can be turned off in settings)

- Press `Alt+Space` to open a **horizontal float window** — search box + segmented results (app & engine tile grid / command and direct-URL list) + status bar; the width is fixed and the height follows the number of results. Typing a name fuzzy-matches shortcuts from **four places** — taskbar pins, Desktop (user + public), Quick Launch and the Start Menu — plus `[LauncherApps]` manual entries and Microsoft Store (UWP) apps (so "Terminal", "Calculator", "Settings" are found too). Word initials work as well, e.g. `vsc`. A shortcut present in several places is listed once, with priority **taskbar > Desktop > Quick Launch > Start Menu**: pinning it or placing it on the Desktop says more about how often you use it than an installer dropping a link into the Start Menu
- **Web search**: **Bing and Google are shown side by side as two tiles — click whichever one you want to search with** (or select it and press `Enter`). The **default engine sits leftmost** and the other follows right after it; the engine you used last is remembered, so it starts on the left next time. `Alt+1 / Alt+2` map to the tiles **left to right** (i.e. the Nth cell on screen) and search the current query straight away; with no query they only switch the default engine and the two tiles swap places — so the shortcuts always agree with what your eyes see. Engines are rendered as **the same tile as an app** (72px pad + 40px icon + two-line name) and are told apart internally by an item type field (`app / engine / url / cmd`), so their context menu's first entry reads `搜索` instead of `打开`. When an app query has matches, the two engine tiles **sit side by side at the end of the same app grid** (no separate section, so they also survive on short screens; capping to two rows only ever drops apps, never engines); with no app matches the two engine tiles are the only row, so `Enter` searches immediately
- **Row context menu**: `打开` / `用管理员打开` (available for `.lnk`, exe and manual command entries; greyed out for URLs, engine tiles and UWP apps) / `打开目录` / `打开目标`. The last two are easy to mix up: **`打开目录` reveals the item's own path in File Explorer** (a `.lnk` app opens the folder holding that shortcut with it selected), while **`打开目标` reveals the program the shortcut points at** — it opens the target exe's folder with that exe selected. `打开目标` is only enabled when the path really is a `.lnk` whose target resolves to an existing file (so UWP apps, URLs, engine tiles and non-`.lnk` manual entries are greyed out; shortcuts whose target was uninstalled or points at a folder are greyed out too). Engine tiles' first entry reads `搜索` instead of `打开`. `Ctrl+Enter` locates the selected item in File Explorer (it selects the shortcut itself); entries starting with `>` run as a command
- **Pinyin**: Chinese apps can be found without switching to a Chinese IME — either by pinyin initials (`wx` → 微信) or by full pinyin (`weixin`). Mixed names work too (`Axure 原型` → `ayx` / `axureyuanxing`). Purely English apps keep exactly the same results and ordering as before
- **Empty-query home** has a single row, **常用 (frequently used)**, filled in three layers up to the full two rows (12 cells): ① **apps you really launched** — scored by `launches × half-life decay` (halves every 10 days), so "twice just now" beats "twenty times three months ago"; ② **apps this program has never seen but Windows itself has counted** — the `FeatureUsage` launch/switch counters are used as a prior, so **the row is already full on first run** instead of waiting for history to build up; prior-only items always rank behind really-used ones (hard tier separation, so the app you just clicked is never pushed down by something Windows logged five thousand times); ③ only when cells are still empty is a **built-in default list** used (browser → file manager → terminal → notepad → calculator → paint … in order, skipping anything not installed). Every new app you use displaces one prior-only item, until all 12 cells are your own. A single launch already counts (the old **≥2 launches** threshold is gone — decay itself sinks whatever you opened once long ago). Taskbar pins are no longer a separate row — they are still indexed, searchable and launchable, and every launch counts toward the same total. Only apps appear in this row; commands, web searches and system settings entries (Control Panel / the Windows Settings pages) never do. Records live in `Data\launcher_usage.ini` and store only names, launch counts and the last launch time — never any typed input. Search results still use plain launch count for weighting (+3 per launch, capped at 30, no time decay), which only reorders items inside the same match tier. Desktop shortcuts are deliberately not pinned: a Desktop is usually mixed with installers and documents, so those items surface through the frequently-used row instead
- **Icons and dark theme**: every app shows its own icon (taken from the shortcut target; text only when unavailable); engine tiles use the **embedded official logo** (Bing / Google official vector artwork is rendered to PNG at build time and embedded into the script — no network, no external files, resampled to the exact target pixel size on any DPI), falling back to a "brand-coloured block + first letter" only if decoding fails; the UI follows the system light/dark setting, and in dark mode the window, list and input box all turn dark (the list selection bar may stay system blue on Windows 10)
- **Status line**: the bottom-left shows the selected row's "source · path" (source is Taskbar / Desktop / Quick Launch / Start Menu / Manual / UWP / Command, the path is truncated by pixel width), the bottom-right shows the key hints for the current item type (`←→↑↓ 选择 · ↵ 运行 · esc 关闭` for apps, `↵ 打开网页` / `↵ 搜索` / `↵ 执行` for direct URLs, engine tiles and commands); when a query matches nothing the left side shows "没有匹配项", and on the very first open (no history yet, empty query) it shows "输入应用名开始搜索；常用应用会按使用习惯自动排到这里"
- The on/off switch and the hotkey both live on the "Launcher" page of the settings window (click the key field and press the combination to record): turning "启用应用启动器" off **stops registering the hotkey** (the key field is greyed out); if another program owns the key it is simply not registered and the failing key is written to the log
- Extra entries can be added under `[LauncherApps]` in `config.ini`: `name=program path / full command line / URL`
- The Microsoft Store (UWP) app list is produced by `scripts\list-start-apps.ps1` (`Get-StartApps`) and cached in `Data\launcher_uwp.txt`; only entries `shell:AppsFolder` can really launch are kept (AUMIDs and `Microsoft.AutoGenerated.*`) — `Get-StartApps` also returns plain Start Menu programs and URLs whose "AppID" is a path or URL, and those cannot be launched that way while already being covered by `.lnk`. The cache is refreshed in the background only when missing or older than 7 days (never blocking the open), so **newly installed apps** appear after a cache refresh or after deleting that file

### 13. Diagnostic Log (for tracking down "stuck modifier" issues)

- Samples the logical and physical state of Shift / Ctrl / Alt / Win every 100 ms and writes a line **only when something looks wrong** (logically down but physically released, i.e. a stuck modifier, or held for a very long time) — normal typing produces zero records. Each entry includes the foreground process at that moment, so you can tell which program left the key down
- The "Diagnostics" page in the settings window has a master switch for the diagnostic log (on by default, applied immediately) plus an "open log folder" button — when something breaks, finding the log is the first thing you need
- On exit the program only releases modifier keys it actually pressed itself; it no longer sends an unconditional stray `{Shift up}` (WeChat's IME treats that as a Chinese/English toggle)

## Input Method Detection Principle

```text
Detection (every 10 ms, IND_UPDATE_INTERVAL)
├─ Window has a classic IMM context (ImmGetContext ≠ 0)
│    └─ WM_IME_CONTROL reads Open / Conv → true state
└─ TSF-only window (ImmGetContext = 0; WebView2 / Tauri / Chromium)
     ├─ Read the open/close bit of the focused child window's default IME window (1 = Chinese / 0 = English)
     └─ Only when unreadable, fall back to the per-process last-switch cache

Switching (CapsLock short press)
├─ Classic window: WM_IME_CONTROL sets Open + Conv directly (no keystroke side effects)
└─ TSF-only window: send a real keystroke (Ctrl+Space by default, held for 80 ms)
     — the IMM state there is only a shadow, writing it does not change the real IME;
       an instantaneous keystroke is also discarded as key chatter, hence the hold time
```

> Detection and the indicator share the same reader, so the badge can never disagree with the actual switch.

## File Structure

```text
Main.ahk              Main entry: only #Include list and startup orchestration (hotkeys/worker dispatch live in src\App\)
config.ini            Feature toggles and configurable hotkeys (created on first run, written back on settings save)
src\
├── App\
│   ├── Entry.ahk       Background worker dispatch (--recycle-clean, runs first, exits when handled)
│   └── Boot.ahk        Fixed hotkey definitions + startup orchestration (AppStart: hotkeys/clipboard/launcher/update)
├── Config\
│   └── Config.ahk      Configuration (params & toggles, read from config.ini)
├── DebugLog\
│   ├── DebugLog.ahk    Debug logging
│   └── GlobalError.ahk Global uncaught-error handler (logs, no dialogs; repeated errors at one place are counted, logged even with the debug log off)
├── Startup\
│   └── Startup.ahk     Run-at-startup detection and switching
├── DesktopShortcut\
│   └── DesktopShortcut.ahk  Desktop shortcut create/delete
├── Elevation\
│   └── Elevation.ahk   Administrator privileges (elevated restart / elevated logon task)
├── Splash\
│   └── Splash.ahk      Startup splash animation (GDI+ layered window, pure code)
├── Indicator\
│   ├── IME.ahk         Input method Chinese/English state detection (WM_IME_CONTROL; for TSF-only windows reads the focused child window's IME window)
│   ├── Visual.ahk      Pure logic: label/color pick by CapsLock & CN/EN state (unit-testable)
│   └── Indicator.ahk   Input state indicator (GUI, cursor-following, flicker-proof cache)
├── InputSwitch\
│   ├── CapsLock.ahk    CapsLock behavior (short/long press dispatch; picks the IME switch channel by window type)
│   ├── AutoResetEnglish.ahk  Idle auto-reset to English (depends on the indicator)
│   └── ModifierWatch.ahk     Modifier watchdog (samples logical/physical state, logs only anomalies) + diagnostic log channel
├── Clipboard\
│   ├── Clipboard.ahk   Clipboard module entry (includes the files below in order)
│   ├── Text.ahk        Pure-function layer (clean/escape/record codec/preview/order/limit)
│   ├── Store.ahk       Persistence layer (plain-text store, debounced writes, flush on exit)
│   ├── History.ahk     Data layer (capture/dedupe/pin/edit, no UI)
│   ├── ListUI.ahk      Clipboard history window entry (constants + session state + open/close/idle)
│   └── ListUI\
│       ├── Build.ahk   Control pool assembly (frame / rows / buttons / edit-mode controls)
│       ├── Render.ahk  Render mapping (row tri-state colors + index/text/tag) and hover tips
│       ├── Motion.ahk  Placement / DPI scaling / edit-mode morph tween
│       ├── Reorder.ahk Pin-reorder slide animation
│       ├── Edit.ahk    Edit-mode enter/leave + paste exit
│       └── Events.ahk  Click callbacks + keyboard / wheel / mouse / focus events
├── Launcher\
│   ├── Launcher.ahk    App launcher (3-step flow / 2D navigation / dynamic height / input events / index refresh)
│   ├── Layout.ahk      Section geometry (section -> row -> cell; shared by painting and hit-testing)
│   ├── Paint.ahk       Gdip painting layer (tile grid / command list / direct-open card / status bar)
│   ├── WebSearch.ahk   URL detection & normalization / UTF-8 percent-encoding / Bing & Google engines
│   ├── EngineIcons.ahk Engine tile logos (base64 PNG embedded, decoded at runtime, no network)
│   ├── Pinyin.ahk      Pinyin support (char → syllable lookup, full-pinyin / initials derivation; lazy build, unit-tested)
│   ├── PinyinData.ahk  Pinyin data (6763 common GB2312 chars grouped by syllable; generated by scripts\gen-pinyin-data.ps1)
│   ├── Match.ahk       Name scoring and top-N selection (pure functions; text tiers + pinyin tiers + frequently-used weighting / ordering)
│   ├── Index.ahk       Index: taskbar / Desktop / Quick Launch / Start Menu .lnk + [LauncherApps] + UWP cache
│   ├── Usage.ahk       Frequently-used (use count) storage and bonus scoring (pure functions, unit-tested)
│   └── Prior.ahk       Windows launch/switch-count prior (FeatureUsage; fills empty home slots only, never outranks real usage)
├── RecycleBin\
│   └── RecycleBin.ahk  Scheduled recycle bin cleanup (keep N days, daily fixed time)
├── Hotkeys\
│   └── Hotkeys.ahk     Configurable hotkeys (read/register/validate, stored in [Hotkeys])
├── Settings\
│   ├── Settings.ahk    Settings window entry (includes the submodules below; restart/close helpers)
│   ├── Window.ahk      Window skeleton (left nav + eight pages) and page builders
│   ├── HotkeyBox.ahk   Hotkey recorder (click to record, Esc cancels, own hotkeys suspended while recording)
│   ├── Save.ahk        Save + validation, time/seconds parsing
│   └── Update.ahk      "Check for Updates / Download and update" button flow
├── Updater\
│   ├── Updater.ahk     GitHub auto-update (compiled only: check/version compare/flow)
│   └── Download.ahk    Download + SHA256 verify + delayed cmd replace & restart
├── Screenshot\
│   ├── Screenshot.ahk  Region screenshot main flow (selection overlay / capture / annotation editor)
│   ├── Editor.ahk      Annotation editor entry (global state + ShowEditor; includes the submodules below)
│   ├── Editor\         Annotation editor submodules (mechanical split, moved only)
│   │   ├── Render.ahk      Layered rendering & annotation drawing (rect/arrow/ellipse/text/mosaic/pen)
│   │   ├── Input.ahk       Mouse interaction, dragging, ring cursor
│   │   ├── Text.ahk        Text-annotation input overlay
│   │   ├── Toolbar.ahk     Editor/selection shared toolbar (build/hover/position/dispatch)
│   │   ├── Output.ahk      Copy/save/pin and overlay hiding on dialogs
│   │   └── Lifecycle.ahk   Session cleanup, in-place pin transfer, size-change sync
│   ├── Selection\      Selection submodules
│   │   ├── Select.ahk      Selection main flow (overlay/hover/drag/nudge/action toolbar)
│   │   ├── Hud.ahk         Selection HUD (size/position badge + first-run hint bar)
│   │   ├── WindowFind.ahk  Real window under the cursor (skips the overlay)
│   │   └── WindowList.ahk  Per-session window list (one EnumWindows per session, hover is pure arithmetic)
│   ├── Pin.ahk         Screenshot pinning (always-on-top / drag / right-click close)
│   ├── Scroll\
│   │   ├── ScrollCapture.ahk  Scrolling screenshot main flow (manual scroll + timed frame capture, auto-finish on idle)
│   │   ├── ScrollCanvas.ahk   Stitch engine (append-only canvas + per-row hash voting; robust to sticky headers/animations)
│   │   └── ScrollUI.ahk       Scroll UI (bottom status strip + thumbnail progress bar beside the selection)
│   └── Common\
│       ├── Overlay.ahk     Shared overlay component (mask cut-out + 4 borders)
│       ├── FreezeFrame.ahk Freeze frame (full-desktop snapshot on hotkey, static selection canvas)
│       ├── VectorIcon.ahk  Toolbar vector icons (self-drawn, replacing icon fonts)
│       └── ToolbarUI.ahk   Shared toolbar component (color swatches / flat buttons / hover)
├── Ocr\
│   ├── Ocr.ahk         OCR facade (result window / tip window / text cleanup; toolbar only calls OcrRun)
│   ├── OcrEngine.ahk   Dual-engine dispatch (unified result shape + engine pick + fallback)
│   ├── EngineSystem.ahk Built-in Windows.Media.Ocr engine (zero footprint, offline)
│   ├── EngineExternal.ahk External RapidOCR-json engine (optional component, Runtime\Ocr\)
│   └── OcrModule.ahk   External module readiness check
├── Lib\
│   └── Gdip_All_v2.ahk Third-party GDI+ library (screenshot/splash; all third-party code lives here)
├── Common\
│   ├── Monitor.ahk     Monitor/work-area queries (shared by screenshot and the clipboard window)
│   ├── Theme.ahk       Light/dark detection + palette (single source for window/toolbar/tip)
│   ├── Anim.ahk        Tween & easing curves (window morph, pin reorder, toolbar transition)
│   ├── Shortcut.ahk    Shortcut helpers (run-at-startup and desktop shortcut share these)
│   └── UiKit.ahk       Window-message helpers (cursor pos / WM_MOUSELEAVE; shared by the screenshot toolbar and clipboard window)
└── TrayMenu\
    ├── TrayMenu.ahk    Tray menu initialization (launcher / screenshot / clipboard shortcuts + settings / restart / exit; left-clicking the tray icon opens the launcher)
    ├── MenuIcons.ahk   Icons for the three menu entries (16×16 vector masks; callback-bitmap custom draw, transparent background tinted by menu brightness)
    └── TrayBadge.ahk   Tray red dot (new version: icon composited at runtime + tooltip + menu entry)
build.bat               Build script (outputs output\zestcaps_v<version>.exe)
scripts\read-version.ps1 Version parsing (shared by build.bat and CI, so rules never drift)
scripts\list-start-apps.ps1 App list (`Get-StartApps` → "name<TAB>AppID", used for the launcher's UWP cache)
scripts\gen-pinyin-data.ps1 Generate the pinyin table (pinyin-data → src\Launcher\PinyinData.ahk, re-runnable)
test\                   Tests: Yunit unit tests / GUI regression / load smoke / sandbox runner
```

> Convention: the entry `Main.ahk` lives in the repository root and only lists `#Include`s; the fixed CapsLock hotkey
> is defined in `src\App\Boot.ahk`, other hotkeys are dynamically registered (configurable) in `src\Hotkeys\Hotkeys.ahk`;
> each feature lives in `src\<module-name>\`; third-party libraries go to `src\Lib\`, self-written shared helpers to `src\Common\`.
>
> Runtime data sits next to the entry and is never committed: `config.ini` (toggles & hotkeys), `Data\` (clipboard history, plain text), `Log\` (debug log). Older versions kept them under `src\`; they are migrated to the root automatically on first start.

## Configuration

- `config.ini`: feature toggles and configurable hotkeys
  - Initial feature toggle states, written back immediately from the settings window (no save or restart) (note the sections: `IndicatorEnabled` lives in `[Indicator]`, the rest in `[Features]`, while recycle bin and clipboard params have their own sections):
    - `[Indicator]`: `IndicatorEnabled`
    - `[Features]`: `ClipboardListEnabled`, `ScreenshotEnabled`, `SplashEnabled`, `StartupEnabled`, `DesktopShortcutEnabled`, `AdminStartupEnabled` (run elevated at logon via a scheduled task; mutually exclusive with `StartupEnabled`), `RecycleBinEnabled`, `AutoResetEnglishEnabled`, `LauncherEnabled` (app launcher, **defaults to 1**; when off the hotkey is not registered)
    - `[LauncherApps]`: manual launcher entries, one `name=target` per line (target may be a program path, a full command line or a URL; lines starting with `;` / `#` are comments)
    - `[Clipboard]`: `Limit` (clipboard history item limit, 10–500, applies to regular history only), `KeepDays` (retention time, `0` = unlimited, cleans regular history only)
    - `[RecycleBin]`: `KeepDays` (retention days), `Time` (daily execution time `HH:mm`)
    - `[AutoReset]`: `IdleSeconds` (idle-reset seconds; only the 10/30/60-minute tiers 600/1800/3600 are accepted, and other values are normalized to the nearest tier)
  - Configurable hotkeys (`[Hotkeys]` section: `ClipList`, `Screenshot`, `Launcher`, stored in AHK-native format such as `^v`, `F1`, `!Space`): click a key field on the feature's own page (Clipboard / Screenshot / Launcher) and press the combination to record it (Esc cancels, Backspace clears, reset to the default is one click away); effective immediately (no save or restart)
- `src\Config\Config.ahk`: remaining hardcoded parameters
  - Menu text (`MENU_TITLE`, `MENU_SETTINGS`, `MENU_RESTART`, `MENU_EXIT`)
  - Indicator text/colors/size/offset/font (`IND_*`)
  - CapsLock short/long press thresholds (`CAPS_*`)
  - Idle auto-reset to English threshold (`AUTO_RESET_*`, `AutoResetIdleSeconds`)
  - Recycle bin retention days / execution time (`RB_*`, `RecycleBinKeepDays`, `RecycleBinTime`)
  - Clipboard history limit range / retention tiers / store path (`CLIP_LIMIT_*`, `CLIP_KEEP_DAYS_*`, `CLIP_MAX_ITEM_CHARS`, `CLIP_STORE_*`, `ClipListLimit`, `ClipKeepDays`)
  - Splash size/duration/colors (`SPLASH_*`)
  - Screenshot / selection / annotation-editor parameters (`SCREENSHOT_FREEZE`, `SCREENSHOT_FILENAME`, `SEL_*`, `EDIT_*`, `SCREENSHOT_TIMEOUT_MS`, etc.)
  - Scrolling-screenshot parameters (`SCROLL_TICK_MS`, `SCROLL_IDLE_MS`, `SCROLL_TIMEOUT_MS`, `SCROLL_TIP_*`, etc.)
  - Text-recognition parameters (`OCR_ENGINE`, `OCR_MODULE_DIR`, `OCR_EXTERNAL_TIMEOUT_MS`, `OCR_EXTERNAL_MAX_SIDE_LEN`, `OCR_COMMON_MAX_DIM`, etc.)

Restart the script after modifying.

## Install & Usage

1. Install [AutoHotkey v2.0](https://www.autohotkey.com/) or later
2. Clone or download this repository
3. Double-click `Main.ahk` in the repository root to run
4. Right-click the tray icon → "Settings...": use the left nav to switch between eight pages; each feature's toggle and its own hotkey share a page

## Testing

Tests live in `test\`; every suite signals success through its exit code (0 = pass). Run them with any installed AutoHotkey v2 interpreter:

| Suite | Entry | Notes |
|-------|-------|-------|
| Unit tests | `test\run_all_tests.ahk` | Yunit pure-logic tests (no windows); runs each `test\<module>\test_unit_<module>.ahk` and emits `junit_unit_*.xml` |
| GUI regression | `test\run_gui_tests.ahk` | Interaction tests that create real windows (toolbar / selection / editor / pin / settings / clipboard window / launcher / tray) and **need an interactive desktop**; not run in CI, so **run it locally before a release** |
| Load smoke | `test\Load\test_*_load.ahk` | Executes each module's top-level code to catch runtime load errors that `-validate` cannot (Gdip startup, tray, hotkey registration) |

```bat
AutoHotkey64.exe test\run_all_tests.ahk
AutoHotkey64.exe test\run_gui_tests.ahk
```

> If the interpreter is not on your PATH, use the full path, e.g. `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe`.

- Run a single case by executing its `test_*.ahk` directly (per-case `PASS` / `FAIL` shows up when stdout is redirected).
- **Script-header gate**: `powershell -ExecutionPolicy Bypass -File scripts\check_ahk_errorstdout.ps1` verifies that
  every standalone `.ahk` under `test\` (excluding `test\lib\`) and `tmp\` carries `#ErrorStdOut`. Without it, a
  load-time error (`#Include` missing, syntax error) pops a modal dialog before the script even runs.
- **The GUI suite is best run inside Windows Sandbox** (requires the "Windows Sandbox" feature): it will not grab
  your mouse, pop up windows, or touch your real `config.ini`. **Persistent reuse is the default**: if this project's
  sandbox is already running the run is dispatched into it, otherwise one is started, and it is **left running after
  the tests** — later runs only pay the 2–3s code sync:

  ```bat
  REM run one round: reuse the running sandbox (start one if needed), keep it open afterwards
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1
  REM when done: close the persistent sandbox (sandboxes not started by this project are left alone)
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -Stop
  ```

  Add `-OneShot` for a throwaway sandbox that closes when the run ends (CI, clean-room repro).
  If a sandbox exists but was **not** started by this project (hand-started, another project, or a crashed run),
  the script prints a process diagnosis and exits with code 2 instead of killing it — Windows Sandbox allows a single
  instance and offers no way to execute commands inside a running one; the host↔guest channel is the mapped
  `C:\out` folder plus the persistent agent. Use `-Stop -Force` once you are sure it can be closed.
  The repo is mapped read-only into the guest; results are copied back to
  `%TEMP%\zestcaps_sandbox\runs\<timestamp>\` (`RESULT.txt`, both logs, per-case `tmpfiles\`, `junit\`).
  `SRC_HASH_MATCH=no` in `RESULT.txt` means the guest did not run the current working tree (files changed during
  sync) — discard the result and re-run.
- New tests must be appended to the `tests` list of the corresponding aggregator, otherwise they never run.
- The aggregator only echoes failing case names; per-case detail is in `%TEMP%\_tmp_*.txt` (or run that case alone).

## Build

Run `build.bat` to compile the script into a standalone `output\zestcaps_v<version>.exe` (requires AutoHotkey v2 and the Ahk2Exe compiler).

Pushing a `v*` tag triggers GitHub Actions to build and publish a Release. **CI only packages — it runs no tests**: the single gate is that the tag matches `APP_VERSION` (mismatch fails the build), so syntax validation, unit tests and GUI regression must all be run locally before tagging (see the previous section).

## Acknowledgements

Parts of this project's design were informed by the following open-source projects on GitHub. Thanks to their authors:

- [**ALTRun**](https://github.com/zhugecaomao/ALTRun) (GPL-3.0, AutoHotkey) — a lightweight Alfred-style launcher for
  Windows. The launcher's interaction flow, the way indexes and matching are organised, and several engineering
  practices (in-house test harness, error fallback and log throttling) were inspired by it.
- [**sniplite**](https://github.com/MrTangLuyao/sniplite) (MIT, assembly + C) — a tiny screenshot / pin tool with OCR
  and long-screenshot support. The interaction design of region selection, window enumeration, pinning and scrolling
  capture, as well as the toolbar vector-icon drawing technique, was informed by it.

Both are open-source projects on GitHub. Only design ideas and interaction patterns were referenced; all code here is an
independent implementation — ALTRun is GPL-3.0 and none of its code was copied.

## License

This project is released under the [GNU Affero General Public License v3.0](LICENSE), allowing free use, modification, and distribution; if you provide the service over a network, you must offer the corresponding source to users as required by the license. See the [LICENSE](LICENSE) file for details.

Copyright (C) 2026 tiantian.

The published executable embeds AutoHotkey v2 (GPL-2.0) and other third-party components. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for details.