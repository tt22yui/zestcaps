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
- **表达式跨行续行有硬限制**：AHK v2 不允许在表达式中间直接换行，`FileAppend "a" e.Message` 后面断行会报 `This line does not contain a recognized action.`；要么写成一行，要么在行尾留运算符、用未闭合括号包裹。另：变量名与函数名**共用全局命名空间**（如 `log` 会撞内置 `Log()`），消息回调统一加 `On` 前缀以避开同名函数/热键变量。
- **「显示顺序」不要当成数组的真实顺序**（数据建模教训）：把「置顶项提前」的排序结果原地压回数组，会永久破坏「新→旧」的新近顺序，使「置顶再取消」把该条留在最前。正确做法是数组始终保存**新近顺序**、显示顺序（置顶在前）按需派生；派生数组里装的是**同一批对象引用**，改属性即落回原数组，因此既不需要对象身份比较（AHK 的 `==` 对对象按值比较，同秒同文的两条会误判），也要用 `ClipDisplayIndex` 这类纯函数来换算「显示行号 → 真实下标」（可单测，删除/置顶不会改错条目）。
- **窗口没加 `-DPIScale` 时，`Gui.Move` 的坐标与尺寸会被 AHK 按 `A_ScreenDPI/96` 再缩放一次**，而 `MouseGetPos` / `GetCursorPos` / `MonitorGetWorkArea` 给的都是**物理像素**：两套单位混用会让窗口落到「坐标 × 缩放比」处——剪贴板浮窗因此在 125% 屏上偏出约 290px，鼠标停在屏幕右下时更被整块推出屏幕，用户看到的就是「按了热键没反应」（日志里其实已经写了「列表浮窗已打开」）。两种正解：要么给窗口加 `-DPIScale` 并自己按比例换算全部几何（工具栏的 `ToolbarDpi()` 那套），要么在计算前把物理值除以 `A_ScreenDPI/96` 换算成逻辑像素（浮窗现用此法）。**「没反应」类问题先分清「没打开」和「打开了但在屏幕外」**——把实际落点（物理矩形）写进日志最省事。
- **别依赖别处设置的全局 `CoordMode`**：`CoordMode "Mouse", "Screen"` 是 Indicator 模块在顶层设的，而剪贴板模块用 `MouseGetPos` 取光标位置，于是「只 include Clipboard 链」的测试里静默拿到的是**客户区坐标**（探针里 `MouseGetPos` 返回 0,0，浮窗被放到 (8,8)），真机与测试行为不一致、极难察觉。改用 `DllCall("GetCursorPos", "ptr", buf)` 直接取物理屏幕坐标，不依赖任何全局模式。
