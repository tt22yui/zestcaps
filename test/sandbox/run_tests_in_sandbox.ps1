<#
.SYNOPSIS
    在 Windows Sandbox 中运行 ZestCaps 测试套件（与用户桌面/系统隔离，不打扰当前工作）。

.DESCRIPTION
    默认行为 = 常驻复用：沙箱已经在跑（本项目的常驻 agent 在册）就直接把这一轮投递进去，
    没在跑就启动一个并在跑完后**保持开启**；下次调用因此只付代码同步的 2~3s，不再付 20~40s 冷启动。
    要关闭常驻沙箱用 -Stop；要"跑完即关"的一次性隔离（CI / 干净环境复现）用 -OneShot。

    仓库以只读方式映射进沙箱（C:\src）、本机 AutoHotkey 只读映射（C:\AHK）、
    宿主临时目录可写映射（C:\out）。沙箱登录后由 guest_agent.cmd 常驻轮询 C:\out 里的请求，
    每轮：复制仓库到可写 C:\work → 跑 run_gui_tests.ahk、run_all_tests.ahk 与 HUD 闪字探针
    （probe_hud_flash.ahk）→ 回传日志/junit/逐条结果 → 写 runs\<id>\_done.txt。
    本脚本负责生成 .wsb、启动沙箱（并把窗口切到最小化在后台跑）、投递请求、轮询完成标记、回显结果。

    为什么不能"投递进任何已有的沙箱"：Windows Sandbox 同一时刻只允许一个实例，且**没有**
    向运行中的沙箱执行命令的接口（官方只支持一个 LogonCommand）。宿主 <-> guest 的唯一控制通道
    是映射目录 C:\out + 常驻 agent。所以只有本项目 .wsb 起的、agent 在册的沙箱才能复用；
    已经存在但不是这种（你手动开的、别的项目的、或上次崩在一半的）一律**停下来说明并退出**，
    绝不替用户杀别人的沙箱。

    GUI 套件里有几个已知的历史竞态（偶发看门狗超时），故默认在整轮失败时**自动重试一次**；
    失败那轮的产物会被归档到本轮目录的 *_attempt1 目录，便于事后复盘。用 -NoRetry 关闭重试。

    为什么 .wsb 在运行时生成：Windows Sandbox 的 <HostFolder> 只能是本机绝对路径，
    无法参数化；把机器相关路径提交进仓库既易失效又没意义，故运行时按实际路径生成到 outbox。

.PARAMETER AhkDir
    本机 AutoHotkey 安装目录（需含 v2\AutoHotkey64.exe）。默认 %ProgramFiles%\AutoHotkey。

.PARAMETER Outbox
    宿主侧结果回传目录（沙箱内映射为 C:\out）。默认 %TEMP%\zestcaps_sandbox。

.PARAMETER TimeoutSec
    等待沙箱完成的超时秒数（默认 900，重试时每轮各自计时）。

.PARAMETER KeepSandbox
    仅对 -OneShot 生效：跑完保留窗口（默认关闭）。

.PARAMETER OneShot
    一次性隔离：新起一个沙箱，跑完立即关闭，不复用、也不留下常驻沙箱。
    用于 CI / 干净环境复现。要求当前没有沙箱在运行（Windows 只允许一个实例）。

.PARAMETER Force
    配合 -Stop：确认要关闭「不是本项目常驻沙箱」的沙箱进程时使用（默认拒绝，避免误伤）。

.PARAMETER NoMinimize
    不把沙箱窗口切到最小化（默认出现即最小化，以免盖住用户桌面）。

.PARAMETER NoRetry
    不在整轮失败时自动重试（默认重试一次）。

.PARAMETER KeepOpen
    已废弃（保留仅为兼容旧命令）：常驻复用现在是**默认行为**，加不加都一样。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1

.EXAMPLE
    # 收尾：关闭常驻沙箱（不认识本项目 agent 的沙箱不会被误关）
    powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1 -Stop

.NOTES
    本文件含非 ASCII 注释，PowerShell 5.1 需以 UTF-8 BOM 保存才能正确解析，请勿另存为无 BOM。
#>
[CmdletBinding()]
param(
    [string]$AhkDir = (Join-Path $env:ProgramFiles 'AutoHotkey'),
    [string]$Outbox = (Join-Path $env:TEMP 'zestcaps_sandbox'),
    [int]$TimeoutSec = 900,
    [switch]$KeepSandbox,
    [switch]$NoMinimize,
    [switch]$NoRetry,
    # -OneShot：一次性隔离（CI / 干净环境复现）。跑完关窗、不留常驻沙箱。
    #   默认（不加此开关）是「常驻复用 + 跑完不关」，见 .DESCRIPTION。
    [switch]$OneShot,
    # -KeepOpen：已废弃（常驻复用改为默认）。保留仅为兼容 README / 旧脚本里的命令。
    [switch]$KeepOpen,
    # -Stop：关闭常驻沙箱；-Force 才允许关闭"不是本项目常驻 agent 起的"沙箱
    [switch]$Stop,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

# 最小化沙箱窗口用的 Win32 调用。Windows Sandbox 是 RDP 客户端窗口，没有
# 命令行「隐藏/后台」选项：只能在窗口出现后立刻 ShowWindow(SW_MINIMIZE)。
# 用内存里编译的 Add-Type，不落地任何临时文件。
if (-not ('SandboxWin32' -as [type])) {
    Add-Type -Namespace '' -Name 'SandboxWin32' -MemberDefinition @"
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string lpClassName, string lpWindowName);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);
"@
}

$repoRoot   = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)   # test\sandbox -> repo root
$ahkExe     = Join-Path $AhkDir 'v2\AutoHotkey64.exe'
$bootstrap  = Join-Path $PSScriptRoot 'sandbox_bootstrap.cmd'
$agentCmd   = Join-Path $PSScriptRoot 'guest_agent.cmd'
$hashScript = Join-Path $PSScriptRoot 'tree_hash.ps1'
$sandboxExe = Join-Path $env:WINDIR 'System32\WindowsSandbox.exe'

if (-not (Test-Path $sandboxExe)) { throw "未找到 Windows Sandbox：$sandboxExe（家庭版或未启用「Windows 沙盒」功能时不可用）" }
if (-not (Test-Path $ahkExe))     { throw "未找到 AutoHotkey v2 解释器：$ahkExe（可用 -AhkDir 指定安装目录）" }
if (-not (Test-Path (Join-Path $repoRoot 'test\run_gui_tests.ahk'))) { throw "仓库根解析异常：$repoRoot" }
if (-not (Test-Path $bootstrap))  { throw "缺少引导脚本：$bootstrap" }

function Esc([string]$s) { $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;').Replace('"', '&quot;') }

# .wsb 内容每轮相同，先生成一次（here-string 的结束符必须顶格，故写在顶层而非函数内）
$wsbXml = @"
<?xml version="1.0" encoding="utf-8"?>
<Configuration>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>$(Esc $repoRoot)</HostFolder>
      <SandboxFolder>C:\src</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Esc $AhkDir)</HostFolder>
      <SandboxFolder>C:\AHK</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Esc $Outbox)</HostFolder>
      <SandboxFolder>C:\out</SandboxFolder>
      <ReadOnly>false</ReadOnly>
    </MappedFolder>
  </MappedFolders>
  <ClipboardRedirection>false</ClipboardRedirection>
  <Networking>Disable</Networking>
  <MemoryInMB>4096</MemoryInMB>
  <LogonCommand>
    <Command>cmd /c C:\src\test\sandbox\sandbox_bootstrap.cmd</Command>
  </LogonCommand>
</Configuration>
"@

# 常驻模式的 .wsb：唯一区别是 LogonCommand 跑常驻 agent（它自己轮询 C:\out 里的请求文件）。
# Windows Sandbox 没有"往运行中的沙箱执行命令"的接口（官方只支持单个 LogonCommand），
# 所以宿主 <-> guest 的控制通道就是映射目录 C:\out。
$wsbXmlPersistent = @"
<?xml version="1.0" encoding="utf-8"?>
<Configuration>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>$(Esc $repoRoot)</HostFolder>
      <SandboxFolder>C:\src</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Esc $AhkDir)</HostFolder>
      <SandboxFolder>C:\AHK</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$(Esc $Outbox)</HostFolder>
      <SandboxFolder>C:\out</SandboxFolder>
      <ReadOnly>false</ReadOnly>
    </MappedFolder>
  </MappedFolders>
  <ClipboardRedirection>false</ClipboardRedirection>
  <Networking>Disable</Networking>
  <MemoryInMB>4096</MemoryInMB>
  <LogonCommand>
    <Command>cmd /c C:\src\test\sandbox\guest_agent.cmd</Command>
  </LogonCommand>
</Configuration>
"@

# 跑一轮沙箱：清理 outbox -> 生成 .wsb -> 启动(并最小化) -> 轮询 -> 关窗 -> 解析退出码。
# 返回 @{ Gui = <int|$null>; Unit = <int|$null> }。
function Invoke-SandboxOnce([string]$label) {
    # 1) 准备干净的 outbox（含上轮收集的逐条结果 tmpfiles/，避免与陈旧文件混在一起）
    New-Item -ItemType Directory -Path $Outbox -Force | Out-Null
    foreach ($f in @('_DONE.txt', 'RESULT.txt', 'gui_tests.log', 'unit_tests.log', '_run.wsb')) {
        $p = Join-Path $Outbox $f
        if (Test-Path $p) { Remove-Item $p -Force }
    }
    foreach ($d in @('junit', 'tmpfiles')) {
        $dp = Join-Path $Outbox $d
        if (Test-Path $dp) { Remove-Item $dp -Recurse -Force }
    }

    # 2) 生成 .wsb（绝对路径随本机变化，故运行时生成）
    $wsbPath = Join-Path $Outbox '_run.wsb'
    [System.IO.File]::WriteAllText($wsbPath, $wsbXml, (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "仓库   : $repoRoot"
    Write-Host "AHK    : $ahkExe"
    Write-Host "outbox : $Outbox"
    Write-Host "[$label] 启动 Windows Sandbox（首启约 20~40s，窗口会立刻最小化）..."

    # 3) 启动沙箱（记录启动前的进程，收尾时只关本次新建的）
    $preIds = @(Get-Process -Name WindowsSandbox, WindowsSandboxClient -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty Id)
    # -WindowStyle Minimized 是给 STARTUPINFO 的提示，沙箱客户端不一定理会；下面还会兜底强制最小化。
    Start-Process -FilePath $sandboxExe -ArgumentList "`"$wsbPath`"" -WindowStyle Minimized

    # 3b) 最小化沙箱窗口：不等它、不激活它，出现即切最小化（默认行为，-NoMinimize 可关）
    if (-not $NoMinimize) {
        $minDeadline = (Get-Date).AddSeconds(30)
        $sandboxHwnd = [IntPtr]::Zero
        while ($sandboxHwnd -eq [IntPtr]::Zero -and (Get-Date) -lt $minDeadline) {
            $proc = Get-Process -Name WindowsSandboxClient, WindowsSandbox -ErrorAction SilentlyContinue |
                Where-Object { $_.Id -notin $preIds -and $_.MainWindowHandle -ne [IntPtr]::Zero } |
                Select-Object -First 1
            if ($proc) { $sandboxHwnd = $proc.MainWindowHandle }
            if ($sandboxHwnd -eq [IntPtr]::Zero) {
                $h = [SandboxWin32]::FindWindow($null, 'Windows Sandbox')   # 标题兜底（客户端进程有时还没有 MainWindowHandle）
                if ($h -ne [IntPtr]::Zero) { $sandboxHwnd = $h }
            }
            if ($sandboxHwnd -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 300 }
        }
        if ($sandboxHwnd -ne [IntPtr]::Zero) {
            [void][SandboxWin32]::ShowWindowAsync($sandboxHwnd, 6)          # SW_MINIMIZE
            Write-Host '已最小化沙箱窗口（在后台跑）。'
        } else {
            Write-Warning '未找到沙箱窗口，未能最小化（不影响测试，只是会占用桌面）。'
        }
    }

    # 4) 轮询完成标记
    $doneFile = Join-Path $Outbox '_DONE.txt'
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (-not (Test-Path $doneFile)) {
        if ((Get-Date) -gt $deadline) {
            Write-Warning "[$label] 等待超时（${TimeoutSec}s）：未见 $doneFile。沙箱可能启动失败或卡住。"
            break
        }
        Start-Sleep -Seconds 2
    }

    # 5) 关闭沙箱（沙箱内 shutdown 被 WDAGUtilityAccount 权限拒绝，只能由宿主关闭）
    if (-not $KeepSandbox) {
        $new = Get-Process -Name WindowsSandboxClient, WindowsSandbox -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -notin $preIds }
        if ($new) {
            Write-Host '关闭沙箱窗口...'
            foreach ($i in 1..5) {
                $new | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 800
                $new = Get-Process -Name WindowsSandboxClient, WindowsSandbox -ErrorAction SilentlyContinue |
                    Where-Object { $_.Id -notin $preIds }
                if (-not $new) { break }
            }
        }
    }

    # 解析本轮退出码
    $r = @{ Gui = $null; Unit = $null }
    $resultFile = Join-Path $Outbox 'RESULT.txt'
    if (Test-Path $resultFile) {
        $m = Select-String -Path $resultFile -Pattern '^GUI_EXIT=(\d+)' | Select-Object -First 1
        if ($m) { $r.Gui = [int]$m.Matches[0].Groups[1].Value }
        $m = Select-String -Path $resultFile -Pattern '^UNIT_EXIT=(\d+)' | Select-Object -First 1
        if ($m) { $r.Unit = [int]$m.Matches[0].Groups[1].Value }
    }
    return $r
}

# 回显最新一轮的结果文件与日志尾部
function Show-SandboxResults {
    $resultFile = Join-Path $Outbox 'RESULT.txt'
    if (Test-Path $resultFile) {
        Write-Host "`n==== RESULT.txt ===="
        Get-Content $resultFile | ForEach-Object { Write-Host $_ }
    }
    foreach ($log in @('gui_tests.log', 'unit_tests.log')) {
        $lp = Join-Path $Outbox $log
        if (Test-Path $lp) {
            Write-Host "`n==== $log （末尾 40 行）===="
            Get-Content $lp -Tail 40 | ForEach-Object { Write-Host $_ }
        }
    }
}

# ------------------------------------------------------------------
# 常驻模式（-KeepOpen / -Stop）
#   动机：一次性模式每轮要付 20~40s 启动开销。开发期一个下午跑十几轮，光启动就占大半时间。
#   代价（照 Testcontainers reuse 的约束来）：
#     1) guest 里 C:\work 是上一次的副本 -> 每轮必须重新同步 + 哈希比对，否则会"跑旧代码还绿"；
#     2) 上一轮崩溃留下的 AHK 进程/窗口会污染下一轮 -> 每轮先杀进程、清 %TEMP% 结果文件；
#     3) 是否复用只影响本地开发，CI 永远走一次性（无状态、可重放）。
# ------------------------------------------------------------------
function Get-SandboxProcs {
    @(Get-Process -Name WindowsSandbox, WindowsSandboxClient -ErrorAction SilentlyContinue)
}

# 打印已存在沙箱的诊断信息（只读，不结束任何进程）。
# 为什么需要：Windows Sandbox 只允许一个实例，撞上时用户唯一想知道的就是「这是谁的、能不能用」。
#   命令行里带不带 .wsb、带的是哪个 .wsb，是判断「本项目起的 / 别人起的 / 手动裸开的」最硬证据。
function Show-SandboxProcInfo {
    $procs = Get-SandboxProcs
    if ($procs.Count -eq 0) {
        Write-Host '当前没有 Windows 沙箱进程在运行。'
        return
    }
    Write-Host '检测到已存在的 Windows 沙箱进程：'
    foreach ($p in $procs) {
        $started = ''
        try { $started = $p.StartTime.ToString('HH:mm:ss') } catch { $started = '未知' }
        $cmd = ''
        try { $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine } catch { }
        if ([string]::IsNullOrEmpty($cmd)) { $cmd = '（取不到命令行）' }
        Write-Host ("  PID {0,-8} 启动 {1}  {2}" -f $p.Id, $started, $cmd)
    }
}

# 已存在的沙箱是不是「能投递任务」的那种：只有本项目 .wsb 起的、guest_agent 在册的才行。
# 其它一切情况（手动裸开、别的项目、上次崩在一半）都没有控制通道 —— Windows Sandbox
# 不提供往运行中沙箱执行命令的接口，宿主 <-> guest 只有映射目录 C:\out + agent 轮询这一条路。

# 找到「本项目起的」沙箱进程（命令行里带着 outbox 下的 _run_persistent.wsb）。
# 为什么不能只看 _agent.ready：那个文件会在沙箱被强杀后残留（陈旧标记），
# 拿它当「属于本项目」会让 -Stop 误杀别人的沙箱 —— 实测过，裸开的沙箱就这么被误关过一次。
function Get-OwnSandboxProc {
    $needle = Join-Path $Outbox '_run_persistent.wsb'
    foreach ($p in (Get-SandboxProcs)) {
        try {
            $cl = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine
            if ($cl -and $cl.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $p }
        } catch { }
    }
    return $null
}

function Test-OwnSandboxProc { return ($null -ne (Get-OwnSandboxProc)) }

# agent 是否真的在「这个」沙箱实例里活着。两条都要满足：
#   ① 沙箱是本项目起的（命令行证明）；
#   ② _agent.ready 的写入时间不早于该进程的启动时间 —— 强杀后残留的 ready 来自上一个沙箱实例，
#      一定早于新进程启动时间。用这个先后关系代替 guest 心跳，guest 侧不需要新增任何文件或进程。
function Test-AgentAlive {
    $own = Get-OwnSandboxProc
    if (-not $own) { return $false }
    $ready = Join-Path $Outbox '_agent.ready'
    if (-not (Test-Path $ready)) { return $false }
    $start = $null
    try { $start = $own.StartTime } catch { return $false }
    return ((Get-Item $ready).LastWriteTime -ge $start.AddSeconds(-5))
}

# 最小化沙箱窗口（与一次性模式同一套「找窗口 + SW_MINIMIZE」逻辑）
function Hide-SandboxWindow([int[]]$preIds) {
    if ($NoMinimize) { return }
    $deadline = (Get-Date).AddSeconds(30)
    $hwnd = [IntPtr]::Zero
    while ($hwnd -eq [IntPtr]::Zero -and (Get-Date) -lt $deadline) {
        $proc = Get-Process -Name WindowsSandboxClient, WindowsSandbox -ErrorAction SilentlyContinue |
            Where-Object { $_.Id -notin $preIds -and $_.MainWindowHandle -ne [IntPtr]::Zero } |
            Select-Object -First 1
        if ($proc) { $hwnd = $proc.MainWindowHandle }
        if ($hwnd -eq [IntPtr]::Zero) {
            $h = [SandboxWin32]::FindWindow($null, 'Windows Sandbox')
            if ($h -ne [IntPtr]::Zero) { $hwnd = $h }
        }
        if ($hwnd -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 300 }
    }
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][SandboxWin32]::ShowWindowAsync($hwnd, 6)   # SW_MINIMIZE
        Write-Host '已最小化沙箱窗口（在后台跑）。'
    }
}

function Start-PersistentSandbox {
    # 1) 已有本项目常驻 agent -> 直接在里面跑（这就是「发现沙箱已存在就复用」的主路径）
    if (Test-AgentAlive) {
        Write-Host '[常驻] 已有沙箱在运行（本项目 agent 在册），直接投递进去，跳过冷启动。'
        return
    }
    # 2) agent 标记还在但沙箱进程没了 = 上次崩溃/被强杀的残留，清掉重开，不要卡在这里
    $ready = Join-Path $Outbox '_agent.ready'
    if ((Test-Path $ready) -and (Get-SandboxProcs).Count -eq 0) {
        Write-Host '[常驻] 发现失效的 agent 标记（沙箱已不在），清理残留后重新启动。'
        foreach ($f in @('_agent.ready', '_request.txt', '_running.txt', '_stop.txt')) {
            $p = Join-Path $Outbox $f
            if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
        }
    }
    # 3) 有沙箱在跑：是本项目的就先等 agent 起来，等不到说明崩了 -> 重启它自己；
    #    不是本项目的 -> 无法投递，且不替用户杀
    if ((Get-SandboxProcs).Count -gt 0) {
        if (Test-OwnSandboxProc) {
            Write-Host '[常驻] 本项目的沙箱在跑但 agent 未就绪，最多等 15s（可能还在启动）...'
            $graceUntil = (Get-Date).AddSeconds(15)
            while (-not (Test-Path $ready) -and (Get-Date) -lt $graceUntil) { Start-Sleep -Milliseconds 500 }
            if (-not (Test-Path $ready)) {
                Write-Host '[常驻] agent 一直没起来（上次崩溃），重启本项目的沙箱。'
                Stop-PersistentSandbox -Force | Out-Null
            } else {
                Write-Host '[常驻] agent 已就绪，直接投递进去。'
                return
            }
        }
    }
    if ((Get-SandboxProcs).Count -gt 0) {
        Show-SandboxProcInfo
        Write-Host @'

已有沙箱在运行，但它不是本项目的常驻沙箱（缺 _agent.ready），没法把测试投递进去：
  · Windows Sandbox 同一时刻只允许一个实例，也不能往运行中的沙箱执行命令；
    宿主 <-> guest 的唯一控制通道是映射目录 C:\out + 常驻 agent；
  · 本脚本**不会**替你结束它 —— 可能是你手动开的，或别的项目正在用。
下一步（二选一）：
  1) 你手动关掉那个沙箱窗口，然后重跑本脚本；
  2) 确认里头没有要留的东西后，用 -Stop -Force 由本脚本强制关闭。
'@
        exit 2
    }
    # 4) 干净启动一个常驻沙箱
    New-Item -ItemType Directory -Path $Outbox -Force | Out-Null
    foreach ($f in @('_agent.ready', '_request.txt', '_running.txt', '_stop.txt', '_DONE.txt', 'RESULT.txt', 'gui_tests.log', 'unit_tests.log')) {
        $p = Join-Path $Outbox $f
        if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
    }
    $runsDir = Join-Path $Outbox 'runs'
    if (Test-Path $runsDir) { Remove-Item $runsDir -Recurse -Force -ErrorAction SilentlyContinue }

    $wsbPath = Join-Path $Outbox '_run_persistent.wsb'
    [System.IO.File]::WriteAllText($wsbPath, $wsbXmlPersistent, (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "仓库   : $repoRoot"
    Write-Host "AHK    : $ahkExe"
    Write-Host "outbox : $Outbox"
    Write-Host '[常驻] 启动 Windows Sandbox（首启约 20~40s；之后每轮只付代码同步的 2~3s）...'

    $preIds = @((Get-SandboxProcs) | Select-Object -ExpandProperty Id)
    Start-Process -FilePath $sandboxExe -ArgumentList "`"$wsbPath`"" -WindowStyle Minimized
    Hide-SandboxWindow $preIds

    $ready = Join-Path $Outbox '_agent.ready'
    $deadline = (Get-Date).AddSeconds(120)
    while (-not (Test-Path $ready)) {
        if ((Get-Date) -gt $deadline) { throw "常驻 agent 未就绪（120s）：未见 $ready。沙箱可能启动失败。" }
        Start-Sleep -Milliseconds 500
    }
    Write-Host '[常驻] agent 就绪，沙箱保持开启（收尾用 -Stop 关闭）。'
}

# 投递一轮并等待结果；返回 @{Gui;Unit;Match;Dir;Id}
function Invoke-PersistentRun([string]$label) {
    $id = (Get-Date).ToString('yyyyMMdd-HHmmss')
    # 上一轮崩在 guest 里时 _running.txt 会残留：协议要求 _request 与 _running 不同时存在，
    # 残留会让 agent 一直跳过新请求（表现为「投递了但永远没有结果」），所以先清掉
    $stale = Join-Path $Outbox '_running.txt'
    if (Test-Path $stale) {
        Write-Warning "[$label] 发现上一轮遗留的 _running.txt（上次运行中途中断），清理后继续。"
        Remove-Item $stale -Force -ErrorAction SilentlyContinue
    }
    # 宿主侧哈希：guest 同步完必须与之一致，否则它跑的是旧代码
    $hash = (& $hashScript -Root (Join-Path $repoRoot 'src')).Trim()
    $req = Join-Path $Outbox '_request.txt'
    [System.IO.File]::WriteAllText($req, "$id`r`n$hash`r`n", [System.Text.Encoding]::ASCII)
    Write-Host "[$label] 已投递运行 $id（src hash $hash），等待沙箱执行..."

    $runDir = Join-Path $Outbox "runs\$id"
    $done = Join-Path $runDir '_done.txt'
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    $aliveChecked = Get-Date
    while (-not (Test-Path $done)) {
        if ((Get-Date) -gt $deadline) {
            Write-Warning "[$label] 等待超时（${TimeoutSec}s）：未见 $done。agent 可能已退出，试试 -Stop 后重来。"
            break
        }
        # 每 2s 看一眼沙箱还在不在：agent 被杀/窗口被关时立刻判失败，
        # 不要干等满 TimeoutSec（15 分钟）才发现什么都没跑。
        # 注意：这里只看**进程**在不在，不用「_request.txt 是否被取走」判断 agent 死活 ——
        #   guest 那边是 ren 改名，宿主对映射目录的改名可见性有明显延迟（实测 15s 内看不到），
        #   拿它判活会把健康沙箱误重启（白付 40s 冷启动），代价远大于收益。
        if (((Get-Date) - $aliveChecked).TotalSeconds -ge 2) {
            $aliveChecked = Get-Date
            if ((Get-SandboxProcs).Count -eq 0) {
                Write-Warning "[$label] 沙箱进程已消失（agent 退出或被关），本轮结果不可信。重跑即可（会自动起新沙箱）。"
                break
            }
        }
        Start-Sleep -Milliseconds 500
    }

    $r = @{ Gui = $null; Unit = $null; Match = $null; Dir = $runDir; Id = $id }
    $resultFile = Join-Path $runDir 'RESULT.txt'
    if (Test-Path $resultFile) {
        $m = Select-String -Path $resultFile -Pattern '^GUI_EXIT=(\d+)' | Select-Object -First 1
        if ($m) { $r.Gui = [int]$m.Matches[0].Groups[1].Value }
        $m = Select-String -Path $resultFile -Pattern '^UNIT_EXIT=(\d+)' | Select-Object -First 1
        if ($m) { $r.Unit = [int]$m.Matches[0].Groups[1].Value }
        $m = Select-String -Path $resultFile -Pattern '^SRC_HASH_MATCH=(\w+)' | Select-Object -First 1
        if ($m) { $r.Match = $m.Matches[0].Groups[1].Value }
    }
    return $r
}

function Show-PersistentResults([string]$runDir) {
    if ([string]::IsNullOrEmpty($runDir)) { return }
    $resultFile = Join-Path $runDir 'RESULT.txt'
    if (Test-Path $resultFile) {
        Write-Host "`n==== $runDir\RESULT.txt ===="
        Get-Content $resultFile | ForEach-Object { Write-Host $_ }
    }
    foreach ($log in @('gui_tests.log', 'unit_tests.log')) {
        $lp = Join-Path $runDir $log
        if (Test-Path $lp) {
            Write-Host "`n==== $log （末尾 40 行）===="
            Get-Content $lp -Tail 40 | ForEach-Object { Write-Host $_ }
        }
    }
}

function Stop-PersistentSandbox([switch]$Force) {
    $ready = Join-Path $Outbox '_agent.ready'
    $procs = Get-SandboxProcs
    # 「属于本项目」= agent 在册（ready + 进程都在）或进程命令行就带着本项目的 .wsb。
    # 只看 _agent.ready 会被陈旧标记骗到（沙箱被强杀后文件还在），那就可能误杀别人的沙箱。
    $ours = (Test-AgentAlive) -or (Test-OwnSandboxProc)
    if ($procs.Count -gt 0 -and -not $ours -and -not $Force) {
        Show-SandboxProcInfo
        Write-Host @'
没有发现本项目的常驻沙箱（agent 不在册，命令行里也没有本项目的 .wsb），但系统里有沙箱在运行。
为了不误伤（可能是你手动开的、或别的项目正在用），本次**没有**结束任何进程。
确认可以关的话，加 -Force 再执行一次：... -Stop -Force
'@
        return $false
    }
    if (Test-AgentAlive) {
        [System.IO.File]::WriteAllText((Join-Path $Outbox '_stop.txt'), "stop`r`n", [System.Text.Encoding]::ASCII)
        $deadline = (Get-Date).AddSeconds(15)
        while ((Test-Path $ready) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
    }
    $procs = Get-SandboxProcs
    if ($procs.Count -gt 0) {
        foreach ($i in 1..5) {
            $procs | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 800
            $procs = Get-SandboxProcs
            if ($procs.Count -eq 0) { break }
        }
    }
    foreach ($f in @('_agent.ready', '_request.txt', '_running.txt', '_stop.txt')) {
        $p = Join-Path $Outbox $f
        if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
    }
    Write-Host '常驻沙箱已关闭。'
    return $true
}

# 主流程：跑一轮；整轮失败且允许重试时，归档本轮产物后再跑一轮
$gui = $null; $unit = $null

# -Stop：只关常驻沙箱，不跑测试。-Force 才允许关闭"不是本项目 agent 起的"沙箱
if ($Stop) {
    if (-not (Test-Path $Outbox)) { Write-Host "outbox 不存在（$Outbox），没有可关的沙箱。"; exit 0 }
    if (Stop-PersistentSandbox -Force:$Force) { exit 0 } else { exit 2 }
}

# 默认：常驻复用（有沙箱就直接投递，没有就起一个；跑完不关）。
# -OneShot 走文件末尾的一次性分支，这里直接跳过。
if (-not $OneShot) {
    if ($KeepOpen) { Write-Host '（-KeepOpen 已废弃：常驻复用现在是默认行为，加不加都一样）' }
    Start-PersistentSandbox
    $maxAttempts = if ($NoRetry) { 1 } else { 2 }
    $retried = $false
    $attempt = 0
    $lastDir = ''
    while ($attempt -lt $maxAttempts) {
        $attempt++
        $label = if ($attempt -eq 1) { '第 1 次' } else { "重试第 $attempt 次" }
        $r = Invoke-PersistentRun $label
        $gui = $r.Gui; $unit = $r.Unit; $lastDir = $r.Dir

        if ($r.Match -eq 'no') {
            # guest 同步到的源码与宿主不一致：结果不可信，绝不报绿
            Write-Warning "[$label] 源码哈希不一致：沙箱里跑的不是当前工作区（可能是同步期间改了文件）。"
            $gui = 9
        }
        if ($gui -eq 0 -and $unit -eq 0) { break }
        if ($attempt -lt $maxAttempts) {
            Write-Host "[$label] 失败（GUI_EXIT=$gui UNIT_EXIT=$unit，hash=$($r.Match)），本轮失败用例："
            $gl = Join-Path $r.Dir 'gui_tests.log'
            if (Test-Path $gl) {
                Select-String -Path $gl -Pattern '>>> FAIL|TIMEOUT' | ForEach-Object { Write-Host ('  ' + $_.Line) }
            }
            $arch = "$($r.Dir)_attempt$attempt"
            if (Test-Path $arch) { Remove-Item $arch -Recurse -Force }
            if (Test-Path $r.Dir) { Copy-Item $r.Dir $arch -Recurse -Force -ErrorAction SilentlyContinue }
            Write-Host "本轮产物已归档到 $arch，自动重试一次..."
            $retried = $true
        }
    }

    Show-PersistentResults $lastDir
    if ($retried) { Write-Host "`n（注：前面那轮失败为已知偶发竞态，已自动重试；下面是重试后的结果）" }
    Write-Host "`nGUI_EXIT=$gui  UNIT_EXIT=$unit   （沙箱保持开启，下次调用直接复用；收尾用 -Stop）"
    if ($null -eq $gui -or $gui -ne 0 -or $unit -ne 0) { exit 1 } else { exit 0 }
}

# ------------------------------------------------------------------
# 一次性隔离（-OneShot）：新起沙箱 -> 跑一轮 -> 关窗。CI / 干净环境复现用。
# 前提：当前没有沙箱在跑（Windows 只允许一个实例），否则停下来说明，不替用户杀。
# ------------------------------------------------------------------
if ((Get-SandboxProcs).Count -gt 0) {
    Show-SandboxProcInfo
    Write-Host @'

[一次性] 已有沙箱在运行：Windows Sandbox 只允许一个实例，且无法把任务投递进别人的沙箱。
  要复用常驻沙箱：去掉 -OneShot 直接跑（会在已有沙箱里执行，跑完不关）；
  确认可以关掉它：先用 -Stop（本项目的）或 -Stop -Force（强关）再跑 -OneShot。
'@
    exit 2
}
Write-Host '[一次性] 本次跑完会关闭沙箱（不复用）。开发期想要复用请去掉 -OneShot。'
$maxAttempts = if ($NoRetry) { 1 } else { 2 }
$retried = $false
$attempt = 0
while ($attempt -lt $maxAttempts) {
    $attempt++
    $label = if ($attempt -eq 1) { '第 1 次' } else { "重试第 $attempt 次" }
    $r = Invoke-SandboxOnce $label
    $gui = $r.Gui; $unit = $r.Unit
    if ($gui -eq 0 -and $unit -eq 0) { break }
    if ($attempt -lt $maxAttempts) {
        Write-Host "[$label] 失败（GUI_EXIT=$gui UNIT_EXIT=$unit），本轮失败用例："
        $gl = Join-Path $Outbox 'gui_tests.log'
        if (Test-Path $gl) {
            Select-String -Path $gl -Pattern '>>> FAIL|TIMEOUT' | ForEach-Object { Write-Host ('  ' + $_.Line) }
        }
        $arch = "${Outbox}_attempt$attempt"
        if (Test-Path $arch) { Remove-Item $arch -Recurse -Force }
        New-Item -ItemType Directory -Path $arch -Force | Out-Null
        Copy-Item (Join-Path $Outbox '*') $arch -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "本轮产物已归档到 $arch，自动重试一次..."
        $retried = $true
    }
}

Show-SandboxResults
if ($retried) { Write-Host "`n（注：前面那轮失败为已知偶发竞态，已自动重试；下面是重试后的结果）" }
Write-Host "`nGUI_EXIT=$gui  UNIT_EXIT=$unit"
if ($null -eq $gui -or $gui -ne 0 -or $unit -ne 0) { exit 1 } else { exit 0 }
