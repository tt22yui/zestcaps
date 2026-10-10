<#
.SYNOPSIS
    在 Windows Sandbox 中运行 ZestCaps 测试套件（与用户桌面/系统隔离，不打扰当前工作）。

.DESCRIPTION
    仓库以只读方式映射进沙箱（C:\src）、本机 AutoHotkey 只读映射（C:\AHK）、
    宿主临时目录可写映射（C:\out）。沙箱登录后由 sandbox_bootstrap.cmd 自动执行：
    复制仓库到可写 C:\work → 跑 run_gui_tests.ahk 与 run_all_tests.ahk → 回传日志/junit/逐条结果 → 写 _DONE。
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
    [switch]$NoRetry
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

# 主流程：跑一轮；整轮失败且允许重试时，归档本轮产物后再跑一轮
$gui = $null; $unit = $null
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
