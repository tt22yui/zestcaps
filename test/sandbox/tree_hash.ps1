param(
    # Root directory to hash (host: <repo>\src, guest: C:\work\src)
    [Parameter(Mandatory = $true)][string]$Root,
    # Optional: write the hash to this file as plain ASCII (batch callers read it with `set /p`;
    # piping PowerShell stdout into cmd redirection is encoding-dependent, a file is not).
    [string]$OutFile = ''
)
$ErrorActionPreference = 'Stop'

# Deterministic SHA256 over a directory tree:
#   for every file (sorted by absolute path): "<relative path>|<sha256 of bytes>"
#   then SHA256 over that manifest.
# Both sides (host repo and guest working copy) must produce the same value,
# otherwise the guest is testing stale code. ASCII-only on purpose.
$rootFull = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\')
$files = Get-ChildItem -LiteralPath $rootFull -Recurse -File -Force | Sort-Object FullName

$sb = New-Object System.Text.StringBuilder
foreach ($f in $files) {
    $rel = $f.FullName.Substring($rootFull.Length).TrimStart('\')
    $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    [void]$sb.Append($rel).Append('|').Append($h).Append("`n")
}

$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($sb.ToString()))
} finally {
    $sha.Dispose()
}
$hex = -join ($hash | ForEach-Object { $_.ToString('x2') })

if ($OutFile -ne '') {
    [System.IO.File]::WriteAllText($OutFile, $hex + "`r`n", [System.Text.Encoding]::ASCII)
} else {
    $hex
}
