# ZestCaps

> **[简体中文](README.md) | English**

> v0.5.6 — [AGPL-3.0](LICENSE)

[![license](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

A macOS-style CapsLock input method switching tool: short-press to toggle between Chinese and English, long-press to toggle CapsLock. It also bundles everyday utilities such as an input state indicator, clipboard history, and region screenshot. Built with AutoHotkey v2, portable and no installation required.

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
- History is **stored as plain text** (at `src\Data\clipboard.txt` for source runs, UTF-8 without BOM) and restored across restarts
- The item limit defaults to 50 and is adjustable in the settings window (10–500); duplicates are automatically "moved to the top" instead of added again
- Supports **retention time** (`1 day / 3 days / 7 days / unlimited`, default `3 days`, adjustable in the settings window): regular entries older than the retention are cleaned up automatically at startup, on each new capture, and when the window opens; pinned entries are favorites kept forever (unaffected by the item limit or retention time)
- Text only; `↑`/`↓` move a highlighted selection, `Enter` pastes the selected entry, `Home`/`End` jump to the first/last, `PgUp`/`PgDn` page by screen, and the wheel only scrolls the view (the selection stays visible); closes on `Esc` or focus loss, and after 30 s of inactivity (edit mode ends the same way: content is already saved, so nothing is lost)
- Toggleable in the settings window (off by default)

### 4. Region Screenshot (F1)

- Gray translucent mask with a cut-out highlight on the selection + sky-blue border; hover to snap to windows, drag to select any rectangular region
- **Freeze frame**: the whole desktop (all monitors) is frozen the moment F1 is pressed; selection happens on the frozen image and the live view resumes immediately after confirming (built in and on by default)
- Double-click the selection to copy it to the clipboard and close, or annotate/save/pin/copy via the toolbar; `Esc` or right-click to cancel, auto-cancel on timeout
- After confirming, an **annotation editor** opens automatically: rectangle / arrow / ellipse / mosaic, with clear, and supports copy/save/pin
- One-key **pin** (always-on-top, draggable, right-click to close), copy, or save as PNG
- Toggleable in the settings window (off by default)

### 5. Scrolling Screenshot (Long Screenshot)

- Click "Scrolling Screenshot" (`↕`) in the region-screenshot action toolbar to enter auto-scroll mode
- The tool posts wheel messages to the window at the selection center, so **no manual scrolling is needed**; after each step it waits for the content to settle and then captures a frame
- Frames are stitched with **vertical overlap matching** (scrollbars and fixed footers are ignored automatically); a tip shows the captured frame count and height in real time
- Stops automatically at the bottom; `Esc` or right-click ends early, then the **annotation editor** opens as usual for annotating/copying/saving/pinning
- The cursor stays put, so hover highlights/tooltips are not dragged into the capture; suits full-page capture of scrollable content such as web pages, chat logs, and documents; downward scrolling only

### 6. Startup Splash Animation

- Shows a dark rounded card at startup: title + `中/英/A` chips cycling through colors (green → blue → orange) at the bottom
- Fades in and out and closes automatically, timer-driven, does not block hotkey registration
- Drawn with GDI+ layered windows, requires no image assets

### 7. Startup Options

- **Run at startup**: implemented via a shortcut in the Start menu startup folder, one-click toggle in the settings window; disabled by default
- **Create desktop shortcut**: creates `ZestCaps.lnk` on the desktop, one-click toggle in the settings window; disabled by default (check to create, uncheck to delete)

### 8. Scheduled Recycle Bin Cleanup

- Automatically empties, at a fixed daily time, items in the Recycle Bin whose **deletion time exceeds the retention days** (a "keep recent N days" policy)
- Configurable in the settings window: toggle, retention days (7 / 15 / 30 common presets, or any custom value ≥ 1), and daily execution time (hour/minute steppers, 24-hour format)
- The timer is a one-shot dynamic schedule that wakes only near the execution time, with zero load when idle
- Catch-up on startup: if the daily time was missed since the last run (shutdown / sleep / not running), it cleans up once immediately at startup, so a missed run is never skipped
- Disabled by default

### 9. GitHub Auto-Update (compiled builds only)

- The settings window has a dedicated "Update" page with a "Check for Updates / Download and Update" button; clicking asynchronously queries the latest GitHub release
- Semantic-version comparison + SHA256 verification, then download with a delayed auto-replace and restart after confirmation
- Silent check at startup (always on in compiled builds, no toggle): nothing is shown when already up to date or when the check fails; a new version only puts a **red dot on the tray icon** (hover tooltip shows the version, and a "New version vX — click to update" entry appears at the top of the tray menu) — **no dialog**
- Download/verification/replace failures are shown right in the settings window (and written to the debug log) instead of silently doing nothing
- Self-replaces via the running executable's real path, so it works even if you rename the exe
- Takes effect only in compiled builds; source runs show a "not available" notice

### 10. Idle Auto-Reset to English

- When enabled (the input-state indicator must also be on), after the keyboard is idle beyond the configured duration it automatically **turns CapsLock off and switches back to English**, avoiding a stuck Chinese/uppercase state that breaks shortcuts; the duration offers three fixed options — `10 minutes / 30 minutes / 60 minutes` — defaulting to `10 minutes`
- The indicator flashes once as feedback on reset; only keyboard idle time triggers it (mouse movement does not count), and a single idle period resets only once
- Disabled by default

### 11. App Launcher (Alt+Space, can be turned off in settings)

- Press `Alt+Space` to open an input box; typing a name fuzzy-matches shortcuts from **four places** — taskbar pins, Desktop (user + public), Quick Launch and the Start Menu — plus `[LauncherApps]` manual entries and Microsoft Store (UWP) apps (so "Terminal", "Calculator", "Settings" are found too). Word initials work as well, e.g. `vsc`. A shortcut present in several places is listed once, with priority **taskbar > Desktop > Quick Launch > Start Menu**: pinning it or placing it on the Desktop says more about how often you use it than an installer dropping a link into the Start Menu
- **Web search**: **Bing and Google are shown side by side as two tiles — click whichever one you want to search with** (or select it and press `Enter`). The **default engine sits leftmost** and the other follows right after it; the engine you used last is remembered, so it starts on the left next time. `Alt+1 / Alt+2` map to the tiles **left to right** (i.e. the Nth cell on screen) and search the current query straight away; with no query they only switch the default engine and the two tiles swap places — so the shortcuts always agree with what your eyes see. Engines are rendered as **the same tile as an app** (72px pad + 40px icon + two-line name) and are told apart internally by an item type field (`app / engine / file / url / cmd`), so their context menu's first entry reads `搜索` instead of `打开`. When an app query has matches, the two engine tiles **sit side by side at the end of the same app grid** (no separate section, so they also survive on short screens; capping to two rows only ever drops apps, never engines); with no app matches they get their own one-row section above the file list
- **Row context menu**: `打开` / `用管理员打开` (available for `.lnk`, exe and ordinary files; greyed out for folders, URLs, engine tiles and UWP apps) / `打开目录` / `打开目标`. The last two are easy to mix up: **`打开目录` reveals the item's own path in File Explorer** (a `.lnk` app opens the folder holding that shortcut), while **`打开目标` reveals the program the shortcut points at** — it opens the target exe's folder with that exe selected. `打开目标` is only enabled when the path really is a `.lnk` whose target resolves to an existing file (so UWP apps, URLs, engine tiles, folders and non-`.lnk` manual entries are greyed out; shortcuts whose target was uninstalled or points at a folder are greyed out too). Engine tiles' first entry reads `搜索` instead of `打开`
- **Pinyin**: Chinese apps can be found without switching to a Chinese IME — either by pinyin initials (`wx` → 微信) or by full pinyin (`weixin`). Mixed names work too (`Axure 原型` → `ayx` / `axureyuanxing`). Purely English apps keep exactly the same results and ordering as before
- **Empty-query home** has a single row, **常用 (frequently used)**, which ranks apps by use count alone (no recency decay; an app needs **at least 2 launches** to appear, and ties are broken by the most recent launch). Taskbar pins are no longer a separate row — they are still indexed, searchable and launchable, and every launch counts toward the same total, so they show up here once they reach 2 launches. Only apps appear in this row; opened files, commands and web searches never do. Records live in `Data\launcher_usage.ini` and store only names, launch counts and the last launch time — never any typed input. Search results use the same count for weighting (+3 per launch, capped at 30), which only reorders items inside the same match tier. Desktop shortcuts are deliberately not pinned: a Desktop is usually mixed with installers and documents, so those items surface through the frequently-used row instead
- **Icons and dark theme**: every app shows its own icon (taken from the shortcut target; text only when unavailable); the engine tile uses the **official favicon** — Bing / Google `favicon.ico` is fetched once in the background and cached under `Data\launcher_icons\`, so it works offline afterwards, and when the fetch fails it falls back to a "brand-coloured block + first letter"; the UI follows the system light/dark setting, and in dark mode the window, list and input box all turn dark (the list selection bar may stay system blue on Windows 10)
- **Status line**: the bottom-left shows the selected row's "source · path" (source is Taskbar / Desktop / Quick Launch / Start Menu / Manual / UWP / Command, the path is truncated by pixel width), the bottom-right always shows `↑↓ 选择 · Enter 运行 · Esc 关闭`; when a query matches nothing the left side shows "没有匹配项", and on the very first open (no history yet, empty query) it shows "输入应用名开始搜索，用过 2 次以上的应用会出现在这里"
- The on/off switch and the hotkey both live on the "Launcher" page of the settings window (click the key field and press the combination to record): turning "启用应用启动器" off **stops registering the hotkey** (the key field is greyed out); if another program owns the key it is simply not registered and the failing key is written to the log
- Extra entries can be added under `[LauncherApps]` in `config.ini`: `name=program path / full command line / URL`
- **File search**: press `Space` on an empty input to enter file mode (that space is swallowed; the status line on the
  empty home screen says `空格 搜文件`). In file mode just type to filter, `↑↓` selects,
  `Enter` opens (folders open directly), `Ctrl+Enter` reveals the file in File Explorer, `Esc` leaves file mode
  (without closing the launcher; press it again to close), and `Backspace` on an empty input leaves file mode too.
  Rows show "file name + parent folder" and the status line shows "文件 · full path"
- File search has **two engines, picked one at a time**: when Everything is running its results are used (whole disk,
  and the built-in index is not even scanned); without Everything only the built-in index is used, covering
  **Desktop and Downloads (3 levels) + Start Menu apps**. The one exception is Everything being present but its IPC query failing — the
  launcher then falls back to the built-in index and does not retry for 60 seconds (one "Everything 查询失败…"
  line is written to the log)
- The built-in index scans in the background (time-sliced, paused while the launcher window is open) and caches
  results in `Data\launcher_files.txt`; the cache is rebuilt in the background once an hour
- The file-search switch is "启用文件搜索" on the "Launcher" page of the settings window; range and depth are built-in
  constants (Desktop, 3 levels, 20 000 entries) and are **no longer exposed in `config.ini`** — those numbers leave no
  room for a user to choose better, and an editable knob only turns into "I changed it and it stopped working"
- The Microsoft Store (UWP) app list is produced by `scripts\list-start-apps.ps1` (`Get-StartApps`) and cached in `Data\launcher_uwp.txt`; only entries `shell:AppsFolder` can really launch are kept (AUMIDs and `Microsoft.AutoGenerated.*`) — `Get-StartApps` also returns plain Start Menu programs and URLs whose "AppID" is a path or URL, and those cannot be launched that way while already being covered by `.lnk`. The cache is refreshed in the background only when missing or older than 7 days (never blocking the open), so **newly installed apps** appear after a cache refresh or after deleting that file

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
├── Splash\
│   └── Splash.ahk      Startup splash animation (GDI+ layered window, pure code)
├── Indicator\
│   ├── IME.ahk         Input method Chinese/English state detection (WM_IME_CONTROL; for TSF-only windows reads the focused child window's IME window)
│   ├── Visual.ahk      Pure logic: label/color pick by CapsLock & CN/EN state (unit-testable)
│   └── Indicator.ahk   Input state indicator (GUI, cursor-following, flicker-proof cache)
├── InputSwitch\
│   ├── CapsLock.ahk    CapsLock behavior (short/long press dispatch; picks the IME switch channel by window type)
│   └── AutoResetEnglish.ahk  Idle auto-reset to English (depends on the indicator)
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
│   ├── Paint.ahk       Gdip painting layer (tile grid / file list / direct-open card / status bar)
│   ├── WebSearch.ahk   URL detection & normalization / UTF-8 percent-encoding / Bing & Google engines
│   ├── WebIcon.ahk     Engine icon cache (fetches official favicons in the background → Data\launcher_icons, repaints on finish)
│   ├── Pinyin.ahk      Pinyin support (char → syllable lookup, full-pinyin / initials derivation; lazy build, unit-tested)
│   ├── PinyinData.ahk  Pinyin data (6763 common GB2312 chars grouped by syllable; generated by scripts\gen-pinyin-data.ps1)
│   ├── Match.ahk       Name scoring and top-N selection (pure functions; text tiers + pinyin tiers + frequently-used weighting / ordering)
│   ├── Index.ahk       Index: taskbar / Desktop / Quick Launch / Start Menu .lnk + [LauncherApps] + UWP cache
│   ├── FileIndex.ahk   File index: time-sliced stack scan + cache (Data\launcher_files.txt) + file-name scoring
│   ├── FileSearch.ahk  File search: Everything IPC (official protocol) / fallback / hit narrowing
│   └── Usage.ahk       Frequently-used (use count) storage and bonus scoring (pure functions, unit-tested)
├── RecycleBin\
│   └── RecycleBin.ahk  Scheduled recycle bin cleanup (keep N days, daily fixed time)
├── Hotkeys\
│   └── Hotkeys.ahk     Configurable hotkeys (read/register/validate, stored in [Hotkeys])
├── Settings\
│   ├── Settings.ahk    Settings window entry (includes the submodules below; restart/close helpers)
│   ├── Window.ahk      Window skeleton (left nav + seven pages) and page builders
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
│   │   └── WindowFind.ahk  Real window under the cursor (skips the overlay)
│   ├── Pin.ahk         Screenshot pinning (always-on-top / drag / right-click close)
│   ├── Scroll\
│   │   ├── ScrollCapture.ahk  Scrolling screenshot main flow (manual scroll + timed frame capture, auto-finish on idle)
│   │   ├── ScrollCanvas.ahk   Stitch engine (append-only canvas + per-row hash voting; robust to sticky headers/animations)
│   │   └── ScrollUI.ahk       Scroll UI (bottom status strip + thumbnail progress bar beside the selection)
│   └── Common\
│       ├── Overlay.ahk     Shared overlay component (mask cut-out + 4 borders)
│       ├── FreezeFrame.ahk Freeze frame (full-desktop snapshot on hotkey, static selection canvas)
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
    └── TrayMenu.ahk    Tray menu initialization (settings / restart / exit; left-clicking the tray icon opens the launcher)
build.bat               Build script (outputs output\zestcaps_v<version>.exe)
scripts\read-version.ps1 Version parsing (shared by build.bat and CI, so rules never drift)
scripts\list-start-apps.ps1 App list (`Get-StartApps` → "name<TAB>AppID", used for the launcher's UWP cache)
scripts\fetch-engine-icons.ps1 Engine icons (official favicons → Data\launcher_icons\<engine-id>.ico)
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
  - Initial feature toggle states, written back automatically when saving in the settings window (note the sections: `IndicatorEnabled` lives in `[Indicator]`, the rest in `[Features]`, while recycle bin and clipboard params have their own sections):
    - `[Indicator]`: `IndicatorEnabled`
    - `[Features]`: `ClipboardListEnabled`, `ScreenshotEnabled`, `SplashEnabled`, `StartupEnabled`, `DesktopShortcutEnabled`, `RecycleBinEnabled`, `AutoResetEnglishEnabled`, `LauncherEnabled` (app launcher, **defaults to 1**; when off the hotkey is not registered), `FileSearchEnabled` (file search inside the launcher, **defaults to 1**; only affects the `'` prefix)
    - `[LauncherApps]`: manual launcher entries, one `name=target` per line (target may be a program path, a full command line or a URL; lines starting with `;` / `#` are comments)
    - `[Clipboard]`: `Limit` (clipboard history item limit, 10–500, applies to regular history only), `KeepDays` (retention time, `0` = unlimited, cleans regular history only)
    - `[RecycleBin]`: `KeepDays` (retention days), `Time` (daily execution time `HH:mm`)
    - `[AutoReset]`: `IdleSeconds` (idle-reset seconds; only the 10/30/60-minute tiers 600/1800/3600 are accepted, and other values are normalized to the nearest tier)
  - Configurable hotkeys (`[Hotkeys]` section: `ClipList`, `Screenshot`, `Launcher`, stored in AHK-native format such as `^v`, `F1`, `^+Space`): click a key field on the feature's own page (Clipboard / Screenshot / Launcher) and press the combination to record it (Esc cancels, Backspace clears, reset to the default is one click away); effective after save & restart
- `src\Config\Config.ahk`: remaining hardcoded parameters
  - Menu text (`MENU_TITLE`, `MENU_SETTINGS`, `MENU_RESTART`, `MENU_EXIT`)
  - Indicator text/colors/size/offset/font (`IND_*`)
  - CapsLock short/long press thresholds (`CAPS_*`)
  - Idle auto-reset to English threshold (`AUTO_RESET_*`, `AutoResetIdleSeconds`)
  - Recycle bin retention days / execution time (`RB_*`, `RecycleBinKeepDays`, `RecycleBinTime`)
  - Clipboard history limit range / retention tiers / store path (`CLIP_LIMIT_*`, `CLIP_KEEP_DAYS_*`, `CLIP_MAX_ITEM_CHARS`, `CLIP_STORE_*`, `ClipListLimit`, `ClipKeepDays`)
  - Splash size/duration/colors (`SPLASH_*`)
  - Screenshot / selection / annotation-editor parameters (`SCREENSHOT_FREEZE`, `SCREENSHOT_FILENAME`, `SEL_*`, `EDIT_*`, `SCREENSHOT_TIMEOUT_MS`, etc.)
  - Scrolling-screenshot parameters (`SCROLL_WHEEL_AMOUNT`, `SCROLL_STEP_DELAY_MS`, `SCROLL_SETTLE_MS`, `SCROLL_POLL_MS`, `SCROLL_TIMEOUT_MS`, `SCROLL_TIP_*`, etc.)

Restart the script after modifying.

## Install & Usage

1. Install [AutoHotkey v2.0](https://www.autohotkey.com/) or later
2. Clone or download this repository
3. Double-click `Main.ahk` in the repository root to run
4. Right-click the tray icon → "Settings...": use the left nav to switch between seven pages; each feature's toggle and its own hotkey share a page

## Testing

Tests live in `test\`; every suite signals success through its exit code (0 = pass). Run them with any installed AutoHotkey v2 interpreter:

| Suite | Entry | Notes |
|-------|-------|-------|
| Unit tests | `test\run_all_tests.ahk` | Yunit pure-logic tests (no windows); runs each `test\<module>\test_unit_<module>.ahk` and emits `junit_unit_*.xml` |
| GUI regression | `test\run_gui_tests.ahk` | Interaction tests that create real windows (toolbar / selection / editor / pin / settings / clipboard window / launcher / tray) and **need an interactive desktop**; non-blocking in CI, so **run it locally before a release** |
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
  your mouse, pop up windows, or touch your real `config.ini`. During development use the persistent mode to skip the
  per-run startup cost:

  ```bat
  REM first call: start the sandbox and run once; later calls only submit a request (~30s per run)
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -KeepOpen
  REM when done: close the persistent sandbox
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -Stop
  ```

  Without `-KeepOpen` it runs in one-shot mode (window closes automatically), which suits CI or a single run.
  The repo is mapped read-only into the guest; results are copied back to
  `%TEMP%\zestcaps_sandbox\runs\<timestamp>\` (`RESULT.txt`, both logs, per-case `tmpfiles\`, `junit\`).
  `SRC_HASH_MATCH=no` in `RESULT.txt` means the guest did not run the current working tree (files changed during
  sync) — discard the result and re-run.
- New tests must be appended to the `tests` list of the corresponding aggregator, otherwise they never run.
- The aggregator only echoes failing case names; per-case detail is in `%TEMP%\_tmp_*.txt` (or run that case alone).

## Build

Run `build.bat` to compile the script into a standalone `output\zestcaps_v<version>.exe` (requires AutoHotkey v2 and the Ahk2Exe compiler).

Pushing a `v*` tag triggers GitHub Actions to build and publish a Release. Gates, in order: full `#Include`-chain syntax validation (`#Warn All`, must be output-silent), Yunit unit tests, and runtime load smoke; a tag that disagrees with `APP_VERSION` fails the build. GUI regression is non-blocking in CI — see the previous section.

## Acknowledgements

Parts of this project's design were informed by the following open-source projects on GitHub. Thanks to their authors:

- [**ALTRun**](https://github.com/zhugecaomao/ALTRun) (GPL-3.0, AutoHotkey) — a lightweight Alfred-style launcher for
  Windows. The launcher's interaction flow, the way indexes and matching are organised, and several engineering
  practices (in-house test harness, error fallback and log throttling) were inspired by it.
- [**sniplite**](https://github.com/MrTangLuyao/sniplite) (MIT, assembly + C) — a tiny screenshot / pin tool with OCR
  and long-screenshot support. The interaction design of region selection, pinning and scrolling capture was informed
  by it.

Both are open-source projects on GitHub. Only design ideas and interaction patterns were referenced; all code here is an
independent implementation — ALTRun is GPL-3.0 and none of its code was copied.

## License

This project is released under the [GNU Affero General Public License v3.0](LICENSE), allowing free use, modification, and distribution; if you provide the service over a network, you must offer the corresponding source to users as required by the license. See the [LICENSE](LICENSE) file for details.

Copyright (C) 2026 tiantian.

The published executable embeds AutoHotkey v2 (GPL-2.0) and other third-party components. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for details.