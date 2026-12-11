param(
    [string]$SrcDir,
    [string]$OutFile
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
if (-not $SrcDir)  { $SrcDir  = Join-Path $repo 'src' }
if (-not $OutFile) { $OutFile = Join-Path $repo 'build\SaveSync.ps1' }

# 把入口和 5 个模块拼成单文件：入口里 3 行模块 dot-source 换成模块正文，
# 2 行界面 dot-source 同理。注意：入口里的 dot-source 行必须单独成行且不缩进，
# 也不能包在 if 里 —— 这里是按行匹配替换的。

$main = [System.Collections.Generic.List[string]]::new()
foreach ($l in (Get-Content -LiteralPath (Join-Path $SrcDir 'SaveSync.ps1') -Encoding UTF8)) { $main.Add([string]$l) }

$modNames  = @('KeyMap.ps1', 'SavePack.ps1', 'SavePackScan.ps1')
$guiNames  = @('gui.xaml.ps1', 'gui.logic.ps1')

# 找到两处界面 dot-source 的行号（模块那三行在它们之前，单独处理）
$guiIdx = @()
for ($i = 0; $i -lt $main.Count; $i++) {
    if ($main[$i] -match "^\. \(Join-Path \`$PSScriptRoot '(gui\.xaml|gui\.logic)\.ps1'\)") { $guiIdx += $i }
}
if ($guiIdx.Count -ne 2) { throw "预期 2 处界面 dot-source，实际 $($guiIdx.Count)" }

$buf = [System.Collections.Generic.List[string]]::new()
$inModBlock = $false
$modDone    = $false

function Add-Inline([System.Collections.Generic.List[string]]$target, [string]$srcDir, [string]$name) {
    $target.Add("# ===== 内联：$name =====")
    foreach ($line in (Get-Content -LiteralPath (Join-Path $srcDir $name) -Encoding UTF8)) { $target.Add([string]$line) }
    $target.Add("# ===== 内联结束：$name =====")
}

for ($i = 0; $i -lt $main.Count; $i++) {
    $line = $main[$i]

    # ---- 模块块：从 "# 键位 / 存档包 逻辑" 注释开始，到三个模块加载块结束 ----
    if (-not $modDone -and $line -match '^\$__modRoot = \$PSScriptRoot') { $inModBlock = $true }
    if ($inModBlock) {
        # 模块块里遇到收尾的 } 就结束（模块 dot-source 的最后一行）
        if ($line -match '^\}$' -and $i -gt 0 -and $main[$i - 1] -match '^\s*\}$') {
            foreach ($m in $modNames) { Add-Inline $buf $SrcDir $m }
            $inModBlock = $false
            $modDone    = $true
        }
        continue
    }

    # ---- 界面两处 dot-source ----
    $hit = -1
    for ($g = 0; $g -lt 2; $g++) { if ($i -eq $guiIdx[$g]) { $hit = $g } }
    if ($hit -ge 0) { Add-Inline $buf $SrcDir $guiNames[$hit]; continue }

    $buf.Add($line)
}

if (-not $modDone) { throw '没找到模块加载块（$__modRoot = $PSScriptRoot ... }），源码结构与打包脚本对不上' }

$dirName = Split-Path $OutFile -Parent
New-Item -ItemType Directory -Force -Path $dirName | Out-Null
[IO.File]::WriteAllLines($OutFile, $buf, (New-Object System.Text.UTF8Encoding($false)))
Write-Output "已生成 $OutFile （$($buf.Count) 行）"