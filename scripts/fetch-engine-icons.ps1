<#
.SYNOPSIS
    把搜索引擎的官方 favicon 下载到本地缓存目录，一个引擎一个 "<id>.ico"。

.DESCRIPTION
    启动器（src\Launcher\WebIcon.ahk）用它把 Bing / Google 的图标缓存到
    Data\launcher_icons\：首次用到时后台下载一次，之后离线可用；抓不到就由绘制层
    退回「品牌色块 + 首字母」，不影响任何功能。

    约定（与 scripts\list-start-apps.ps1 一致）：
      - 目标文件已存在就跳过（幂等，可重复跑）；
      - 先下到 "<id>.ico.tmp" 再 Move-Item 成 "<id>.ico"，避免读到半个文件；
      - 单个目标失败只写 stderr 后继续，不让整批失败（缺一个不该拖累另一个）；
      - **无论成败最后都写 "<OutDir>\.done"**：AHK 只轮询这个标记，不写会导致每次
        打开启动器都重试一遍（无网环境下等于每次都白拉一个进程）。

    ⚠️ 为什么失败信息用 [Console]::Error.WriteLine 而不是 Write-Error：
      本脚本开头设了 $ErrorActionPreference = 'Stop'（要它来兜住真正的脚本错误），
      而 Write-Error 在 Stop 下是**终止性**的 —— 第一个目标失败就会中止整批，
      与上面「单个失败后继续」的承诺相反（实测：bada 先失败 → goodb 根本没被尝试）。
      [Console]::Error.WriteLine 是 .NET 方法调用，不产生 PowerShell 错误记录，
      不受 $ErrorActionPreference 影响，因此既能进 stderr、又能继续下一个目标。
      别为了绕开这个坑把全局改成 'Continue' —— 那会把脚本自身的意外错误一起吞掉。
      附带说明：stderr 走的是当前控制台代码页（中文系统 = GBK），用 UTF-8 解码看到乱码
      不代表脚本出错；AHK 侧不读 stderr，它只轮询 "<OutDir>\.done"。

.PARAMETER OutDir
    缓存目录（不存在会自动创建）。

.PARAMETER Targets
    目标列表，形如 "bing|https://www.bing.com/favicon.ico,google|https://www.google.com/favicon.ico"。
    用逗号分隔（URL 里不会出现逗号），竖线后面是完整下载地址。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\fetch-engine-icons.ps1 `
        -OutDir Data\launcher_icons `
        -Targets "bing|https://www.bing.com/favicon.ico,google|https://www.google.com/favicon.ico"

.NOTES
    本文件含中文，PowerShell 5.1 需以 **UTF-8 BOM** 保存才能正确解析，请勿另存为无 BOM。
    实测教训（同 list-start-apps.ps1）：无 BOM 时中文注释被按 ANSI 解码，末尾字节会吞掉
    换行，把紧随其后的那行代码整行变成注释 —— 表现为「脚本 exit 0、但那一行静默没执行」。
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [Parameter(Mandatory = $true)][string]$Targets
)

$ErrorActionPreference = 'Stop'

# 老系统（Win7/早期 Win10）默认只开 TLS 1.0，https 站会直接握手失败
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {
    # 这一条也不能用 Write-Error：此时 try/finally 还没进来，终止性错误会让 .done 永远不写
    [Console]::Error.WriteLine("设置 TLS1.2 失败：$($_.Exception.Message)")
}

if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}

$doneFile = Join-Path $OutDir '.done'

try {
    foreach ($entry in ($Targets -split ',')) {
        $item = $entry.Trim()
        if ($item -eq '') {
            continue
        }
        $bar = $item.IndexOf('|')
        if ($bar -le 0) {
            [Console]::Error.WriteLine("目标格式不对（应为 id|url）：$item")
            continue
        }
        $id = $item.Substring(0, $bar).Trim()
        $url = $item.Substring($bar + 1).Trim()
        if (($id -eq '') -or ($url -eq '')) {
            [Console]::Error.WriteLine("目标格式不对（id 或 url 为空）：$item")
            continue
        }
        # 引擎 id 只应是简单标识符；挡住 "../" 这类越界写法
        if ($id -notmatch '^[A-Za-z0-9_\-]+$') {
            [Console]::Error.WriteLine("非法的引擎 id：$id")
            continue
        }
        $final = Join-Path $OutDir ($id + '.ico')
        if (Test-Path -LiteralPath $final) {
            continue        # 已有缓存：跳过（幂等）
        }
        $tmp = $final + '.tmp'
        try {
            if (Test-Path -LiteralPath $tmp) {
                Remove-Item -LiteralPath $tmp -Force
            }
            # -UseBasicParsing：PS 5.1 在没有 IE 引擎（Server Core / 精简系统）时会卡在解析器初始化
            Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 15 | Out-Null
            if (-not (Test-Path -LiteralPath $tmp)) {
                throw '下载后没有产生临时文件'
            }
            if ((Get-Item -LiteralPath $tmp).Length -le 0) {
                throw '下载到的文件是空的'
            }
            Move-Item -LiteralPath $tmp -Destination $final -Force
        } catch {
            [Console]::Error.WriteLine("下载 $id 失败（$url）：$($_.Exception.Message)")
            if (Test-Path -LiteralPath $tmp) {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
        }
    }
} finally {
    # 成败都要写完成标记：AHK 靠它结束轮询；不写就只能等超时。
    # 写失败也只能记 stderr（这里若抛终止性错误，就等于把「已写出的失败信息」一起毁掉）。
    try {
        [System.IO.File]::WriteAllText($doneFile, '1', (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        [Console]::Error.WriteLine("写完成标记失败（$doneFile）：$($_.Exception.Message)")
    }
}
