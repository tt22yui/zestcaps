<#
.SYNOPSIS
    由 pinyin-data（MIT）生成启动器用的拼音表 src\Launcher\PinyinData.ahk。

.DESCRIPTION
    产物是「按音节分组」的 AHK 数据文件，每个音节一行：
        LauncherPinyinGroup("wei", "危威微…")
    首字母与全拼都在运行期由 Pinyin.ahk 从这张表派生（微 → wei → w / wei），
    所以这里只需要「汉字 → 它的第一读音」这一层最小信息。

    口径（与需求逐条对应，改之前先想清楚为什么）：
      - 只收 GB2312 常用字（6763 个）：码位必须在 0x4E00-0x9FFF，且 CP936 编码为两字节、
        首字节 0xB0-0xF7、尾字节 0xA1-0xFE。生僻字搜不到是刻意的：表越小明表/建表越快，
        而这些字本身几乎不会出现在开始菜单的应用名里。
      - 每个字只取**第一个读音**（「行」取 xing 而不是 hang），与输入法默认候选一致。
      - 去声调：NFD 分解 → 删掉 NonSpacingMark → NFC 合成；ü 系列先换成 v（否则去声调时
        两点的 diaeresis 也是 NonSpacingMark，会被一起删掉，"lǜ" 就变成 "lu" 了）。
      - 结果必须匹配 ^[a-z]+$，否则该字按「无拼音」丢弃 —— 宁可搜不到，也不往表里写脏音节。

    可重复运行：同样的输入必然产出逐字节相同的文件（音节按字母序、组内按源文件出现顺序）。

.PARAMETER Source
    pinyin.txt 的本地路径。省略时从下面的 URL 下载到临时目录，跑完删除。

.PARAMETER OutFile
    产物路径。省略时为仓库内的 src\Launcher\PinyinData.ahk。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\gen-pinyin-data.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File scripts\gen-pinyin-data.ps1 -Source C:\tmp\pinyin.txt -OutFile D:\tmp\PinyinData.ahk

.NOTES
    本文件含中文，PowerShell 5.1 需以 UTF-8 **BOM** 保存才能正确解析，请勿另存为无 BOM。
    实测教训（scripts\list-start-apps.ps1 同款）：无 BOM 时中文注释被按 ANSI 解码，末尾字节会
    吞掉换行，把紧随其后的那一行代码整行变成注释 —— 表现为「脚本 exit 0、但那一行静默没执行」。

    读源文件必须显式按 UTF-8：PS 5.1 的 Get-Content 默认按本机 ANSI 解码，实测会把中文和
    **换行**一起读坏（44442 行被并成几十行、拼音全成乱码），故用 File.ReadAllLines 显式传编码。

    产物按仓库约定写 UTF-8 无 BOM + CRLF：BOM 会让 AHK 把首行的 ; 注释读成语句。
#>
[CmdletBinding()]
param(
    [string]$Source = "",
    [string]$OutFile = ""
)

$ErrorActionPreference = 'Stop'

# pinyin-data 的原始数据（MIT）；版本号写进产物头部，便于日后对照
$PinyinVersion = '0.16.0'
$PinyinUrl = 'https://raw.githubusercontent.com/mozillazg/pinyin-data/master/pinyin.txt'

$RepoRoot = Split-Path -Parent $PSScriptRoot
if ($OutFile -eq "") {
    $OutFile = Join-Path $RepoRoot 'src\Launcher\PinyinData.ahk'
}

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# ------------------------------------------------------------------
# 纯函数：拼音读音 → 无调音节（不含声调、ü→v、只留小写字母）
# 不合规（含非字母、空串）返回空串，由调用方丢弃该字
# ------------------------------------------------------------------
function ConvertTo-Syllable {
    param([string]$Reading)

    if ([string]::IsNullOrWhiteSpace($Reading)) {
        return ""
    }
    # ü 的五个形态先换成 v（含带调版本 ǖǘǚǜ）；换在分解之前，否则两点会随声调一起被删掉
    $text = $Reading.Trim()
    $text = $text.Replace([char]0x00FC, [char]'v')   # ü
    $text = $text.Replace([char]0x01D6, [char]'v')   # ǖ
    $text = $text.Replace([char]0x01D8, [char]'v')   # ǘ
    $text = $text.Replace([char]0x01DA, [char]'v')   # ǚ
    $text = $text.Replace([char]0x01DC, [char]'v')   # ǜ

    # NFD 把「á」拆成 a + U+0301，删掉所有 NonSpacingMark 即去调，再 NFC 合回去
    $decomposed = $text.Normalize([System.Text.NormalizationForm]::FormD)
    $plain = New-Object System.Text.StringBuilder
    foreach ($ch in $decomposed.ToCharArray()) {
        $category = [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($ch)
        if ($category -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$plain.Append($ch)
        }
    }
    $result = $plain.ToString().Normalize([System.Text.NormalizationForm]::FormC).ToLowerInvariant()
    if ($result -match '^[a-z]+$') {
        return $result
    }
    return ""
}

# ------------------------------------------------------------------
# 取源文件：本地路径优先；没给就下载到临时目录，跑完清理
# ------------------------------------------------------------------
$tempSource = ""
if ($Source -eq "") {
    $tempSource = Join-Path ([System.IO.Path]::GetTempPath()) ("pinyin-data-" + [Guid]::NewGuid().ToString('N') + ".txt")
    Write-Verbose "下载 $PinyinUrl → $tempSource"
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $PinyinUrl -OutFile $tempSource -UseBasicParsing
    $Source = $tempSource
}
if (-not (Test-Path -LiteralPath $Source)) {
    throw "找不到拼音源文件：$Source"
}

try {
    # ⚠️ 必须显式传 UTF-8 编码：默认编码会把中文与换行一起读坏（见 .NOTES）
    $lines = [System.IO.File]::ReadAllLines($Source, $Utf8NoBom)
    $gb2312 = [System.Text.Encoding]::GetEncoding(936)

    $groups = @{}     # 音节 → List[string]（组内保持源文件出现顺序）
    $charCount = 0

    foreach ($line in $lines) {
        if ($line.StartsWith('#')) {
            continue
        }
        if (-not $line.StartsWith('U+')) {
            continue
        }
        $colon = $line.IndexOf(':')
        if ($colon -lt 0) {
            continue
        }
        # 码位：U+XXXX 或 U+XXXXX
        $code = 0
        $codeText = $line.Substring(2, $colon - 2)
        if (-not [int]::TryParse($codeText,
                [System.Globalization.NumberStyles]::HexNumber,
                [System.Globalization.CultureInfo]::InvariantCulture,
                [ref]$code)) {
            continue
        }
        # 只看 CJK 统一表意文字基本区
        if ($code -lt 0x4E00 -or $code -gt 0x9FFF) {
            continue
        }
        # 读音：截断到 # 之前（# 后面是示例字形），多读音用逗号分隔
        $rest = $line.Substring($colon + 1)
        $hash = $rest.IndexOf('#')
        if ($hash -ge 0) {
            $rest = $rest.Substring(0, $hash)
        }
        $rest = $rest.Trim()
        if ($rest -eq "") {
            continue
        }
        $readings = $rest.Split(',')
        $first = $readings[0].Trim()
        if ($first -eq "") {
            continue
        }
        $hanzi = [char]$code
        # GB2312 过滤：两字节、首字节 0xB0-0xF7、尾字节 0xA1-0xFE；不满足即生僻字
        $bytes = $gb2312.GetBytes([string]$hanzi)
        if ($bytes.Length -ne 2) {
            continue
        }
        if ($bytes[0] -lt 0xB0 -or $bytes[0] -gt 0xF7) {
            continue
        }
        if ($bytes[1] -lt 0xA1 -or $bytes[1] -gt 0xFE) {
            continue
        }
        $syllable = ConvertTo-Syllable $first
        if ($syllable -eq "") {
            continue
        }
        if (-not $groups.ContainsKey($syllable)) {
            $groups[$syllable] = New-Object System.Collections.Generic.List[string]
        }
        $groups[$syllable].Add([string]$hanzi)
        $charCount++
    }

    # ------------------------------------------------------------------
    # 落盘：音节按字母序，组内按出现顺序；正文一行一个 LauncherPinyinGroup
    # ------------------------------------------------------------------
    $syllables = @($groups.Keys | Sort-Object)
    $builder = New-Object System.Text.StringBuilder
    [void]$builder.Append("; ==================================================================`r`n")
    [void]$builder.Append("; 启动器 —— 拼音表（GB2312 常用字 $charCount 个，按音节分组）`r`n")
    [void]$builder.Append("; 数据来源：pinyin-data v$PinyinVersion（MIT）https://github.com/mozillazg/pinyin-data`r`n")
    [void]$builder.Append("; 生成：scripts\gen-pinyin-data.ps1（勿手工编辑；改数据请改脚本重跑）`r`n")
    [void]$builder.Append("; 每个字取第一读音、去声调、ü→v；生僻字不在表内时按「无拼音」跳过`r`n")
    [void]$builder.Append("; ==================================================================`r`n")
    foreach ($syllable in $syllables) {
        $chars = -join $groups[$syllable]
        [void]$builder.Append('LauncherPinyinGroup("' + $syllable + '", "' + $chars + '")' + "`r`n")
    }

    $outDir = Split-Path -Parent $OutFile
    if ($outDir -ne "" -and -not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($OutFile, $builder.ToString(), $Utf8NoBom)

    $size = (Get-Item -LiteralPath $OutFile).Length
    Write-Output ("生成完成：{0}" -f $OutFile)
    Write-Output ("  汉字 {0} 个 / 音节 {1} 个 / 文件 {2} 字节" -f $charCount, $syllables.Count, $size)
} finally {
    if ($tempSource -ne "" -and (Test-Path -LiteralPath $tempSource)) {
        Remove-Item -LiteralPath $tempSource -Force -Confirm:$false
    }
}
