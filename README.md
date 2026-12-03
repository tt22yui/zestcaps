# ZestCaps

> **简体中文 | [English](README.en.md)**

> v0.5.10 — [AGPL-3.0](LICENSE)

[![license](https://img.shields.io/badge/license-AGPL--3.0-blue.svg)](LICENSE)

macOS 式 CapsLock 输入法切换增强工具：短按切中英、长按切大小写，并集成应用启动器、输入状态指示器、剪贴板历史、截图（含滚动截图与文字识别）等日常小工具。基于 AutoHotkey v2 编写，绿色免安装。

## 缘起

一直觉得 macOS 上的 CapsLock 切换输入法功能很好用，但 Windows 平台上似乎没有特别好的替代品。于是借着 AI 的东风，自己打造了一个 CapsLock 切换输入法工具，并加入了日常常用的小工具，如截图、剪贴板历史等功能。

## 主要功能

> 除 CapsLock 键增强与启动器热键外，其余功能首次运行时**默认全部关闭**，请在设置窗口中按需开启。

### 1. CapsLock 键增强

- **短按**（0.3 秒内释放）：切换中英文输入法
- **长按**（超过 0.3 秒）：切换 CapsLock 大小写状态
- 普通窗口直接下发 IME 消息，不产生多余按键；浏览器内核类应用（WebView2 / Tauri / Electron，
  如 VS Code、zgit）的输入法走 TSF，消息改不动真实状态，会自动改用真实按键切换
  （默认 `Ctrl+Space`，想用 `Shift` 可改 `src\Config\Config.ahk` 的 `IME_TSF_TOGGLE_KEY`）

### 2. 输入状态指示器

- 鼠标处于文本输入形态时，在光标旁实时显示当前输入法状态：`中` / `英` / `A`
- **两条检测通道**：普通窗口用 `WM_IME_CONTROL` 实时读真实状态；WebView2 / Tauri 这类没有经典 IMM
  上下文的窗口，改读「焦点子窗口自己的 IME 窗口」的开关位（同一套消息，但必须取子窗口 —— 顶层窗口
  那个只是影子，既不跟随真实状态、写它也不生效）
- **按进程独立记忆**输入法状态，切换窗口自动恢复（同一进程的多个窗口共享一份状态；WebView2/Tauri 场景下窗口句柄不稳定，故用进程名作稳定跟踪键）
- 状态缓存 + 变化时才重绘，防闪烁、低资源占用
- 设置窗口可随时开关（默认关闭）

### 3. 剪贴板历史（Ctrl+Shift+V）

- 按下快捷键在鼠标**右下方——输入法指示器的位置**弹出剪贴板历史浮窗（默认 10 行，超出可滚动；
  浮窗打开期间指示器自动隐藏、关掉再恢复，两者不会互相遮挡），**点击某行即按其原始格式粘贴**回原窗口
- 每行行首带序号，鼠标悬停整行高亮；每行另带两个按钮：「纯文本粘贴」（去除格式与首尾空白后粘贴）
  与「编辑」（就地改写），按钮带悬停提示
- 编辑态自上而下是「标题条（第几条 + 实时字数）→ 输入卡片 → 操作条」：**输入即保存**（没有保存
  按钮，关掉浮窗也不丢），操作条右侧为「返回」（回列表继续挑）与「粘贴」（用强调色：把编辑后的
  文本粘回原窗口）两个按钮；卡片内文本自带边距，文本超出可视区时右侧出现滚动条（可拖动 / 点轨道
  翻页，短文本时自动收起），也支持滚轮或键盘滚动，另有 `Ctrl+Enter` 粘贴、`Esc` 返回。
  编辑框清空后**离开编辑态**才删除该条（避免「全选重打」的中途空档把条目删掉）
- 支持**置顶收藏**常用项：置顶项永远排在最前，且不计入条数上限、永久保留
- 历史**明文落盘**（`Data\clipboard.txt`，UTF-8 无 BOM），跨重启自动恢复
- 条数上限默认 50、可在设置窗口调整（10–500）；重复内容自动「移到顶部」而不新增
- 支持**保留时间**（`1 天 / 3 天 / 7 天 / 不限`，默认 `3 天`，设置窗口可调）：超过保留天数的普通历史
  在启动、每次新增、打开浮窗时自动清理，置顶项属收藏、永久保留（不受条数上限与保留时间影响）
- 仅记录文本；`↑`/`↓` 移动高亮选中项、`Enter` 粘贴选中项、`Home`/`End` 到首尾、`PgUp`/`PgDn` 翻屏，
  滚轮只滚动视图（选中项始终可见）；`Esc` 或失焦自动关闭，30 秒无操作也会自动关闭（编辑态同样
  按此收场：内容已实时保存，关掉不丢）
- 设置窗口可随时开关（默认关闭）

### 4. 区域截图（F1）

- 灰色半透明蒙版挖洞高亮选区 + 天蓝边框，悬停自动吸附窗口，拖动选择任意矩形区域
- **冻结画面**：按下 F1 的瞬间定格整个桌面（含所有显示器），选区在定格画面上进行，确认后立即恢复实时画面（内置开启）
- 双击选区快速复制到剪贴板并关闭，或经工具栏标注/保存/钉屏/复制；`Esc` 或右键取消，超时自动取消
- 确认后自动打开**标注编辑窗**：矩形/箭头/椭圆/文本/马赛克/画笔六个工具，支持撤销与清除，也可复制/保存/钉屏
- 支持一键**钉屏**（置顶显示、可拖动、右键关闭）、复制或保存为 PNG
- 设置窗口可随时开关（默认关闭）

### 5. 文字识别（OCR）

- 截图工具栏（选区阶段与标注编辑窗各有一枚）点「文字识别」：选区阶段识别选区里的画面，编辑阶段识别
  合成后的整张图，结果出现在可编辑的结果窗里 —— **OCR 必有错字，能就地改了再复制**才实用
- **双引擎**：默认用系统自带的 `Windows.Media.Ocr`（零体积、离线、免安装）；把 RapidOCR-json
  解压到 `Runtime\Ocr\` 后会自动优先用它（模型 + 运行时约 30MB，**不进仓库**，绿色包体积优先）
- 内置模块失败或超时（8 秒）自动降级回系统引擎，最终失败的原因直接显示在提示窗，不会「点完没反应」
- 系统没装中文语言包时，结果窗顶部会警示「中文可能整段丢失」（系统引擎此时只认拉丁字母与数字）
- 中文结果自动去掉系统引擎逐字插入的空格（「截 图 工 具」→「截图工具」），中英之间的空格保留
- 引擎选择等参数硬编码在 `src\Config\Config.ahk`（`OCR_ENGINE` 等），设置窗口不提供开关

### 6. 滚动截图（长截图）

- 在截图工具栏点击「滚动截图」（`↕`）进入；进入后**由你自己滚动页面**（滚轮、键盘、拖滚动条都行），
  程序只负责每 100ms 抓一帧并拼接 —— 自动投递滚轮的方案对 Chromium 平滑滚动、虚拟列表、自绘控件
  经常无效，还会与手动滚动打架
- 逐帧用「逐行哈希投票」判断这一帧该接到画布哪一行，固定头尾（导航栏、底栏）与页面动画不会把拼接带偏；
  某一段对不上时，提示条会直接写「往回滚一点」
- 选区下方提示条显示已拼接的高度与「完成 / 取消」，右侧缩略条显示整张长图的进度
- 画面连续静止 3 秒自动收尾，也可点「完成」立即结束；`Esc` 或右键取消，另有 3 分钟安全超时
- 完成后自动打开**标注编辑窗**，可继续标注 / 复制 / 保存 / 钉屏
- 全程隐藏输入状态指示器、光标不动，不会把徽标、悬停高亮或提示框带进画面；适用于网页、聊天记录、
  文档等可滚动内容，仅支持向下滚动

### 7. 启动闪屏动画

- 启动时显示暗色圆角卡片：标题 + 底部 `中/英/A` 芯片循环点亮（绿→蓝→橙）
- 淡入淡出自动关闭，定时器驱动，不阻塞热键注册
- 基于 GDI+ 分层窗口绘制，无需任何图片资源
- 默认关闭

### 8. 启动选项

- **开机自启**：通过开始菜单启动文件夹的快捷方式实现，设置窗口一键开关；默认关闭
- **创建桌面快捷方式**：在桌面生成 `ZestCaps.lnk`，设置窗口一键开关；默认关闭（勾选后创建，取消勾选即删除）

### 9. 定时清空回收站

- 按每天固定时刻，自动清空回收站中**删除时间超过保留天数**的项（「保留近期 N 天」策略）
- 设置窗口可配置：开关、保留天数（7 / 15 / 30 常用档位，可自定义任意 ≥1 的值）、每日执行时刻（时/分微调，24 时制）
- 定时器为一次动态排程，仅在接近执行时刻前唤醒一次，空闲时零负载
- 启动补跑：若上次运行后已错过每日执行时刻（关机 / 休眠 / 未启动），启动时立即补清一次，不会「漏过就不清」
- 设置页显示「下次执行」与上次清理结果（时间 / 删除项数 / 释放空间），并提供**立即清理**按钮
  （按已保存的参数执行，编译版可用）
- 默认关闭

### 10. GitHub 自动更新（仅编译版）

- 设置窗口「关于」页提供「检查更新 / 下载并更新」按钮，点击后异步查询 GitHub 最新 Release
- 语义化版本比对 + SHA256 校验，确认后下载并延迟自动替换、重启
- 启动时静默检查（编译版恒定执行、无开关）：失败或已最新都不打扰；发现新版本只给**托盘图标加红点**
  （悬停提示带版本号、右键菜单顶部多一条「有新版本 vX — 点击更新」），**不弹窗**
- 下载/校验/替换的失败原因会直接显示在设置窗口（并写调试日志），不会「点完没反应」
- 基于运行文件的真实路径自我替换，exe 改名也能正常更新
- 仅编译为 exe 后生效；源码运行会提示不可用

### 11. 空闲自动复位到英文

- 开启后（需同时开启输入状态指示器），键盘空闲超过设定时长自动**关闭 CapsLock 并切回英文**，避免中文/大写状态残留导致快捷键失效；空闲时长提供 `10 分钟 / 30 分钟 / 60 分钟` 三档，默认 `10 分钟`
- 复位时闪一下输入状态指示器反馈；仅在「键盘」空闲时触发（鼠标移动不算输入），同一段空闲只复位一次
- 默认关闭

### 12. 应用启动器（Alt+空格，可在设置里关闭）

- 按 `Alt+空格` 弹出**横版浮窗**：搜索框 + 分段内容（应用与引擎的磁贴网格 / 命令与网页直达列表）+ 状态栏；
  窗口宽固定、高度随结果多少变化
- **三步流程**：① 解析关键字 → ② 分流 → ③ 执行
  - **网址直达**：输入 `github.com`、`https://…`、`localhost:3000` 或本地路径（`D:\xxx`），
    直接给一张「网页直达」卡片，`Enter` 用浏览器打开（裸域名自动补 `https://`）；
    同一屏下还会并排给出两个引擎磁贴，想拿这串字符去搜也随时能搜
  - **有应用结果**：应用磁贴网格（每行 6 个），Bing / Google 两个引擎磁贴**并排**并入同一段的末尾
    （垫在应用之后：默认选中的仍是匹配最好的应用，回车不会变成搜索；两行封顶时只砍应用、绝不砍引擎）
  - **没有应用结果**：只剩一行两个引擎磁贴（并排）—— 这时 `Enter` 直接去搜，不会卡在「没找到」
- **网页搜索**：**Bing 与 Google 两个磁贴并排显示，点哪个就用哪个搜**（`Enter` 也行）。
  **默认引擎排最左**，另一家紧随其后；换过的引擎会被记住，下次打开它就排在第一位。
  `Alt+1 / Alt+2` 对应磁贴**从左到右**的顺序（= 屏幕上第 N 格），按下即用当前关键词直接搜；
  没有关键词时只切默认引擎，两格的位置随之互换 —— 快捷键与眼睛看到的顺序永远一致。
  引擎和应用**用同一套磁贴**渲染（72 背板 + 40 图标 + 两行名称），只是内部多一个类型字段区分
  （`app / engine / url / cmd`）：它长着应用的样子，右键菜单第一项写的是「搜索」
- 选择与执行：`← → ↑ ↓` 二维导航（可跨段）、`Enter` 运行 / 打开 / 搜索、
  `Ctrl+Enter` 在资源管理器里定位该条目（选中它对应的快捷方式）、`Esc` 关闭；
  以 `>` 开头直接执行命令
- **右键项菜单**：`打开` / `用管理员打开`（.lnk、exe、手写命令可用；网址、引擎磁贴、UWP 置灰）/
  `打开目录` / `打开目标`。后两项容易混，区别就在「定位谁」：
  **`打开目录` 定位条目自己的路径**（.lnk 应用打开的就是那个快捷方式所在的文件夹，并在资源管理器里选中它），
  **`打开目标` 定位快捷方式指向的程序** —— 打开目标 exe 所在目录并选中该 exe；
  只有「路径是 .lnk 且目标能解析成真实文件」时才可用，所以 UWP、网址、引擎磁贴、
  非 .lnk 的手写项一律置灰，目标已卸载或指向目录的快捷方式同样置灰。引擎磁贴的第一项写作 `搜索`
- 输入名称即可模糊匹配**四处快捷方式**：任务栏固定项、桌面（用户 + 公共）、快速启动栏、开始菜单，
  外加 `[LauncherApps]` 手写项与应用商店（UWP）应用（「终端」「计算器」「设置」这类也搜得到）；
  词首字母也能命中（如 `vsc`）。同名快捷方式只保留一条，优先级 **任务栏 > 桌面 > 快速启动 > 开始菜单**——
  你钉到任务栏、放到桌面，就说明这个比安装器写进开始菜单的更常用
- **拼音**：中文应用不必切中文输入法，用拼音就能搜 —— 首字母（`wx` → 微信）与全拼（`weixin`）都支持，
  中英混排的名称也能拼（`Axure 原型` → `ayx` / `axureyuanxing`）；纯英文应用的结果与匹配顺序不受影响
- **空输入首页**只有一段「常用」：按使用次数排序（纯次数，不做时间衰减；**用过 ≥2 次**才进这一段，
  同次数按最近一次使用时间靠前的排前面）。任务栏固定项不再单独成段：它们照样进索引、能搜到、能启动，
  启动后同样计入次数 —— 攒够 2 次自然会出现在这一段；
  **只有应用会进这一段** —— 执行命令、网页搜索都不计入；
  记录存在 `Data\launcher_usage.ini`，只记应用名、次数与最后使用时刻，不含任何输入内容。
  搜索结果的加权同样按次数算（每多一次 +3，上限 30），只在匹配档位相同时用来把常用的顶到前面。
  桌面快捷方式不置顶：桌面上常混着安装包与资料，全铺上来是噪音，它们通过「常用」自然浮现
- **图标与深色**：每个应用带自身图标（图标取自快捷方式目标；取不到就画「首字色块」）；
  **引擎磁贴用官网的 favicon**（首次用到时后台下载一次 Bing / Google 的 `favicon.ico`，缓存在
  `Data\launcher_icons\`，之后离线可用；抓不到就退回「品牌色块 + 首字母」，所以 Bing / Google 的辨识色不会丢）；
  界面跟随系统深浅色，深色下窗口、网格、引擎磁贴统一上暗色；窗口圆角在 Win11 由 DWM 抗锯齿、
  Win10 用窗口区域裁剪（边缘有整像素阶梯，绘制层沿最外圈补了一道描边压住）
- **底部状态行**：左侧显示选中项的来源徽章 + 路径（直达显示完整 URL、引擎显示「用 X 搜索：关键词」），
  右侧按当前类型切换键位提示
- 开关与快捷键都在设置窗口「启动器」页（点键位直接按下组合键录制）：关掉「启用应用启动器」后
  **不再注册热键**（键位框同时置灰），被其他程序占用时不会注册，日志里会写明实际失败的键
- 可在 `config.ini` 的 `[LauncherApps]` 段手写条目：`名称=程序路径 / 整条命令行 / 网址`
- 应用索引会在**每次打开启动器时检查一次**：上述几个来源目录有增删（刚装的软件、刚放到桌面的快捷方式），
  或距上次构建超过 5 分钟，就在后台重建（约 60ms）并刷新列表 —— 装完软件、新增快捷方式都不必重启程序
- 应用商店（UWP）应用清单由 `scripts\list-start-apps.ps1`（`Get-StartApps`）生成，缓存在 `Data\launcher_uwp.txt`；
  只保留 `shell:AppsFolder` 真能启动的条目（AUMID 与 `Microsoft.AutoGenerated.*`）——`Get-StartApps` 还会
  返回开始菜单里的普通程序/网址（AppID 是路径或 URL），那些打不开且已由 `.lnk` 覆盖，混进来只会标错来源
- 缓存缺失或超过 7 天才在后台刷新一次（不阻塞打开），所以**新装的应用**要等缓存刷新或删掉该文件后才出现

## 输入法检测原理

```text
检测（每 10ms 一次，IND_UPDATE_INTERVAL）
├─ 窗口有经典 IMM 上下文（ImmGetContext ≠ 0）
│    └─ WM_IME_CONTROL 读 Open / Conv → 真实状态
└─ TSF-only 窗口（ImmGetContext = 0；WebView2 / Tauri / Chromium）
     ├─ 读「焦点子窗口」的默认 IME 窗口 Open 位（1 = 中文 / 0 = 英文）→ 真实状态
     └─ 读不到时才退回「按进程缓存的上次切换结果」

切换（CapsLock 短按）
├─ 经典窗口：WM_IME_CONTROL 直接设 Open + Conv（无按键副作用）
└─ TSF-only 窗口：发真实按键（默认 Ctrl+Space，带 80ms 按压时长）
     —— 这类窗口的 IMM 状态只是影子，写它改不动真实输入法；
        瞬时按键也会被输入法当抖动忽略，所以必须带按压时长
```

> 判定与指示器共用同一套读法，避免出现「能切换但徽标反着显示」。没有缓存的窗口优先用键盘布局推测
> （非中文布局 → 英文），中文布局无法确定时按进程缓存。

## 文件结构

```text
Main.ahk              主入口：只有 #Include 与启动编排（热键/worker 分流在 src\App\）
config.ini            功能开关与可配置快捷键（首次运行自动生成，设置窗口保存时写回）
src\
├── App\
│   ├── Entry.ahk       后台 worker 分流（--recycle-clean，最先执行，命中即跑完退出）
│   └── Boot.ahk        固定热键定义 + 启动编排（AppStart：快捷方式补齐 / 注册热键 / 剪贴板 / 启动器 / 更新检查）
├── Config\
│   └── Config.ahk      配置（参数与功能开关，从 config.ini 读取）
├── DebugLog\
│   ├── DebugLog.ahk    调试日志
│   └── GlobalError.ahk 全局未捕获错误处理（写日志、防弹框；同一位置重复错误只计数，日志关闭也留痕）
├── Startup\
│   └── Startup.ahk     开机启动检测与切换
├── DesktopShortcut\
│   └── DesktopShortcut.ahk  桌面快捷方式创建与删除
├── Splash\
│   └── Splash.ahk      启动闪屏动画（GDI+ 分层窗口，纯代码绘制）
├── Indicator\
│   ├── IME.ahk         输入法中/英文状态检测（WM_IME_CONTROL；TSF-only 窗口改读焦点子窗口的 IME 窗口）
│   ├── Visual.ahk      纯逻辑：按 CapsLock / 中英状态选标签与配色（便于单测）
│   └── Indicator.ahk   输入状态指示器（GUI、跟随鼠标、防闪烁缓存）
├── InputSwitch\
│   ├── CapsLock.ahk    CapsLock 键行为实现（短按/长按分发；按窗口类型选 IME 切换通道）
│   └── AutoResetEnglish.ahk  空闲自动复位到英文（依赖指示器）
├── Clipboard\
│   ├── Clipboard.ahk   剪贴板模块入口（按序 include 下列文件）
│   ├── Text.ahk        纯函数层（清洗/转义/记录编解码/预览/排序/上限）
│   ├── Store.ahk       落盘层（明文持久化、防抖写盘、退出落盘）
│   ├── History.ahk     数据层（采集/去重/置顶/编辑，不含 UI）
│   ├── ListUI.ahk      剪贴板历史浮窗入口（常量 + 会话状态 + 开关/空闲兜底，include 下列子模块）
│   └── ListUI\
│       ├── Build.ahk   控件池装配（外框 / 行 / 按钮 / 编辑态控件）
│       ├── Render.ahk  渲染映射（行三态配色 + 序号/文本/Tag）与悬停提示
│       ├── Motion.ahk  落位 / DPI 换算 / 进出编辑态形变补间
│       ├── Reorder.ahk 置顶重排滑动动画
│       ├── Edit.ahk    编辑态进出 + 粘贴出口
│       └── Events.ahk  点击回调 + 键盘 / 滚轮 / 鼠标 / 焦点事件
├── Launcher\
│   ├── Launcher.ahk    应用启动器（三步流程 / 二维导航 / 动态高度 / 键鼠事件 / 索引刷新）
│   ├── Layout.ahk      分段几何（段→行→单元；绘制与点击命中共用，可单测）
│   ├── Paint.ahk       Gdip 绘制层（磁贴网格 / 命令列表 / 直达卡片 / 状态栏）
│   ├── WebSearch.ahk   网址判定与归一化 / UTF-8 百分号编码 / Bing 与 Google 引擎表（纯函数）
│   ├── WebIcon.ahk     引擎图标缓存（后台拉官网 favicon → Data\launcher_icons，完成即刷界面）
│   ├── Pinyin.ahk      拼音支持（汉字→音节查表、全拼/首字母派生；惰性建表，纯逻辑可单测）
│   ├── PinyinData.ahk  拼音数据（GB2312 常用字 6763 个，按音节分组；由 scripts\gen-pinyin-data.ps1 生成）
│   ├── Match.ahk       名称打分与取前 N（纯函数；文本档 + 拼音档 + 常用加权 / 常用排序）
│   ├── Index.ahk       索引：任务栏 / 桌面 / 快速启动 / 开始菜单的 .lnk + [LauncherApps] 手写项 + UWP 缓存
│   └── Usage.ahk       常用（使用次数）存储与加分（纯函数可单测）
├── RecycleBin\
│   └── RecycleBin.ahk  定时清空回收站（保留 N 天，每日固定时刻触发）
├── Hotkeys\
│   └── Hotkeys.ahk     可配置快捷键（读取/注册/校验，存 [Hotkeys] 段）
├── Settings\
│   ├── Settings.ahk    设置窗口入口（include 下列子模块；含重启/关闭小工具）
│   ├── Window.ahk      窗口骨架（左侧导航 + 八个页面）与各页控件构建
│   ├── HotkeyBox.ahk   热键录制框（点击录制 / Esc 取消 / 录制期间挂起自身热键）
│   ├── Save.ahk        保存配置、参数校验、时刻/秒数解析
│   └── Update.ahk      「检查更新 / 下载并更新」按钮交互
├── Updater\
│   ├── Updater.ahk     GitHub 自动更新（仅编译版：检查/版本比对/更新流程）
│   └── Download.ahk    下载 + SHA256 校验 + cmd 延迟替换并重启
├── Screenshot\
│   ├── Screenshot.ahk  区域截图主流程（选区 overlay/截图/标注编辑窗）
│   ├── Editor.ahk      标注编辑窗入口（全局状态 + ShowEditor，含下列子模块）
│   ├── Editor\         标注编辑子模块（机械拆分，仅搬运）
│   │   ├── Render.ahk      分层渲染与标注绘制（矩形/箭头/椭圆/文本/马赛克/画笔）
│   │   ├── Input.ahk       鼠标交互、拖动、圆环光标
│   │   ├── Text.ahk        文本标注输入覆盖窗
│   │   ├── Toolbar.ahk     编辑/选区共用工具栏（构建/悬停/定位/动作分发）
│   │   ├── Output.ahk      复制/保存/钉屏与弹窗时覆盖层隐藏
│   │   └── Lifecycle.ahk   会话清理、钉屏就地转移、尺寸变化同步
│   ├── Selection\      选区子模块
│   │   ├── Select.ahk      选区主流程（overlay/悬停/拖动/微调/动作工具栏）
│   │   ├── Hud.ahk         选区 HUD（尺寸/坐标徽标 + 首次使用提示条）
│   │   ├── WindowFind.ahk  鼠标下真实窗口查找（跳过覆盖层）
│   │   └── WindowList.ahk  会话内窗口列表（每会话 EnumWindows 一次，悬停只做矩形包含）
│   ├── Pin.ahk         截图钉屏（置顶/拖动/右键关闭）
│   ├── Scroll\
│   │   ├── ScrollCapture.ahk  滚动截图主流程（用户手动滚动 + 定时抓帧，画面静止自动收尾）
│   │   ├── ScrollCanvas.ahk   拼接引擎（只追加画布 + 逐行哈希投票定位，抗固定头尾与动画）
│   │   └── ScrollUI.ahk       滚动界面（下方提示条 + 选区右侧缩略进度条）
│   └── Common\
│       ├── Overlay.ahk     覆盖层共享组件（蒙版挖洞 + 4 条边框）
│       ├── FreezeFrame.ahk 冻结帧（按下热键抓整屏快照，选区期间画面定格）
│       ├── VectorIcon.ahk  工具栏矢量图标（自绘，替代图标字体）
│       └── ToolbarUI.ahk   工具栏通用组件（色块/扁平按钮/悬停）
├── Ocr\
│   ├── Ocr.ahk         文字识别门面（结果窗 / 提示窗 / 文本清理，截图工具栏只认 OcrRun）
│   ├── OcrEngine.ahk   双引擎调度（统一结果结构 + 引擎选择 + 失败自动降级）
│   ├── EngineSystem.ahk 系统 Windows.Media.Ocr 引擎（零体积、离线）
│   ├── EngineExternal.ahk 外部 RapidOCR-json 引擎（可选组件，放 Runtime\Ocr\）
│   └── OcrModule.ahk   外部模块就绪判定
├── Lib\
│   └── Gdip_All_v2.ahk 第三方 GDI+ 库（截图/闪屏；第三方库统一放这里，不与自研工具混放）
├── Common\
│   ├── Monitor.ahk     显示器/工作区查询（截图与剪贴板浮窗共用）
│   ├── Theme.ahk       深浅色判定 + 调色板（浮窗/工具栏/提示条共用的单一来源）
│   ├── Anim.ahk        补间与缓动曲线（窗口形变、置顶滑动、工具栏过渡共用）
│   ├── Shortcut.ahk    快捷方式维护（开机启动与桌面快捷方式共用）
│   └── UiKit.ahk       窗口消息小工具（光标取点、WM_MOUSELEAVE 预约，截图工具栏与剪贴板浮窗共用）
└── TrayMenu\
    ├── TrayMenu.ahk     托盘菜单初始化（设置/重启/退出；左键单击托盘图标打开启动器）
    └── TrayBadge.ahk    托盘红点（有新版本：运行期合成带红点的图标 + 悬停提示 + 菜单入口）
build.bat                编译脚本（输出 output\zestcaps_v<版本>.exe）
scripts\read-version.ps1 版本号解析（build.bat 与 CI 共用，避免解析规则漂移）
scripts\list-start-apps.ps1 应用清单（Get-StartApps → 「名称<TAB>AppID」，启动器 UWP 缓存用）
scripts\fetch-engine-icons.ps1 引擎图标下载（官网 favicon → Data\launcher_icons\<引擎id>.ico）
scripts\gen-pinyin-data.ps1 生成拼音表（pinyin-data → src\Launcher\PinyinData.ahk，可重复跑）
test\                    测试：Yunit 单测 / GUI 回归 / 加载冒烟 / 沙箱运行器（见「测试」一节）
```

> 约定：入口 `Main.ahk` 位于仓库根目录，只做 `#Include`；CapsLock 固定热键定义在 `src\App\Boot.ahk`，
> 其余快捷键在 `src\Hotkeys\Hotkeys.ahk` 动态注册（可配置）；各功能实现放在 `src\<模块名>\` 文件夹内，
> 第三方库统一进 `src\Lib\`，自研共享工具进 `src\Common\`。
>
> 运行期数据与入口同级，均不入库：`config.ini`（开关与快捷键）、`Data\`（剪贴板历史明文）、`Log\`（调试日志）。旧版本把它们放在 `src\` 下，首次启动会自动搬迁到根目录。

## 配置说明

- `config.ini`：功能开关与可配置快捷键
  - 功能开关初始状态，设置窗口保存时自动写回（注意分段：`IndicatorEnabled` 在 `[Indicator]` 段，其余开关在 `[Features]` 段，回收站与剪贴板参数各有独立段）：
    - `[Indicator]` 段：`IndicatorEnabled`
    - `[Features]` 段：`ClipboardListEnabled`、`ScreenshotEnabled`、`SplashEnabled`、`StartupEnabled`、`DesktopShortcutEnabled`、`RecycleBinEnabled`、`AutoResetEnglishEnabled`、`LauncherEnabled`（应用启动器，**默认 1**，关闭后不注册热键）
    - `[LauncherApps]` 段：手写启动项，一行一个 `名称=目标`（目标可填程序路径、整条命令行或网址；`;` / `#` 开头的行视为注释）
    - `[Clipboard]` 段：`Limit`（剪贴板历史条数上限，10-500，只限制普通历史）、`KeepDays`（保留时间，`0` = 不限，只清理普通历史）
    - `[RecycleBin]` 段：`KeepDays`（保留天数）、`Time`（每日执行时刻 `HH:mm`）
    - `[AutoReset]` 段：`IdleSeconds`（空闲复位秒数，仅接受 10/30/60 分钟档位即 600/1800/3600，非档位取值归一到最接近的档位）
  - 可配置快捷键（`[Hotkeys]` 段：`ClipList`、`Screenshot`、`Launcher`，存 AHK 原生格式如 `^v`、`F1`、`!Space`）：
    在对应功能页（剪贴板 / 截图 / 启动器）点击键位后按下组合键即可录制（Esc 取消、退格清除、可恢复默认），保存后重启生效
- `src\Config\Config.ahk`：其余参数硬编码
  - 菜单文字（`MENU_TITLE`、`MENU_SETTINGS`、`MENU_RESTART`、`MENU_EXIT`）
  - 指示器文字/颜色/尺寸/偏移/字体（`IND_*`）
  - CapsLock 短按/长按判定阈值（`CAPS_*`）
  - 空闲自动复位到英文阈值（`AUTO_RESET_*`、`AutoResetIdleSeconds`）
  - 回收站保留天数/执行时刻（`RB_*`、`RecycleBinKeepDays`、`RecycleBinTime`）
  - 剪贴板历史上限范围 / 保留时间档位与落盘路径（`CLIP_LIMIT_*`、`CLIP_KEEP_DAYS_*`、`CLIP_MAX_ITEM_CHARS`、`CLIP_STORE_*`、`ClipListLimit`、`ClipKeepDays`）
  - 启动闪屏尺寸/时长/配色（`SPLASH_*`）
  - 截图/选区/标注编辑窗参数（`SCREENSHOT_FREEZE`、`SCREENSHOT_FILENAME`、`SEL_*`、`EDIT_*`、`SCREENSHOT_TIMEOUT_MS` 等）
  - 滚动截图参数（`SCROLL_TICK_MS`、`SCROLL_IDLE_MS`、`SCROLL_TIMEOUT_MS`、`SCROLL_TIP_*` 等）
  - 文字识别参数（`OCR_ENGINE`、`OCR_MODULE_DIR`、`OCR_EXTERNAL_TIMEOUT_MS`、`OCR_EXTERNAL_MAX_SIDE_LEN`、`OCR_COMMON_MAX_DIM` 等）

修改后需重启脚本生效。

## 安装使用

1. 安装 [AutoHotkey v2.0](https://www.autohotkey.com/) 或更高版本
2. 克隆或下载本仓库
3. 双击根目录的 `Main.ahk` 运行
4. 托盘图标右键「设置...」：左侧导航切换八页，每个功能的开关与自己的快捷键在同一页

## 测试

测试脚本位于 `test\`，均以退出码判定（0 = 通过），用已安装的 AutoHotkey v2 解释器执行：

| 套件 | 入口 | 说明 |
|------|------|------|
| 单元测试 | `test\run_all_tests.ahk` | Yunit 纯逻辑单测（无窗口），逐个运行 `test\<模块>\test_unit_<模块>.ahk`，并在各目录下输出 `junit_unit_*.xml` |
| GUI 回归 | `test\run_gui_tests.ahk` | 会创建真实窗口的交互回归（工具栏/选区/编辑窗/钉屏/设置窗/剪贴板浮窗/启动器/托盘），**需要可交互桌面**；CI 不跑，**发布前须本地跑一次** |
| 加载冒烟 | `test\Load\test_*_load.ahk` | 执行各模块顶层代码，抓 `-validate` 抓不到的运行期加载错误（Gdip 初始化、托盘、热键注册等） |

```bat
AutoHotkey64.exe test\run_all_tests.ahk
AutoHotkey64.exe test\run_gui_tests.ahk
```

> 解释器不在 PATH 中时用完整路径，如 `C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe`。

- 单跑用例：直接运行对应的 `test_*.ahk`（stdout 有重定向时可见逐条 `PASS` / `FAIL`）。
- **推荐在 Windows 沙箱里跑 GUI 套件**（需已启用「Windows 沙盒」功能）：不抢鼠标、不弹窗、不写你的真实
  `config.ini`。开发期用常驻模式，省掉每轮的启动开销：

  ```bat
  REM 首次：起沙箱并跑一轮；之后每次调用只投递请求（每轮约 30s）
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -KeepOpen
  REM 收尾：关闭常驻沙箱
  powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -Stop
  ```

  不加 `-KeepOpen` 时是一次性模式（跑完自动关窗），适合 CI 或偶尔跑一次。
  仓库只读映射进沙箱、本机 AutoHotkey 只读映射；结果回传到 `%TEMP%\zestcaps_sandbox\runs\<时间戳>\`
  （含 `RESULT.txt`、两套日志、逐条 `tmpfiles\`、`junit\`）。`RESULT.txt` 里的 `SRC_HASH_MATCH` 为 `no`
  表示沙箱跑的不是当前工作区（同步期间改过文件），结果作废重跑。
- 新增单测：把脚本相对路径追加到对应聚合运行器的 `tests` 列表，否则不会被执行。
- 聚合器只回显失败用例名，逐条明细在 `%TEMP%\_tmp_*.txt`（或单跑该用例查看）。
- **脚本头门禁**：`powershell -ExecutionPolicy Bypass -File scripts\check_ahk_errorstdout.ps1`
  检查 `test\`（不含 `test\lib\`）与 `tmp\` 下会被单独运行的 `.ahk` 是否都带 `#ErrorStdOut`。
  缺了它，加载期错误（`#Include` 找不到文件、语法错）会在脚本执行前直接弹模态框打断桌面。

## 构建

运行 `build.bat` 可将脚本编译为独立的 `output\zestcaps_v<版本>.exe`（需已安装 AutoHotkey v2 及编译器 Ahk2Exe）。

推送 `v*` 标签会触发 GitHub Actions 自动编译并发布 Release。**CI 只打包、不跑测试**：唯一的门禁是 `tag` 与 `APP_VERSION` 一致（不一致直接失败），所以发布前的语法校验、单测与 GUI 回归必须在本地跑完（见上一节）。

## 致谢

部分设计思路参考了以下 GitHub 开源项目，感谢作者：

- [**ALTRun**](https://github.com/zhugecaomao/ALTRun)（GPL-3.0，AutoHotkey）—— 轻量的 Windows 版 Alfred。
  启动器的交互流程、索引与匹配的组织方式，以及若干工程实践（自测框架、异常兜底与日志限流）参考了它。
- [**sniplite**](https://github.com/MrTangLuyao/sniplite)（MIT，汇编 + C）—— 轻量截图 / 贴图工具，带 OCR 与长截图。
  截图选区、窗口枚举、钉屏与滚动截图的交互设计，以及工具栏矢量图标的画法参考了它。

两个项目均为 GitHub 开源项目。本项目只参考其设计思路与交互方式，代码均为独立实现 —— 其中 ALTRun 为
GPL-3.0，未复制其任何代码。

## License

本项目基于 [GNU Affero General Public License v3.0](LICENSE) 开源发布，允许自由使用、修改与分发；若通过网络向用户提供服务，需按协议向用户提供对应源码。详情见 [LICENSE](LICENSE) 文件。

Copyright (C) 2026 tiantian。

发布的可执行文件内嵌 AutoHotkey v2（GPL-2.0）等第三方组件，详见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
