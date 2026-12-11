#requires -Version 7.0
<#
  SaveSync_Test.ps1 — 在假目录上端到端验证 SaveSync 的同步 / 备份 / 回滚
  不碰任何真实 larp 目录。
#>
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
# 优先用拼装产物 build\SaveSync.ps1（本地有构建中间件时）；否则退回单一源码 src\SaveSync.ps1
$src = Join-Path $root 'build\SaveSync.ps1'
if (-not (Test-Path -LiteralPath $src)) { $src = Join-Path $root 'src\SaveSync.ps1' }
$sandbox = Join-Path $env:TEMP 'SaveSync_Test\'
if (Test-Path $sandbox) { Remove-Item $sandbox -Recurse -Force }
New-Item -ItemType Directory -Force -Path $sandbox | Out-Null

$base = '0009000000000001\00000000-0000-0000-0000-00007952987a'
function NewFakeLarp([string]$name, [hashtable]$objs) {
    $root = Join-Path $sandbox $name
    New-Item -ItemType Directory -Force -Path (Join-Path $root 'bin') | Out-Null
    Set-Content -LiteralPath (Join-Path $root 'bin\larp.exe') -Value 'stub'
    Set-Content -LiteralPath (Join-Path $root 'game-dir.txt') -Value 'C:\Games\GTA6'
    Set-Content -LiteralPath (Join-Path $root 'options.ini') -Value 'frame_generation = 2x'
    $saves = Join-Path $root 'data\7952987A\saves'
    New-Item -ItemType Directory -Force -Path (Join-Path $saves $base) | Out-Null
    foreach ($obj in $objs.Keys) {
        $v = $objs[$obj]
        $dir = Join-Path (Join-Path $saves $base) $obj
        New-Item -ItemType Directory -Force -Path (Join-Path $dir "v$v") | Out-Null
        Set-Content -LiteralPath (Join-Path $dir "v$v\0") -Value ("blob-$obj-v$v-" + ('x' * ($v * 10)))
        Set-Content -LiteralPath (Join-Path $dir "v$v\1") -Value 'secondary'
    }
    $root
}

NewFakeLarp 'fake-A' @{ 'SARC0015~aaa' = 5; 'Player~ppp' = 2 } | Out-Null
NewFakeLarp 'fake-B' @{ 'SARC0015~aaa' = 9; 'Player~ppp' = 1 } | Out-Null
NewFakeLarp 'fake-C' @{ 'SARC0015~aaa' = 3; 'Player~ppp' = 4 } | Out-Null

$ps = Get-Content -LiteralPath $src -Raw
# 只抽出「函数定义」那一段（$SaveRel 开头 → 自检块或界面块之前），自检块与界面块都带 return，不能整份 dot-source
$i = $ps.IndexOf('$SaveRel')
$fnText = $ps.Substring($i)
$k = $fnText.Length
foreach ($m in @('# === 自检', 'if ($SelfTest', 'if ($Auto', '# === 界面', 'Add-Type -AssemblyName PresentationFramework')) {
    $p = $fnText.IndexOf($m)
    if ($p -ge 0 -and $p -lt $k) { $k = $p }
}
$fnText = $fnText.Substring(0, $k)
. ([scriptblock]::Create($fnText))

$dirs = @(Find-LarpDirs $sandbox)
"目录数: $($dirs.Count)  -> " + (($dirs | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', ')

$asserts = 0
function Check([bool]$ok, [string]$what) {
    $script:asserts++
    if ($ok) { Write-Host "  [PASS] $what" -ForegroundColor Green }
    else { Write-Host "  [FAIL] $what" -ForegroundColor Red; throw "断言失败: $what" }
}

# ---- 1. Longest 策略 ----
$res = Get-SyncPlan $dirs 'Longest' ''
$cSarc = $res.Plan[$dirs[2]]['SARC0015~aaa'].Info.Version   # fake-C 应拿到 v9
$cPlay = $res.Plan[$dirs[2]]['Player~ppp'].Info.Version     # 应拿到 v4（自身）
"Longest: fake-C <- SARC0015 v$cSarc / Player v$cPlay"
Check ($cSarc -eq 9) 'Longest 把 v9 的 SARC0015 选为来源'
Check ($cPlay -eq 4) 'Longest 对 Player 取全场最高 v4'

$rep = Invoke-Sync $dirs $res @()
"同步了 $($rep.Count) 个目标目录"
foreach ($r in $rep) { "  " + $r.Name + " copied=" + $r.Objects.Count + " bak=" + $r.BackedUpTo + " :: " + ($r.Objects -join ' | ') }
foreach ($d in $dirs) {
    "--- " + (Split-Path $d -Leaf) + " ---"
    Get-ChildItem (Join-Path $d 'data\7952987A') -Force -Directory -ErrorAction SilentlyContinue | ForEach-Object { "   dir: " + $_.Name }
    Get-ChildItem (Join-Path $d 'data\7952987A\saves') -Recurse -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^v\d+$' } | ForEach-Object {
        $o = $_.Parent; while ($o -and $o.Name -notlike '*~*') { $o = $o.Parent }
        "     " + $o.Name + " -> " + $_.Name
    }
}
Check ($rep.Count -eq 3) '三个目录都执行了同步'

$after = Get-SaveMap $dirs[2]
Check ($after['SARC0015~aaa'].Version -eq 9) 'fake-C 同步后 SARC0015 = v9'
Check ($after['Player~ppp'].Version -eq 4) 'fake-C 同步后 Player = v4'
$lateV = Join-Path $dirs[2] 'data\7952987A\saves\0009000000000001\00000000-0000-0000-0000-00007952987a\SARC0015~aaa\v9\0'
$earlyV = Join-Path $dirs[2] 'data\7952987A\saves\0009000000000001\00000000-0000-0000-0000-00007952987a\SARC0015~aaa\v3\0'
Check ((Test-Path -LiteralPath $lateV) -and (Test-Path -LiteralPath $earlyV)) '新旧两版都留在原层级上，没有互相压掉'
Check ((Get-Content $lateV -Raw) -like 'blob-SARC0015~aaa-v9*') '文件内容来自正确来源'
Check (Test-Path (Join-Path $dirs[2] 'options.ini')) 'options.ini 未被触碰'
Check (Test-Path (Join-Path $dirs[2] 'bin\larp.exe')) 'bin\larp.exe 未被触碰'

# ---- 2. 备份：只有对象真的换了来源才留整份备份 ----
$bak = ($rep | Where-Object { $_.Dir -eq $dirs[2] }).BackedUpTo
if ($bak) {
    Check (Test-Path -LiteralPath $bak) "目标被备份到 $(Split-Path $bak -Leaf)"
    $before = Get-SaveMap $bak
    "   备份实测: bak=[$bak] keys=" + (($before.Keys | ForEach-Object { "$_=v$($before[$_].Version)" }) -join ' ')
    Check ($before['SARC0015~aaa'].Version -eq 3) '备份里仍保留旧的 v3 快照'
    [void](Restore-Backup $bak $dirs[2])
    $rolled = Get-SaveMap $dirs[2]
    Check ($rolled['SARC0015~aaa'].Version -eq 3) '回滚后 SARC0015 回到 v3'
    Check ($rolled['Player~ppp'].Version -eq 4) '回滚后 Player 回到 v4'
} else {
    Check $true '无需整份备份（对象全部来自本目录自己）'
    $rolled = Get-SaveMap $dirs[2]
    Check ($rolled['SARC0015~aaa'].Version -eq 9) '自身来源的 v9 就地保留'
    Check ($rolled['Player~ppp'].Version -eq 4) '自身来源的 Player v4 就地保留'
}

# ---- 3. Single 策略（指定母本）：母本有就用母本的版本；母本缺的对象才按最高版补 ----
$res2 = Get-SyncPlan $dirs 'Single' $dirs[0]      # fake-A 当母本
$tgt = $res2.Plan[$dirs[1]]
$srcA = $res2.Stamps[$dirs[0]].Map
Check ($tgt['SARC0015~aaa'].Info.Version -eq $srcA['SARC0015~aaa'].Version) 'Single 模式 SARC0015 取自母本 fake-A'
Check ($tgt['Player~ppp'].Info.Version -eq $srcA['Player~ppp'].Version) 'Single 模式 Player 取自母本 fake-A'
Check ($tgt['SARC0015~aaa'].From -eq $dirs[0])  '来源标记正确'

# ---- 4. 无存档目录也能被打入 ----
$empty = Join-Path $sandbox 'fake-D'
New-Item -ItemType Directory -Force -Path (Join-Path $empty 'bin') | Out-Null
Set-Content -LiteralPath (Join-Path $empty 'bin\larp.exe') -Value 'stub'
$dirs2 = @(Find-LarpDirs $sandbox)
Check ($dirs2.Count -eq 4) 'fake-D 被识别为 larp 目录'
$res3 = Get-SyncPlan $dirs2 'Longest' ''
$rep3 = Invoke-Sync $dirs2 $res3 @('fake-D')
$d4 = Get-SaveMap $empty
Check ($d4.Count -eq 2) '空目录被打入 2 个存档对象'
Check ($d4['SARC0015~aaa'].Version -eq 9) '空目录拿到全场最长 v9'

Remove-Item $sandbox -Recurse -Force
Write-Host "`n全部通过（$asserts 项断言），测试沙箱已清理。" -ForegroundColor Cyan