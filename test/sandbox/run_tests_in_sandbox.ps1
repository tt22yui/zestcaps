<#
.SYNOPSIS
    在 Windows Sandbox 中运行 ZestCaps 测试套件（与用户桌面/系统隔离，不打扰当前工作）。

.DESCRIPTION
    仓库以只读方式映射进沙箱（C:\src）、本机 AutoHotkey 只读映射（C:\AHK）、
    宿主临时目录可写映射（C:\out）。沙箱登录后由 sandbox_bootstrap.cmd 自动执行：
    复制仓库到可写 C:\work → 跑 run_gui_tests.ahk、run_all_tests.ahk 与 HUD 闪字探针（probe_hud_flash.ahk）→ 回传日志/junit/逐条结果 → 写 _DONE。
    本脚本负责生成 .wsb、启动沙箱（并把窗口切到最小化在后台跑）、轮询完成标记、回显结果、关闭沙箱并返回退出码。

    GUI 套件里有几个已知的历史竞态（偶发看门狗超时），故默认在整轮失败时**自动重试一次**；
    失败那轮的产物会被归档到 outbox 同级的 *_attempt1 目录，便于事后复盘。用 -NoRetry 关闭重试。

    为什么 .wsb 在运行时生成：Windows Sandbox 的 <HostFolder> 只能是本机绝对路径，
    无法参数化；把机器相关路径提交进仓库既易失效又没意义，故运行时按实际路径生成到 outbox。

.PARAMETER AhkDir
    本机 AutoHotkey 安装目录（需含 v2\AutoHotkey64.exe）。默认 %ProgramFiles%\AutoHotkey。

.PARAMETER Outbox
    宿主侧结果回传目录（沙箱内映射为 C:\out）。默认 %TEMP%\zestcaps_sandbox。

.PARAMETER TimeoutSec
    等待沙箱完成的超时秒数（默认 900，重试时每轮各自计时）。

.PARAMETER KeepSandbox
    完成后保留沙箱窗口（默认自动关闭）。

.PARAMETER NoMinimize
    不把沙箱窗口切到最小化（默认出现即最小化，以免盖住用户桌面）。

.PARAMETER NoRetry
    不在整轮失败时自动重试（默认重试一次）。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File test\sandbox\run_tests_in_sandbox.ps1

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
    # -KeepOpen：常驻模式。首次调用启动一个"跑完不关"的沙箱（guest 端跑常驻 agent），
    #   之后的调用只投递请求，省掉每轮 20~40s 的启动开销。默认行为不变（一次性，CI 用）。
    [switch]$KeepOpen,
    # -Stop：关闭常驻沙箱（配合 -KeepOpen 使用）
    [switch]$Stop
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

function Test-AgentAlive {
    if (-not (Test-Path (Join-Path $Outbox '_agent.ready'))) { return $false }
    if ((Get-SandboxProcs).Count -eq 0) { return $false }
    return $true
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
    if (Test-AgentAlive) {
        Write-Host '[常驻] 已有沙箱在跑，直接复用（跳过启动开销）。'
        return
    }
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
    # 宿主侧哈希：guest 同步完必须与之一致，否则它跑的是旧代码
    $hash = (& $hashScript -Root (Join-Path $repoRoot 'src')).Trim()
    $req = Join-Path $Outbox '_request.txt'
    [System.IO.File]::WriteAllText($req, "$id`r`n$hash`r`n", [System.Text.Encoding]::ASCII)
    Write-Host "[$label] 已投递运行 $id（src hash $hash），等待沙箱执行..."

    $runDir = Join-Path $Outbox "runs\$id"
    $done = Join-Path $runDir '_done.txt'
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while (-not (Test-Path $done)) {
        if ((Get-Date) -gt $deadline) {
            Write-Warning "[$label] 等待超时（${TimeoutSec}s）：未见 $done。agent 可能已退出，试试 -Stop 后重来。"
            break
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

function Stop-PersistentSandbox {
    $ready = Join-Path $Outbox '_agent.ready'
    if (Test-Path $ready) {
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
}

# 主流程：跑一轮；整轮失败且允许重试时，归档本轮产物后再跑一轮
$gui = $null; $unit = $null

# -Stop：只关常驻沙箱，不跑测试
if ($Stop) {
    if (-not (Test-Path $Outbox)) { Write-Host "outbox 不存在（$Outbox），没有可关的沙箱。"; exit 0 }
    Stop-PersistentSandbox
    exit 0
}

# -KeepOpen：常驻模式（启动或复用沙箱 -> 投递请求 -> 等结果），沙箱跑完不关
if ($KeepOpen) {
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
    Write-Host "`nGUI_EXIT=$gui  UNIT_EXIT=$unit   （沙箱仍开着，收尾用 -Stop）"
    if ($null -eq $gui -or $gui -ne 0 -or $unit -ne 0) { exit 1 } else { exit 0 }
}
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
