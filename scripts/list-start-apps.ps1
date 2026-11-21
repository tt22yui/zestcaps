<#
.SYNOPSIS
    枚举「开始菜单里能搜到的应用」（含 UWP / 应用商店应用），每行输出「名称<TAB>AppID」。

.DESCRIPTION
    启动器（src\Launcher\Index.ahk）用它补齐 AppsFolder 这一层：开始菜单的 .lnk 里没有
    「计算器」「终端」这类 UWP 应用，只能由 Shell 的 AppsFolder 命名空间给出。
    AppID 可直接拿去 Run("shell:AppsFolder\<AppID>") 启动。

    编码：AHK 侧把输出重定向到文件，而 PowerShell 5.1 的默认输出编码是本机 ANSI，
    中文名称会乱码。故本脚本**自己写文件**（UTF-8 无 BOM），并在写完后落地
    "<OutFile>.done" 作为完成标记（AHK 只认这个标记，避免读到半截文件）。

.PARAMETER OutFile
    结果文件路径。省略时写标准输出（调用方需自行处理编码）。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\list-start-apps.ps1 -OutFile C:\tmp\apps.txt

.NOTES
    本文件含中文，PowerShell 5.1 需以 UTF-8 BOM 保存才能正确解析，请勿另存为无 BOM。
    实测教训：无 BOM 时中文注释被按 ANSI 解码，末尾字节会吞掉换行，把紧随其后的那行代码
    整行变成注释 —— 表现为「脚本 exit 0、但那一行静默没执行」。
#>
[CmdletBinding()]
param(
    [string]$OutFile = ""
)

$ErrorActionPreference = 'Stop'

$lines = New-Object System.Collections.Generic.List[string]
foreach ($app in (Get-StartApps)) {
    $name = [string]$app.Name
    $id = [string]$app.AppID
    if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($id)) {
        continue
    }
    # 名称里的制表符会破坏 TSV，统一换成空格
    $lines.Add(($name -replace "`t", " ") + "`t" + $id)
}

$utf8 = New-Object System.Text.UTF8Encoding($false)

if ($OutFile -ne "") {
    [System.IO.File]::WriteAllLines($OutFile, $lines, $utf8)
    # 完成标记：AHK 轮询它而不是结果文件本身，杜绝「读到只写了一半的文件」
    [System.IO.File]::WriteAllText("${OutFile}.done", "1", $utf8)
} else {
    [Console]::OutputEncoding = $utf8
    foreach ($line in $lines) {
        Write-Output $line
    }
}
