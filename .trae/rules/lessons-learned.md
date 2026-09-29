---
alwaysApply: true
---

# 经验教训（Lessons Learned）

## 构建与 CI

- autohotkey.com 下载链接被 Cloudflare JS 挑战拦截，改用 GitHub Releases 下载 ZIP 免安装版本。
- GitHub Actions 中使用 `GITHUB_TOKEN` 访问其他仓库会返回 401，改用匿名 API 或其他下载方式。
- winget 安装 AutoHotkey 在 GitHub Actions 环境存在兼容性问题，已弃用。
- 使用 `&` 调用 `AutoHotkey64.exe` 无法获取 GUI 进程退出码，改用 `Start-Process -Wait -PassThru` 读取真实退出码。
- `build.bat` 的 `/silent` 参数会隐藏 Ahk2Exe 编译错误，需修改为捕获并打印真实退出码和输出。
- 本机 PowerShell 是 5.1、CI 是 PowerShell 7，**语法与行为差异会导致「本地通过、CI 失败」**：如 `$LASTEXITCODE` 对 GUI 程序、三元运算符 `? :`（5.1 不支持）等。CI 相关改动应优先沿用工作流中已验证的写法，或在 PS 7 下验证。

## AHK v2 实测陷阱

- **第三方库勿与 AHK 内置函数同名**：`src/Common/Gdip_All_v2.ahk` 末尾曾自定义 `IsNumber`/`IsInteger`，静默覆盖 AHK 内置同名函数（只认数字类型、不认 `"09"` 这类数字字符串），曾导致设置窗口「保存设置总是报清空时刻格式错误」与 `config.ini` 整数配置被静默回退默认值；且该问题只在真实运行环境（加载了 Gdip）复现，只加载 Config 的探针/单测里却正常，极易误判。**已修复：库内函数改名 `Gdip_IsNumber`/`Gdip_IsInteger`**。约定：**判断「字符串是不是数字」统一用项目内的正则封装 `IsIntText()`**，不要用内置 `IsNumber()`（后者还会接受 `1.5`/`1e3` 等写法）。
- **`MsgBox` 的选项串必须是 AHK 认得的写法**：图标关键字只有 `Iconx`（错误）、`Icon?`（问号）、`Icon!`（警告）、`Iconi`（信息），**没有 `IconQuestion`**。写了非法选项，`MsgBox` 直接抛 `Invalid option.`，而 `GlobalError.ahk` 的 `OnError` 处理器为防模态框阻塞脚本会 `return 1` 把异常**静默吞掉**（只写日志），表现为「界面上提示有新版本，然后毫无反应」——排查这类「静默无反应」时，**先翻日志里的 `全局异常` 记录**。凡是「用户看不到任何反馈」的交互，都别让关键动作只依赖一个可能抛错的调用。
- **AHK v2 的 `Map[key]` 读「缺失键」会抛 `Item has no value.`**（不是返回空串）：读可能不存在的键必须用 `Map.Get(key, 默认值)` 或先 `Map.Has(key)` 判断。曾因此让「发布未附带 exe 资源」分支在到达判断前就抛错，同样被全局处理器吞掉。项目内已封装 `UpdateResultField()` / `PendingUpdateField()` 兜底。
- **测试脚本的顶层变量都是脚本级全局**（与 `src` 下所有模块同处一个作用域）：命名必须避开 `src` 里的局部变量名（如 `btn`、`file`、`b`），否则触发 `#Warn All` 的 `LocalSameAsGlobal` 告警；测试要求 0 告警，故改名即可（如 `btn` → `updBtnCtrl`）。
- **全局状态的初始化必须早于其首次使用**：`src` 各模块大量用「顶层 `global X := 初值`」初始化状态，而自动执行段自上而下执行；若某函数的顶层调用排在初始化语句之前，函数内读 `X` 会抛 `This global variable has not been assigned a value`。加状态时一律把初始化放到文件顶部、任何顶层调用之前（v0.4.1 闪屏字体缓存即因此启动即崩，见 Splash.ahk / Indicator.ahk）。
- **AHK v2 无法销毁单个控件**：`Gui` 没有 `GetControls()`，`GuiCtrl` 也没有 `Remove()`/`Dispose()`（`Gui.__Enum` 能遍历，但同样删不掉控件）。需要「行数可变」的界面只能走**控件池**：一次性按最大行数建好（每行一个命中区 + 若干按钮），之后只靠 `Visible` 开关与改 `Text`/`Tag`/外观复用；要枚举已有控件用 `WinGetControlsHwnd("ahk_id " hwnd)` 配 `GuiCtrlFromHwnd(h)`。
- **未 `Show()` 的 Gui 窗口对 `WinExist`/`WinGetControlsHwnd` 不可见**（抛 `Target window not found`）：必须先 `Show()` 再建/枚举控件。另：`Gui` **没有 `Visible` 属性**（读它会抛 `no property named "Visible"`），判断窗口是否已显示用 `WinExist("ahk_id " hwnd)`；控件级 `.Visible` 才可读写。
- **`#Warn All` 的 `LocalSameAsGlobal` 告警往往不是命名噪音，而是真 bug**：函数里想写全局却漏进 `global` 声明列表时，该名字会**静默变成局部变量**，赋值写不到全局。剪贴板浮窗的 `ClipEditTip := 0` 就因此一直没被重置（由 `/validate` 门禁的告警暴露）。看到这条告警先怀疑「是不是少写了一行 `global`」，不要只想着改名绕开。
- **AHK v2 数字不可枚举、也没有 `Range()`**：`for i in 5` 抛 `Value not enumerable`，`for i in Range(1,5)` 抛 `UseUnsetLocal`。固定次数循环统一用 `Loop N` + `A_Index`。
- **`try ... catch` 的 catch 必须成块**：`try x catch return 0` 报 `Invalid class. Specifically: return 0`，必须写成 `catch { return 0 }`。
- **输出参数必须传引用（`&`）**：`ClipStoreLoad(&items)`；传数组名会报 `requires a variable reference, but received an Array`。
- **运行期异常必须有兜底，否则模态框卡死脚本**：`#ErrorStdOut` 只覆盖加载期，运行期未捕获异常会弹窗等待点击、脚本线程停住（表现为测试看门狗超时、应用「点了没反应」）。测试脚本应装 `OnError`，把 `err.Message`/`err.What` 落盘后 `ExitApp 1`；排查 GUI 测试时把关键状态（行号/编辑态/条数）一并写进断言信息，比事后猜「Invalid index 是哪一处」快得多。
- **`WM_MOUSEWHEEL` 的增量是「有符号 16 位」的高位**：wParam 是无符号 32 位，低 16 位是按键状态、高 16 位是滚轮增量。向下滚一格的 wParam 是 `0xFF880000`，直接 `(w >> 16) / 120` 得到的是 **65416/120≈545**（滚一格就跳到最底）；必须先 `delta := (w >> 16) & 0xFFFF`，再 `if delta >= 0x8000` 减 `0x10000` 才是 `-120`。构造测试数据也要用 `((delta & 0xFFFF) << 16)` 的**无符号 32 位**形状——用 `delta << 16` 会被符号扩展成 64 位、右移后恰好「看起来对」，反而把这个 bug 掩盖过去。
- **`OnClipboardChange` 的触发时机不可靠**：一次外部复制通常触发**两次**事件，第一次读到的可能仍是旧内容（应用先 `EmptyClipboard` 再 `SetClipboardData`，消息早于数据就位）；自己写剪贴板同样会触发。故采集不能写在事件里，应「事件里只 `SetTimer` 防抖，到期统一读一次」，并用全局标记抑制自写。
- **消息回调（`OnMessage`）的约定**：未处理的键/消息要 `return ""`（返回 `0`/`false` 会吞掉系统默认处理），只有真要消费时才 `return 1`；每个钩子都必须按 `hwnd` 参数过滤，否则会话外的消息会误触发；注册与注销必须成对（会话结束一律清干净）。
- **Gui 事件回调的形参绝不能写成 ByRef（`&info`）**：AHK v2 里 `Func(ctrl, &info)` 的 `&info` 是「按引用传参」，而 `OnEvent("Click", ...)` 传进来的只是一个整数，绑定当场抛 `Parameter #2 ... requires a variable reference`，**函数体一行都不执行** —— 四个点击回调（点行粘贴 / 置顶 / 纯文本 / 编辑）全写成 `&info`，整个功能就全废了，用户只看到「点了没反应」。写成普通形参 `(ctrl, info)` 即可。教训：**只直接调函数的测试会漏掉整条事件链路**，必须用真实消息驱动控件（`DllCall("SendMessage", "ptr", hwnd, "uint", 0x0201/0x0202, ...)`；`ControlClick` 对静态控件会报 `Target control not found`），且 AHK 对控件通知的派发不在 `SendMessage` 内同步完成，返回后要让消息循环跑一拍再断言。注意这条曾被「行背景盖住按钮」掩盖：点击根本到不了控件，改对形参也仍然点不动，两条缺陷必须各自钉断言。
- **AHK v2 的子控件 z 序是「先建的在上层」**（与「后加的在上面」的直觉相反）：`Gui.Add` 出的控件压在**之前**创建的兄弟控件之上。剪贴板行内按钮全点不动的真因就是这个——先建的行背景铺满整行、后建的三个按钮叠加其下，四个控件又都注册了 `Click`（AHK 自动补 `SS_NOTIFY` → 都对命中测试可见），于是铺满整行的背景把按钮整个盖住：点行内任何位置都命中背景，按钮永远收不到点击，点击一律退化成「点行粘贴」。**别靠创建顺序或 z 序语义来分派点击**：让可点区域**几何不重叠**最稳（行背景止于按钮列左侧、按钮铺满行高）；确需叠层时显式提层 `DllCall("SetWindowPos", "ptr", hwnd, "ptr", 0 /*HWND_TOP*/, "int",0,"int",0,"int",0,"int",0, "uint", 0x213 /*NOSIZE|NOMOVE|NOACTIVATE|NOOWNERZORDER*/)`。对照：同一文件里工具栏的装饰性外框叠在内层按钮之下却没事，是因为外框没注册 `Click` → 没有 `SS_NOTIFY` → 对命中测试透明，鼠标消息会穿到下层。
- **合成点击绕过命中测试，抓不到「控件被盖住」**：`SendMessage(WM_LBUTTONDOWN/UP)` 是直接投给目标控件的，z 序、`SS_NOTIFY`、命中测试全程不参与，所以「按钮压在背景下面」这种缺陷测不出来。必须补两条断言：① 问系统 `WindowFromPoint(控件中心)` 是否等于控件自身（`POINT` 要按 `int64` 打包成 `y<<32|x` 传：`DllCall("WindowFromPoint", "int64", pt, "ptr")`；屏幕坐标为负时先跳过）；② 几何不变式「行背景矩形与三个按钮矩形互不相交」。两条一起才能同时挡住「被盖住」与「重叠」两种写法。
- **`WM_KILLFOCUS` 的 wParam 才是「将要获得焦点的窗口」**（lParam 未使用；`OnMessage` 回调的第 4 个参数是消息的**目标**窗口 hwnd，也不是它）：弹窗式窗口做「失焦即关」时必须放过「焦点在自己子控件之间迁移」——进入编辑态把焦点交给多行 `Edit` 同样会收到 `WM_KILLFOCUS`，不过滤就会**一进编辑态就自杀**（表现为「点编辑按钮没反应」）。反过来，若误用 lParam / 目标 hwnd 来判断，那个值恰好总能被认成「自己人」，浮窗就**永不自动关闭**了。两个方向要各钉一条断言。
- **`MouseGetPos` 的第 4 个输出参数是 ClassNN 字符串，不是控件对象**：`MouseGetPos &x, &y, &win, &ctrl` 里 `ctrl` 是 ClassNN（v2 无 `ControlGetHwndUnderCursor`），写成 `ctrl.Hwnd` 会抛「String has no property named Hwnd」。要拿「光标下的控件」**直接用消息回调收到的 hwnd 参数**即可——鼠标消息直达光标下那个控件。前提是控件可命中测试：静态控件默认对命中测试透明（消息被父窗口吃掉），但 **AHK v2 给控件 `OnEvent("Click", ...)` 时会自动补 `SS_NOTIFY`**（注意 `SS_NOTIFY` 是 `0x100`，`0x200` 是 `SS_CENTERIMAGE`，别写错），所以注册了 Click 的控件天然可命中测试。
- **`OnMessage` 只在脚本消息循环里拦截队列消息**：`SendMessage` 直接调 wndproc、绕过队列，测试里自己发的消息不会触发 `OnMessage` 回调（要用 `PostMessage` + 等一拍；真实鼠标/键盘消息天然走队列）。而 Gui 控件通知（Click）由 AHK 自己排队派发，`SendMessage` 造的点击**返回后才生效**，断言前同样要等。
- **表达式跨行续行有硬限制**：AHK v2 不允许在表达式中间直接换行，`FileAppend "a" e.Message` 后面断行会报 `This line does not contain a recognized action.`；要么写成一行，要么在行尾留运算符、用未闭合括号包裹。另：变量名与函数名**共用全局命名空间**（如 `log` 撞内置 `Log()`、`ln` 撞内置 `Ln()`），消息回调统一加 `On` 前缀以避开同名函数/热键变量。
- **「显示顺序」不要当成数组的真实顺序**（数据建模教训）：把「置顶项提前」的排序结果原地压回数组，会永久破坏「新→旧」的新近顺序，使「置顶再取消」把该条留在最前。正确做法是数组始终保存**新近顺序**、显示顺序（置顶在前）按需派生；派生数组里装的是**同一批对象引用**，改属性即落回原数组，因此既不需要对象身份比较（AHK 的 `==` 对对象按值比较，同秒同文的两条会误判），也要用 `ClipDisplayIndex` 这类纯函数来换算「显示行号 → 真实下标」（可单测，删除/置顶不会改错条目）。
- **窗口没加 `-DPIScale` 时，`Gui.Move` 的坐标与尺寸会被 AHK 按 `A_ScreenDPI/96` 再缩放一次**，而 `MouseGetPos` / `GetCursorPos` / `MonitorGetWorkArea` 给的都是**物理像素**：两套单位混用会让窗口落到「坐标 × 缩放比」处——剪贴板浮窗因此在 125% 屏上偏出约 290px，鼠标停在屏幕右下时更被整块推出屏幕，用户看到的就是「按了热键没反应」（日志里其实已经写了「列表浮窗已打开」）。两种正解：要么给窗口加 `-DPIScale` 并自己按比例换算全部几何（工具栏的 `ToolbarDpi()` 那套），要么在计算前把物理值除以 `A_ScreenDPI/96` 换算成逻辑像素（浮窗现用此法）。**「没反应」类问题先分清「没打开」和「打开了但在屏幕外」**——把实际落点（物理矩形）写进日志最省事。
- **别依赖别处设置的全局 `CoordMode`**：`CoordMode "Mouse", "Screen"` 是 Indicator 模块在顶层设的，而剪贴板模块用 `MouseGetPos` 取光标位置，于是「只 include Clipboard 链」的测试里静默拿到的是**客户区坐标**（探针里 `MouseGetPos` 返回 0,0，浮窗被放到 (8,8)），真机与测试行为不一致、极难察觉。改用 `DllCall("GetCursorPos", "ptr", buf)` 直接取物理屏幕坐标，不依赖任何全局模式。
- **窗口被挪到真实光标身下时，系统会替它补发真实的 `WM_MOUSEMOVE`**：剪贴板浮窗改为落在光标右下方后，GUI 测试里「鼠标移出浮窗应清除悬停」偶发失败 —— 落位被夹取后浮窗正好盖住了测试机上真实光标所在的那些行，系统因「光标下方换了窗口」补发鼠标消息，把悬停行改成了真实光标处那一行（与本测试要验证的「消息 → 行」映射无关）。凡是悬停 / 命中类断言，都不能假设「只有我发的消息会到达窗口」：先 `GetCursorPos` 取真实光标，再把窗口显式摆到**远离它的对角**（落位函数天然会把窗口夹到目标角），或者把断言写成与真实光标位置无关。

- **AHK 的 `Edit` 里 `R`（行数）会覆盖 `H`**：`Gui.Add("Edit", "w320 h282 r8")` 得到的控件高度只按「8 行文字」算（实测 ≈150 物理像素），`H` 被静默忽略；而窗口高度是按整块算的，于是输入框下方留出一大片空白（用户截图反馈「编辑界面下方出现一片空白」，排查时先怀疑是不是窗口没画完）。多行一律用 `Multi` 声明，高度只给 `H`。教训：同一个量被两个选项分别指定时必须实测量出来 —— 断言「编辑框高 == 期望 `CLIP_EDIT_BOX_H`」+「卡片与操作条的间距 == 期望间隙」即可钉死这类静默覆盖。
- **程序设值不会触发 `Edit` 的 `Change` 事件**：`OnEvent("Change", ...)`（`EN_CHANGE`）只对**用户输入**触发；`ClipEditBox.Value := text` 之后睡多久都不会来（实测 80ms 内不来）。因此「随输入更新的界面」（如字数）在程序设值处必须自己补一次刷新函数（本项目 `ClipListEnterEdit` 设完 `Value` 显式调 `ClipEditHeadRefresh()`），测试里要验证这条链路就得走**真实输入**（`PostMessage` 一个 `WM_CHAR` 0x102），否则断言的是假象。
- **多行 `Edit` 去掉 `WS_VSCROLL` 后，自己不理 `WM_MOUSEWHEEL`**：为了让深色界面里不出现亮白滚动条而用 `-VScroll` 去掉系统滚动条后，滚轮**收得到消息但视图纹丝不动**（实测 `EM_GETFIRSTVISIBLELINE` 前后都是 0；`WM_VSCROLL`/`EM_LINESCROLL` 反而是有效的）。所以滚轮要自己转成 `EM_LINESCROLL(0xB6)`（lParam 为正向下，注意方向与滚轮增量相反）；顺带把「滚轮只滚视图、不动列表滚动位置」这条也一起保证，否则退出编辑态后列表会莫名其妙停在别处。教训：**去掉系统部件就要自己接管它的行为**，并用真实消息 + 状态量（首可见行）验证，别只看「界面变干净了」。
- **深色界面里的多行 `Edit` 会挂着亮白滚动条 + 浅色客户区边框，且换主题名无效**：本机实测这两样都按**经典（未主题化）**样式绘制（滚动条带上下箭头、轨道发白），`SetWindowTheme` 传 `DarkMode_Explorer` / `DarkMode_CFD` 都不生效 —— AHK 的 Gui 控件并未启用 comctl32 v6 主题，别指望系统部件会跟着暗色设计语言走。可行的做法是**去掉系统部件**（`-VScroll -E0x200`）改由留白与底色表达结构。同理，`Edit` 的**文本内边距**：`EM_SETMARGINS(0xD3)` 只能管左右（低字左边距、高字右边距），**上下留不出距离**（首行顶在控件上缘）；四周都要留白得用 `EM_SETRECT(0xB3)` 设「排版矩形」（多行 `Edit` 的**换行宽度也由它决定**，故右/下边界要给「客户区 - 留白」）。⚠️ 该矩形的坐标**不随 `A_ScreenDPI` 缩放**：在 DPI 感知进程里 `Add(...)` 的 `w/h` 会由 AHK 按 `A_ScreenDPI/96` 放大，而消息里的矩形坐标就是**物理像素**，留白必须自己 `Round(逻辑值 * A_ScreenDPI / 96)` —— 否则 125% 屏上写 12 只画出 9.6 逻辑像素，看着仍然贴边（本机实测：按物理像素写入的 12 只得到 12 物理像素的留白）。
- **能直投消息就不要依赖合成按键**：进入编辑态后原先用 `Send "{Home}"` 取消 `WM_SETTEXT` 带来的「全选」，但注入按键在前台窗口提权（UIPI）等情况下到不了控件，此时接着输入会把整条内容替换掉；改发 `SendMessage(EM_SETSEL(0xB1), 0, 0)` 与焦点、注入能力全无关系。凡是「只是要控件进入某个状态」的动作，优先找对应的消息（`EM_SETSEL` / `EM_LINESCROLL` / `WM_SETTEXT`），别用模拟键鼠绕路。
- **静态控件（`Text`）默认把 `&` 当助记符，用户内容必须加 `SS_NOPREFIX(0x80)`**：`Gui.Add("Text", ..., "q?a=1&b=2")` 在界面上显示成 `q?a=1b=2`（`&` 被吃掉、后一个字符加下划线），`a & b` 显示成 `a_b`，要显示一个 `&` 得写 `&&`。凡是把**用户内容**塞进 `Text` / `Button` 的地方（本项目=剪贴板行内预览）都要加 `0x80`（或把 `&` 转义），否则 URL 查询串、`a && b` 命令这类内容会显示错。实测对照：默认样式 `a & b && c` → `a_b & c`，加 `0x80` → 原样。⚠️ 这属于**渲染**差异：控件文本读回来仍是原文，只能靠样式位断言（`GetWindowLongPtr(hwnd, -16) & 0x80`）或截图对照才看得见，纯文本断言永远测不出来。
- **AHK 字符串是 UTF-16，逐码元截断会切出孤立代理**：BMP 外字符（emoji 等）占两个码元，`SubStr(s, i, 1)` 只拿得到高位代理，按字符数 / 宽度截断时预算正好卡在中间就会把它单独留下，界面上显示成「�…」（本项目 `ClipPreviewByPx` 曾如此，实测 `"abcdefg" + emoji`、9 个单位预算输出码位为 `…0067 D83D 2026`）。截断前先判断 `Ord(ch)` 是否落在 `0xD800–0xDBFF`，是则与下一码元（`0xDC00–0xDFFF`）一起取，单位数按两半各算（记 4 个半角单位），放不下就整体丢弃。
