# ==================================================================
# 检查「会被单独运行」的 .ahk 是否都带 #ErrorStdOut
# 为什么：缺 #ErrorStdOut 时，加载期错误（#Include 找不到文件、#Requires 不满足、语法错）
#         发生在脚本执行之前，OnError 兜不住，AHK 只能弹模态框打断用户桌面。
#         只有 #ErrorStdOut 能让它改为写 stderr。详见 .trae\rules\lessons-learned.md。
# 范围：test\ 下所有 .ahk，但**排除 test\lib\**（Yunit 等是被 #Include 的库，从不单独运行，
#       写不写都不影响用户；算进来只会让门禁永远红）；
#       tmp\ 下所有 .ahk（临时探针），但**排除 tmp\ahkcheck\**（上一轮 #Include 加载实验的留档，
#       A.ahk 是被 include 的片段、B.ahk 靠重复 include 做对照、C.ahk 是「是否被执行」探针，
#       都刻意保持原样，加指令会改变实验条件）；
#       src\ 与 Main.ahk 不查（产品脚本由 GlobalError.ahk 兜底）。
# 用法：powershell -ExecutionPolicy Bypass -File scripts\check_ahk_errorstdout.ps1
# 判定：有违规 → 打印清单并 exit 1；全通过 → 打印 OK 并 exit 0
# 注意：判断前会**先剔除 `/* */` 块注释**（只处理非嵌套块注释；行注释 `;` 不受影响，因为指令必须
#       出现在行首），否则「块注释里写了一句 #ErrorStdOut」会被当成真声明而假通过。
# 兼容 Windows PowerShell 5.1 与 PowerShell 7
# ==================================================================
$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path

$targets = @()
$targets += Get-ChildItem -LiteralPath (Join-Path $root "test") -Recurse -Filter *.ahk -File |
    Where-Object { $_.FullName -notlike "*\test\lib\*" }
$tmpDir = Join-Path $root "tmp"
if (Test-Path -LiteralPath $tmpDir) {
    $targets += Get-ChildItem -LiteralPath $tmpDir -Recurse -Filter *.ahk -File |
        Where-Object { $_.FullName -notlike "*\tmp\ahkcheck\*" }
}

$bad = @()
foreach ($f in $targets) {
    # 只看文件头 40 行：这些指令按约定写在头部，也避免匹配到注释里的示例代码。
    # 判断前先剔除 AHK 的 /* */ 块注释 —— 块注释里的 #ErrorStdOut 只是「看起来像声明」，实际没生效
    # （只处理非嵌套块注释）。替换时保留换行、其余字符换成空格，免得把前后两行拼成一行后误判行首。
    $text = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8
    if ($null -eq $text) { $text = "" }
    $text = [regex]::Replace($text, '(?s)/\*.*?\*/', { param($m) [regex]::Replace($m.Value, '[^\r\n]', ' ') })
    $head = ($text -split "`r?`n") | Select-Object -First 40
    if (-not ($head | Where-Object { $_ -match '^\s*#ErrorStdOut\b' })) {
        $bad += $f.FullName.Substring($root.Length + 1)
    }
}

if ($bad.Count -gt 0) {
    Write-Output "缺少 #ErrorStdOut 的 .ahk（$($bad.Count) 个）："
    $bad | ForEach-Object { Write-Output "  $_" }
    Write-Output "修法：在 #Requires 行之后补一行 #ErrorStdOut（模板见 .trae\rules\lessons-learned.md）"
    exit 1
}
Write-Output "OK：$($targets.Count) 个会被单独运行的 .ahk 均带 #ErrorStdOut"
exit 0
