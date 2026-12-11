#requires -Version 7.0
<#
  SaveSync —— GTA6 / larp 存档与键位工具
  ────────────────────────────────────────────────────────────
  三个功能：
   1) 存档同步：扫描盘里所有 larp 包，逐存档对象比版本号，取最长/指定母本，同步前整体备份
   2) 键位迁移：controls.ini（LarpCity v1.3.x）⇄ bindings.ini（larp amd-4.6.x / v1.2.x）互转迁移
   3) 导入导出：存档包 .gtasaves / 键位包 .gtakeys
  命令行：
   SaveSync.ps1                         打开界面
   SaveSync.ps1 -SelfTest [-Root D:\]   只读预演
   SaveSync.ps1 -Auto -Mode Single -Source <目录名> -Targets "a,b"
   SaveSync.ps1 -Restore <备份目录…>
   SaveSync.ps1 -MigrateKeys -Source <目录名> -Targets "a,b"
   SaveSync.ps1 -ExportSaves -Source <目录名> -Out <文件>
   SaveSync.ps1 -ImportSaves -Pack <文件> -Targets "a,b"
   SaveSync.ps1 -ExportKeys  -Source <目录名> -Out <文件>
   SaveSync.ps1 -ImportKeys  -Pack <文件> -Targets "a,b"
#>
param(
    [string]$Root = 'D:\',
    [switch]$SelfTest,
    [switch]$Auto,
    [string]$Mode = 'Longest',
    [string]$Source = '',
    [string]$Targets = '',
    [switch]$Restore,
    [switch]$MigrateKeys,
    [switch]$ExportSaves,
    [switch]$ImportSaves,
    [switch]$ExportKeys,
    [switch]$ImportKeys,
    [string]$Out = '',
    [string]$Pack = '',
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$Rest
)

# -Restore 后面的备份目录可能被参数绑定误当成别的值，这里按位置还原语义
if ($Restore) {
    $restList = @()
    foreach ($x in @($Mode) + @($Source) + @($Targets) + @($Rest)) {
        if (-not $x) { continue }
        foreach ($piece in @($x -split ',')) {
            $px = $piece.Trim().Trim('"')
            if (-not $px) { continue }
            if ($px -like '*saves.before-sync*' -or $px -like '*\backup*' -or (Test-Path -LiteralPath $px)) { $restList += $px }
        }
    }
    $Rest = @($restList)
    $Mode = 'Longest'; $Source = ''; $Targets = ''
}

$ErrorActionPreference = 'Stop'
$script:Headless = $SelfTest -or $Auto -or $Restore -or $MigrateKeys -or $ExportSaves -or $ImportSaves -or $ExportKeys -or $ImportKeys
if (-not $script:Headless) {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
# 为了让长任务（扫描/体检/修复）期间状态栏能刷新，需要 DoEvents
Add-Type -AssemblyName System.Windows.Forms
}
$SaveRel = 'data\7952987A\saves'

# ============================================================================
#  基础函数
# ============================================================================
function Find-LarpDirs([string]$root) {
    $out = @()
    try { $dirs = @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -notlike 'saves.before-*' -and $_.Name -notlike 'saves.*' }) } catch { return @() }
    foreach ($d in $dirs) {
        if (Test-GameDir $d.FullName) { $out += $d.FullName }
    }
    return @($out | Sort-Object)
}

# ---------------------------------------------------------------------------
#  识别一个目录是不是「游戏包」
#    A. 持有存档容器：<dir>\data\7952987A                （任何启动器的主判据）
#    A2. 持有启动器主程序：<dir>\bin\*.exe             （新装机/还没存档的包）
#    A3. 包特征文件：game-dir.txt / BUILD.txt / bindings.ini / controls.ini
#    B. 或直接就是容器父目录（<dir> 本身叫 data 且下面有 7952987A）
#    C. 或就是 7952987A 本身 / 它的 saves
#  跟启动器叫什么名字无关 —— 只要这个布局在就算，所以 amd / v1.3 / 别的 fork 都认
# ---------------------------------------------------------------------------
function Test-GameDir([string]$dir) {
    if (-not $dir) { return $false }
    $leaf = Split-Path $dir -Leaf
    if ($leaf -eq '7952987A') { return $true }
    if ($leaf -eq 'saves' -and (Split-Path $dir -Parent | Split-Path -Leaf) -eq '7952987A') { return $true }
    if ($leaf -eq 'data' -and (Test-Path -LiteralPath (Join-Path $dir '7952987A'))) { return $true }
    if (Test-Path -LiteralPath (Join-Path $dir 'data\7952987A')) { return $true }
    # 兜底：任意层的 data\7952987A（兼容包再套一层的发行版）
    foreach ($sub in @('game\data\7952987A', 'Game\data\7952987A')) {
        if (Test-Path -LiteralPath (Join-Path $dir $sub)) { return $true }
    }
    # 还没存过档的包：必须同时有「启动器特征文件」和「bin 下的 larp 可执行」，
    # 否则 D:\CMake、D:\Git、D:\steam 这种只有 bin\*.exe 的目录也会被误认成游戏目录。
    $hasMark = $false
    foreach ($f in @('game-dir.txt', 'BUILD.txt', 'bindings.ini', 'controls.ini')) {
        if (Test-Path -LiteralPath (Join-Path $dir $f)) { $hasMark = $true; break }
    }
    if (-not $hasMark) {
        if (Test-Path -LiteralPath (Join-Path $dir 'larp.exe')) { $hasMark = $true }
    }
    # bin 下直接放着 larp 系启动器，也算特征（有些发行版根目录不放 BUILD.txt / bindings.ini）
    if (-not $hasMark) {
        try {
            foreach ($exe in @(Get-ChildItem -LiteralPath (Join-Path $dir 'bin') -Filter '*.exe' -File -ErrorAction SilentlyContinue)) {
                if ($exe.Name -match '^(larp|LarpCity|launcher)') { $hasMark = $true; break }
            }
        } catch { }
    }
    if (-not $hasMark) { return $false }
    # 有特征文件，再看 bin 里是不是 larp 家族的启动器
    try {
        $bin = Join-Path $dir 'bin'
        if (Test-Path -LiteralPath $bin) {
            foreach ($exe in @(Get-ChildItem -LiteralPath $bin -Filter '*.exe' -File -ErrorAction SilentlyContinue)) {
                if ($exe.Name -match '^(larp|LarpCity|launcher)') { return $true }
            }
            # 有特征文件 + bin 目录存在，也认（不同发行版启动器名字不一定带 larp）
            return $true
        }
    } catch { }
    return $hasMark
}

# 深度扫描：把 root 下任意层级里带 data\7952987A 的目录都找出来（最多 4 层）
function Find-LarpDirsDeep([string]$root, [int]$maxDepth = 4) {
    $found = New-Object System.Collections.Generic.List[string]
    $seen = New-Object System.Collections.Generic.HashSet[string]
    $queue = New-Object System.Collections.Generic.Queue[object]
    $queue.Enqueue(@($root, 0))
    while ($queue.Count -gt 0) {
        $cur = $queue.Dequeue()
        $path = $cur[0]; $depth = [int]$cur[1]
        if ($depth -gt $maxDepth) { continue }
        if (-not $seen.Add($path)) { continue }
        if (Test-Path -LiteralPath (Join-Path $path 'data\7952987A')) {
            [void]$found.Add($path.TrimEnd('\'))
            continue   # 命中就不再往下钻，避免把 saves.before-* 也算成游戏包
        }
        $kids = $null
        try { $kids = @(Get-ChildItem -LiteralPath $path -Directory -Force -ErrorAction Stop) } catch { continue }
        foreach ($k in $kids) {
            $n = $k.Name
            if ($n -in @('Windows','$Recycle.Bin','System Volume Information','node_modules','.git','AppData','Windows.old')) { continue }
            if ($n -like 'saves.before-*' -or $n -like 'saves.*') { continue }
            if ($n -eq 'data') { continue }          # data 由本层直接判掉
            $queue.Enqueue(@($k.FullName, $depth + 1))
        }
    }
    return @($found | Sort-Object)
}

function Get-SavesDir([string]$dir) {
    # 存档根：<dir>\data\7952987A\saves；备份目录（saves.before-*）里根就是它自己
    $a = Join-Path $dir $SaveRel
    if (Test-Path -LiteralPath $a) { return $a.TrimEnd('\') }
    $leaf = Split-Path $dir -Leaf
    if ($leaf -like 'saves.before-sync-*' -or $leaf -like 'saves.before-import-*' -or
        $leaf -like 'savesbroken*' -or $leaf -like 'saves.broken-*') { return $dir.TrimEnd('\') }
    $b = Join-Path $dir 'saves'
    if (Test-Path -LiteralPath $b) { return $b.TrimEnd('\') }
    return $a.TrimEnd('\')
}

# ---------------------------------------------------------------------------
#  存档树自愈
#  游戏（larp 的 xgamesave 模拟层）只认 <saves>\<容器ID>\<guid>\<对象~hash>\vN 这一种布局。
#  一旦 saves 里出现第二份容器副本（例如把备份目录误放进 saves 内部），
#  同一容器 ID 会被枚举两次，提交阶段判 "no complete committed save version"，
#  从此静默拒绝保存（不报错、不写文件、不落日志）。
#  所以每次同步/导入前先把这些杂物搬到 7952987A 下，绝不留在 saves 里。
# ---------------------------------------------------------------------------
function Get-ContainerDirs([string]$saves) {
    $out = @()
    if (-not (Test-Path -LiteralPath $saves)) { return $out }
    foreach ($d in (Get-ChildItem -LiteralPath $saves -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^[0-9A-Fa-f]{16}$') { $out += $d }
    }
    return $out
}

function Repair-SavesTree([string]$saves) {
    $moved = @()
    if (-not (Test-Path -LiteralPath $saves)) { return $moved }
    $parent = Split-Path $saves -Parent
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    foreach ($d in (Get-ChildItem -LiteralPath $saves -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^[0-9A-Fa-f]{16}$') { continue }
        $dst = Join-Path $parent ("saves.junk-$stamp-" + $d.Name.TrimStart('.', '\'))
        $i = 1
        while (Test-Path -LiteralPath $dst) { $dst = Join-Path $parent ("saves.junk-$stamp-$i-" + $d.Name.TrimStart('.', '\')); $i++ }
        Move-Item -LiteralPath $d.FullName -Destination $dst -Force
        $moved += [pscustomobject]@{ From = $d.FullName; To = $dst }
    }
    return $moved
}

# 校验：每个对象目录下只允许存在一个 vN，且 vN 里的 0/1/manifest 齐全
function Test-SavesTree([string]$saves) {
    $issues = @()
    if (-not (Test-Path -LiteralPath $saves)) { return $issues }
    if (@(Get-ContainerDirs $saves).Count -eq 0) { return $issues }
    foreach ($vd in (Get-ChildItem -LiteralPath $saves -Recurse -Directory -ErrorAction SilentlyContinue)) {
        if ($vd.Name -notmatch '^v(\d+)$') { continue }
        $obj = $vd.Parent
        if (-not $obj -or $obj.Name -notlike '*~*') { continue }
        $vers = @(Get-ChildItem -LiteralPath $obj.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^v\d+$' })
        if ($vers.Count -gt 1) {
            $issues += "$($obj.Name) 下同时存在 $($vers.Count) 个版本（$(($vers | ForEach-Object { $_.Name }) -join ',')）—— 游戏会拒绝保存"
        }
        foreach ($need in @('0', 'manifest')) {
            if (-not (Test-Path -LiteralPath (Join-Path $vd.FullName $need))) {
                $issues += "$($obj.Name)\$($vd.Name) 缺 $need"
            }
        }
        break   # 每个对象只看一次（下面的 vers.Count 已经覆盖）
    }
    return $issues
}

function Get-SaveMap([string]$dir) {
    $saves = Get-SavesDir $dir
    $map = [ordered]@{}
    if (-not (Test-Path -LiteralPath $saves)) { return $map }
    $vdirs = @(Get-ChildItem -LiteralPath $saves -Recurse -Directory -ErrorAction SilentlyContinue |
        Where-Object {
            if ($_.Name -notmatch '^v\d+$') { return $false }
            # 只排除 saves 内部嵌套的备份副本；$saves 本身是备份目录时要照常统计
            $rel = $_.FullName.Substring($saves.Length)
            if ($rel -like '*.before-sync-*' -or $rel -like '*.before-import-*' -or
                $rel -like '*\saves.before-*' -or $rel -like '*\saves.broken-*') { return $false }
            return $true
        })
    foreach ($vdir in $vdirs) {
        $ver = [int]($vdir.Name.Substring(1))
        $objDir = $vdir.Parent
        $guard = 0
        while ($objDir -and $guard -lt 20) {
            if ($objDir.FullName.TrimEnd('\') -eq $saves) { $objDir = $null; break }
            if ($objDir.Name -like '*~*') { break }
            $objDir = $objDir.Parent
            $guard++
        }
        if (-not $objDir) { continue }
        $objName = $objDir.Name
        $leafObjPath = $objDir.FullName
        $blob = Join-Path $vdir.FullName '0'
        if (-not (Test-Path -LiteralPath $blob)) { continue }
        $fi = Get-Item -LiteralPath $blob
        $cur = $map[$objName]
        if (-not $cur -or $ver -gt $cur.Version -or ($ver -eq $cur.Version -and $fi.Length -gt $cur.Bytes)) {
            $map[$objName] = [pscustomobject]@{
                Object = $objName; Version = $ver; Bytes = $fi.Length; Wrote = $fi.LastWriteTime
                ObjPath = $leafObjPath
                ObjRel = $(if ($leafObjPath.TrimEnd('\') -eq $saves) { $objName } else { (Split-Path $leafObjPath -Parent).Substring($saves.Length).TrimStart('\') + '\' + $objName })
                InnerRel = $(if ($vdir.Parent.FullName.TrimEnd('\') -eq $leafObjPath.TrimEnd('\')) { '' } else { $vdir.Parent.FullName.Substring($leafObjPath.TrimEnd('\').Length).TrimStart('\') })
            }
        }
    }
    return $map
}

# 版本名：不同的启动器写法差很多，多探几处，都不中就用目录名
function Get-BuildName([string]$dir) {
    foreach ($n in @('BUILD.txt', 'README.txt', 'launcher.ini', 'version.txt')) {
        $b = Join-Path $dir $n
        if (-not (Test-Path -LiteralPath $b)) { continue }
        try {
            $head = Get-Content -LiteralPath $b -TotalCount 6 -ErrorAction Stop
        } catch { continue }
        foreach ($line in $head) {
            if ($line -match 'LarpCity\s+v?(\d+\.\d+[\.\w-]*)')        { return $matches[1] }
            if ($line -match 'tag\s+([\w\.\-]+),')                      { return $matches[1] }
            if ($line -match '(?:larp|LARP)[-_ ]?v?(\d+\.\d+[\.\w-]*)') { return $matches[1] }
            if ($line -match '^\s*version\s*=\s*(\S+)')                 { return $matches[1] }
        }
    }
    return ''
}

function Get-DirStamp([string]$dir) {
    $map = Get-SaveMap $dir
    $ver = -1; $bytes = 0; $files = 0; $wrote = [datetime]::MinValue
    foreach ($k in $map.Keys) {
        if ($map[$k].Version -gt $ver) { $ver = $map[$k].Version }
        $bytes += $map[$k].Bytes; $files++
        $wt = [datetime]$map[$k].Wrote; if ($wt -gt $wrote) { $wrote = $wt }
    }
    return [pscustomobject]@{
        Dir = $dir; Name = (Split-Path $dir -Leaf); Build = (Get-BuildName $dir)
        HasSaves = ($map.Count -gt 0); Version = $ver; Bytes = $bytes; Files = $files
        Wrote = $(if ($wrote -eq [datetime]::MinValue) { $null } else { $wrote }); Map = $map
    }
}

function Get-SyncPlan([string[]]$dirs, [string]$mode, [string]$source) {
    $stamps = @{}
    foreach ($d in $dirs) { $stamps[$d] = Get-DirStamp $d }
    if ($mode -eq 'Single' -and $source -and -not $stamps.ContainsKey($source)) {
        $hit = @($dirs | Where-Object { (Split-Path $_ -Leaf) -ieq $source })
        if ($hit.Count -eq 0) { $hit = @($dirs | Where-Object { (Split-Path $_ -Leaf) -like "*$source*" }) }
        if ($hit.Count -eq 1) { $source = $hit[0] }
        elseif ($hit.Count -gt 1) { throw "母本名不唯一，请写完整目录名：$(($hit | ForEach-Object { Split-Path $_ -Leaf }) -join '、')" }
        else { throw "找不到母本目录：$source（可选：$(($dirs | ForEach-Object { Split-Path $_ -Leaf }) -join '、')）" }
    }
    $allObjs = @()
    foreach ($d in $dirs) { $allObjs += @($stamps[$d].Map.Keys) }
    $allObjs = @($allObjs | Sort-Object -Unique)
    $plan = [ordered]@{}
    $layoutDepth = 99
    foreach ($d in $dirs) {
        foreach ($k in $stamps[$d].Map.Keys) {
            $rel = $stamps[$d].Map[$k].ObjRel
            $dep = @($rel -split '\\').Count
            if ($dep -lt $layoutDepth) { $layoutDepth = $dep }
        }
    }
    if ($layoutDepth -ge 99) { $layoutDepth = 1 }
    $layoutBase = @()
    foreach ($d in $dirs) {
        foreach ($k in $stamps[$d].Map.Keys) {
            $rel = $stamps[$d].Map[$k].ObjRel
            $segs = @($rel -split '\\')
            if ($segs.Count -eq $layoutDepth) { $layoutBase = $segs[0..($layoutDepth - 2)]; break }
        }
        if ($layoutBase.Count -gt 0) { break }
    }
    foreach ($dst in $dirs) {
        $picks = [ordered]@{}
        foreach ($obj in $allObjs) {
            if ($mode -eq 'Single' -and $source -and ($stamps[$source].Map -is [System.Collections.IDictionary]) -and ($stamps[$source].Map.Keys -contains $obj)) {
                $picks[$obj] = [pscustomobject]@{ From = $source; Info = $stamps[$source].Map[$obj] }
                continue
            }
            $bestDir = $null; $bestInfo = $null
            foreach ($d in $dirs) {
                $m = $stamps[$d].Map
                if (-not $m.Contains($obj)) { continue }
                $info = $m[$obj]
                if (-not $bestInfo -or $info.Version -gt $bestInfo.Version -or
                    ($info.Version -eq $bestInfo.Version -and $info.Bytes -gt $bestInfo.Bytes)) {
                    $bestDir = $d; $bestInfo = $info
                }
            }
            if ($bestInfo) { $picks[$obj] = [pscustomobject]@{ From = $bestDir; Info = $bestInfo } }
        }
        $plan[$dst] = $picks
    }
    return @{ Stamps = $stamps; Plan = $plan; LayoutBase = $layoutBase }
}

function Copy-Tree([string]$src, [string]$dst) {
    # 自己写递归复制：Copy-Item 在目标目录已存在时会把源目录再嵌一层
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    foreach ($f in @(Get-ChildItem -LiteralPath $src -File -Force)) {
        [IO.File]::Copy($f.FullName, (Join-Path $dst $f.Name), $true)
    }
    foreach ($d in @(Get-ChildItem -LiteralPath $src -Directory -Force)) {
        Copy-Tree $d.FullName (Join-Path $dst $d.Name)
    }
}

function Invoke-Sync([string[]]$dirs, [hashtable]$planResult, [string[]]$onlyTargets) {
    $plan = $planResult.Plan
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $cache = @{}
    foreach ($srcDir in $dirs) { $cache[$srcDir] = Get-SaveMap $srcDir }
    $bakPairs = @{}
    $junkMoved = @{}
    $ownBak = @{}
    $report = @()

    # ---- 阶段 0：把每个要用到的来源版本先搬到暂存区 ----
    # 源目录自己也会被 Move 成备份，若直接引用原路径，后处理的目标就会拿不到文件。
    $stage = Join-Path ([IO.Path]::GetTempPath()) ("savesync-stage-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $stagedFor = @{}   # "$dir|$obj|v$n" -> 暂存目录
    foreach ($dstDir in $plan.Keys) {
        foreach ($obj in $plan[$dstDir].Keys) {
            $f = $plan[$dstDir][$obj].From
            $info = $plan[$dstDir][$obj].Info
            if (-not $f -or -not $info) { continue }
            $key = "$f|$obj|v$($info.Version)"
            if ($stagedFor.ContainsKey($key)) { continue }
            $srcVer = Join-Path $info.ObjPath ("v" + $info.Version)
            if (-not (Test-Path -LiteralPath $srcVer)) { continue }
            $sp = Join-Path $stage ("o" + [guid]::NewGuid().ToString('N'))
            Copy-Tree $srcVer $sp
            $stagedFor[$key] = $sp
        }
    }

    try {
    foreach ($dst in $plan.Keys) {
        $leaf = Split-Path $dst -Leaf
        if ($onlyTargets -and $onlyTargets.Count -gt 0 -and ($onlyTargets -notcontains $leaf) -and ($onlyTargets -notcontains $dst)) { continue }
        $picks = $plan[$dst]
        if (-not $picks -or $picks.Count -eq 0) { continue }
        $dstSaves = Get-SavesDir $dst
        $parent = Split-Path $dstSaves -Parent      # 正常情况下就是 <game>\data\7952987A
        if (-not $parent -or $parent.TrimEnd('\') -eq $dstSaves.TrimEnd('\')) { $parent = Join-Path (Join-Path $dst 'data') '7952987A' }
        New-Item -ItemType Directory -Force -Path $parent | Out-Null

        $bak = $null
        if (Test-Path -LiteralPath $dstSaves) {
            # 同步前先把 saves 里的杂物搬出去（备份目录误入、旧版残留等），
            # 否则同一容器 ID 会出现两次，游戏从此静默拒绝保存
            $junk = Repair-SavesTree $dstSaves
            if ($junk.Count -gt 0) { $junkMoved[$dst] = $junk }
            $preBak = Join-Path $parent "saves.before-sync-$stamp"
            if (Test-Path -LiteralPath $preBak) { Remove-Item -LiteralPath $preBak -Recurse -Force }
            Move-Item -LiteralPath $dstSaves -Destination $preBak -Force
            $bakPairs[$dst] = $preBak
            $bak = $preBak
        }

        $copied = New-Object System.Collections.ArrayList
        $selfOnly = $true
        foreach ($obj in $picks.Keys) { if ($picks[$obj].From -ne $dst) { $selfOnly = $false } }

        $srcInBak = $true
        foreach ($obj in $picks.Keys) {
            $f = $picks[$obj].From
            if ($f -eq $dst) { continue }
            if (-not ($bak -and $f -and $f.StartsWith($bak, [StringComparison]::OrdinalIgnoreCase))) { $srcInBak = $false; break }
        }
        if ($srcInBak -or $selfOnly) { $bakKeep = $false } else { $bakKeep = $true }

        $layoutMid = @{}
        foreach ($srcDir in $cache.Keys) {
            foreach ($objK in $cache[$srcDir].Keys) {
                $r = $cache[$srcDir][$objK].ObjRel
                $ss = @($r -split '\\')
                $mid = ''
                if ($ss.Count -gt 1) { $mid = ($ss[0..($ss.Count - 2)] -join '\') }
                if (-not $layoutMid.ContainsKey($objK)) { $layoutMid[$objK] = $mid }
            }
        }

        if ($selfOnly -and $bak) {
            Move-Item -LiteralPath $bak -Destination $dstSaves -Force
            $bak = $null
            foreach ($obj in $picks.Keys) { $copied += "$obj v$($picks[$obj].Info.Version)" }
        } elseif ($selfOnly) {
            New-Item -ItemType Directory -Force -Path $dstSaves | Out-Null
            foreach ($obj in $picks.Keys) { $copied += "$obj v$($picks[$obj].Info.Version)" }
        } else {
            $copied = @()
            if ($env:SAVESYNC_TRACE) { [IO.File]::AppendAllText($env:SAVESYNC_TRACE, "ELSE dst=$dst dstSaves=[$dstSaves] bak=[$bak]`r`n") }
            New-Item -ItemType Directory -Force -Path $dstSaves | Out-Null
            foreach ($obj in $picks.Keys) {
                $p = $picks[$obj]
                $info = $p.Info
                $srcObjRel = $info.ObjRel
                $srcObjPath = $info.ObjPath
                $verOf = $info.Version
                $from = $p.From
                $stageKey = "$from|$obj|v$verOf"
                $verDir = $null
                if ($stagedFor.ContainsKey($stageKey)) {
                    $stUnder = Join-Path $stage $obj
                    if (-not (Test-Path -LiteralPath $stUnder)) { New-Item -ItemType Directory -Force -Path $stUnder | Out-Null }
                    $snap = Join-Path $stUnder ("$($stagedFor[$stageKey].Substring($stage.Length + 2))" + "-v$verOf")
                    if (-not (Test-Path -LiteralPath $snap)) { Copy-Tree $stagedFor[$stageKey] $snap }
                    $verDir = $snap
                } else {
                    $verDir = Join-Path $srcObjPath ("v$verOf")
                    if (-not (Test-Path -LiteralPath $verDir)) {
                        $verDir = @(Get-ChildItem -LiteralPath $srcObjPath -Directory -ErrorAction SilentlyContinue |
                            Where-Object { $_.Name -eq "v$verOf" } | Select-Object -First 1).FullName
                    }
                }
                if (-not $verDir -or -not (Test-Path -LiteralPath $verDir)) { continue }

                if ($from -eq $dst) {
                    # 来源就是自己：最高版留在原地即可，只记下来用于收尾
                    $ownBak[$obj] = @{ Src = $srcObjRel; Hit = $null; Ver = $verOf }
                    continue
                }

                # 目标落位：沿用目标原有层级；没有就按通用布局
                $dstObjDir = $null
                if ($layoutMid.ContainsKey($obj) -and $layoutMid[$obj]) {
                    $dstObjDir = Join-Path (Join-Path $dstSaves $layoutMid[$obj]) $obj
                } elseif ($layoutMid.ContainsKey($obj)) {
                    $dstObjDir = Join-Path $dstSaves $obj
                } else {
                    $dstObjDir = Join-Path $dstSaves $srcObjRel
                }
                New-Item -ItemType Directory -Force -Path $dstObjDir | Out-Null
                $dstVerDir = Join-Path $dstObjDir "v$verOf"
                if (Test-Path -LiteralPath $dstVerDir) { continue }
                Copy-Tree $verDir $dstVerDir
                $copied += "$obj v$verOf"
            }
            # 目标里本来就有、只是不需要更新的对象（含自身来源的旧版本）原样搬回来
            if ($bak) {
                foreach ($obj in $picks.Keys) {
                    $dstObjDir = $null
                    if ($layoutMid.ContainsKey($obj) -and $layoutMid[$obj]) {
                        $dstObjDir = Join-Path (Join-Path $dstSaves $layoutMid[$obj]) $obj
                    } elseif ($layoutMid.ContainsKey($obj)) {
                        $dstObjDir = Join-Path $dstSaves $obj
                    }
                    if (-not $dstObjDir) { continue }
                    if (Test-Path -LiteralPath $dstObjDir) { continue }
                    $cand = Join-Path $bak $obj
                    if (Test-Path -LiteralPath $cand) { Copy-Tree $cand $dstObjDir }
                }
                # 来源就是自己（Longest 下自己版本最高）：整棵对象目录从备份搬回来，
                # 否则目标会凭空丢掉这个对象，整份存档就废了
                foreach ($obj in @($ownBak.Keys)) {
                    $dstObjDir = $null
                    if ($layoutMid.ContainsKey($obj) -and $layoutMid[$obj]) {
                        $dstObjDir = Join-Path (Join-Path $dstSaves $layoutMid[$obj]) $obj
                    } elseif ($layoutMid.ContainsKey($obj)) {
                        $dstObjDir = Join-Path $dstSaves $obj
                    } else {
                        $dstObjDir = Join-Path $dstSaves $ownBak[$obj].Src
                    }
                    if (Test-Path -LiteralPath $dstObjDir) {
                        # 已有别的来源写入：只补缺的版本
                        Get-ChildItem -LiteralPath (Join-Path $bak $ownBak[$obj].Src) -Directory -ErrorAction SilentlyContinue |
                            ForEach-Object {
                                $t = Join-Path $dstObjDir $_.Name
                                if (-not (Test-Path -LiteralPath $t)) { Copy-Tree $_.FullName $t }
                            }
                    } else {
                        $cand = Join-Path $bak $ownBak[$obj].Src
                        if (Test-Path -LiteralPath $cand) { Copy-Tree $cand $dstObjDir }
                    }
                }
            }
        }

        if ($bak) {
            # 备份里被替换掉的对象删掉，剩下的留作回滚。
            # $bakKeep 为假（全部来源都在备份里 / 全部来自自己）时不再需要回滚点
            if (-not $bakKeep -and (Test-Path -LiteralPath $bak)) {
                Remove-Item -LiteralPath $bak -Recurse -Force
                $bak = $null
                $bakPairs.Remove($dst)
            }
        }

        $report += [pscustomobject]@{
            Dir = $dst; Name = $leaf
            BackedUpTo = $(if ($bak) { $bak } else { $null })
            Objects = $copied
        }
    }
    if ($env:SAVESYNC_TRACE) { [IO.File]::AppendAllText($env:SAVESYNC_TRACE, ("STAGE=" + $stage + " objects=" + $stagedFor.Count + "`r`n")) }
    return $report
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Restore-Backup([string]$bakDir, [string]$targetDir) {
    $dstSaves = Join-Path $targetDir $SaveRel
    if (Test-Path -LiteralPath $dstSaves) {
        Move-Item -LiteralPath $dstSaves -Destination "$dstSaves.replaced-$([datetime]::Now.ToString('HHmmss', [Globalization.CultureInfo]::InvariantCulture))" -Force
    }
    $tmp = "$dstSaves.plane-$([datetime]::Now.ToString('HHmmss', [Globalization.CultureInfo]::InvariantCulture))"
    Copy-Item -LiteralPath $bakDir -Destination $tmp -Recurse -Force
    New-Item -ItemType Directory -Force -Path (Split-Path $dstSaves -Parent) | Out-Null
    if (Test-Path -LiteralPath $dstSaves) { Remove-Item -LiteralPath $dstSaves -Recurse -Force }
    Move-Item -LiteralPath $tmp -Destination $dstSaves -Force
    return $dstSaves
}

function Format-Size([long]$b) {
    if ($b -lt 1024) { return "$b B" }
    if ($b -lt 1MB) { return ('{0:N1} KB' -f ($b / 1KB)) }
    return ('{0:N1} MB' -f ($b / 1MB))
}

function Format-Versions($map) {
    if ($map.Count -eq 0) { return '—' }
    return (($map.Keys | ForEach-Object { "$($_)=v$($map[$_].Version)" }) -join '  ')
}

# 键位 / 存档包 逻辑
# 这些 dot-source 行同时也是 build\assemble.ps1 的切分锚点（它按行替换成模块内联）。
# 不要把它们包进 if 块 —— 否则打包后整段内联内容会被包进同一个 if，
# 而 PS2EXE 宿主下 $PSScriptRoot 为空，会连模块一起跳过，运行期一调就报「未识别为 cmdlet」。
#
# 单独跑 src\SaveSync.ps1 时：$PSScriptRoot 有值，正常加载三个同级模块。
# 被 tests\SaveSync_Test.ps1 整段截取后 dot-source 时：没有 dot-source 行，
# 模块已由测试脚本自己加载，所以这里用什么值都不影响。
# ===== 内联：KeyMap.ps1 =====
# ============================================================================
#  KeyMap —— larp / LarpCity 键位表：读取、规范化、互转、迁移、导入导出
#  ---------------------------------------------------------------------------
#  两种格式：
#   · controls.ini  —— LarpCity v1.3.x 及更早（根目录）。语义动作名（move_up / jump …）
#   · bindings.ini  —— larp amd-4.6.x / NVIDIA v1.2.x（根目录）。手柄键名（MoveUp / A / RT …）
#  两者都作用于同一套「主机手柄 → 键鼠」映射，只是命名不同；下面的对照表就是桥。
# ============================================================================

$script:KeyCanonRel = $null

# 手柄键名 → 语义动作名（canonical）。用于 bindings.ini → controls.ini
$script:PadToCanon = [ordered]@{
    'MoveUp'     = 'move_up'
    'MoveDown'   = 'move_down'
    'MoveLeft'   = 'move_left'
    'MoveRight'  = 'move_right'
    'A'          = 'jump'
    'B'          = 'reload'
    'X'          = 'shoot_key'
    'Y'          = 'enter_vehicle'
    'LB'         = 'weapon_wheel'
    'RB'         = 'cover'
    'LT'         = 'aim_key'
    'RT'         = 'shoot_key'
    'LS'         = 'sprint'
    'RS'         = 'right_stick_drag'
    'Menu'       = 'menu'
    'View'       = 'view'
    'DpadUp'     = 'dpad_up'
    'DpadDown'   = 'dpad_down'
    'DpadLeft'   = 'dpad_left'
    'DpadRight'  = 'dpad_right'
}

# 语义动作名 → 手柄键名。用于 controls.ini → bindings.ini
$script:CanonToPad = [ordered]@{
    'move_up'           = 'MoveUp'
    'move_down'         = 'MoveDown'
    'move_left'         = 'MoveLeft'
    'move_right'        = 'MoveRight'
    'jump'              = 'A'
    'sprint'            = 'LS'
    'crouch'            = 'LS'
    'reload'            = 'B'
    'cancel'            = 'B'
    'interact'          = 'Y'
    'enter_vehicle'     = 'Y'
    'weapon_wheel'      = 'LB'
    'cover'             = 'RB'
    'aim_key'           = 'LT'
    'shoot_key'         = 'RT'
    'menu'              = 'Menu'
    'view'              = 'View'
    'dpad_up'           = 'DpadUp'
    'dpad_down'         = 'DpadDown'
    'dpad_left'         = 'DpadLeft'
    'dpad_right'        = 'DpadRight'
    'right_stick_drag'  = 'RS'
    'left_stick_drag'   = 'RS'
    'right_stick_mouse' = 'RS'
}

# 某款游戏可能把同一个语义动作拆成两条 bindings（如 shoot 同时占 RT）。
# 迁移时按顺序让「先出现的」占位，后面的不覆盖已有键。
$script:CanonPriority = @(
    'move_up','move_down','move_left','move_right',
    'jump','sprint','reload','enter_vehicle','weapon_wheel','cover',
    'aim_key','shoot_key','menu','view',
    'dpad_up','dpad_down','dpad_left','dpad_right',
    'right_stick_drag'
)

# 显示用中文名
$script:CanonLabel = @{
    move_up='前进'; move_down='后退'; move_left='左移'; move_right='右移'
    jump='跳跃/攀爬'; sprint='奔跑'; reload='换弹'; cancel='取消'
    enter_vehicle='上车/互动'; interact='互动'; weapon_wheel='武器轮盘'
    cover='找掩护'; aim_key='瞄准'; shoot_key='开枪/油门'; menu='暂停/菜单'
    view='视角切换'; dpad_up='方向键上'; dpad_down='方向键下'
    dpad_left='方向键左'; dpad_right='方向键右'; right_stick_drag='环顾四周'
    left_stick_drag='拖动摇杆'; right_stick_mouse='鼠标转视角'
    confirm='确认'; crouch='蹲下'; look_behind='向后看'; handbrake='手刹'
    horn='喇叭'; radio_wheel='电台'; headlights='车灯'; pause='暂停键'
    sensitivity='灵敏度'; invert_y='Y轴反转'; wheel_invert='滚轮反向'
    vehicle_auto_center='载具镜头自动回中'; keyboard_driving='键盘驾驶'
    profile='控制方案'
}

function Get-KeyLabel([string]$canon) {
    if ($script:CanonLabel.ContainsKey($canon)) { return $script:CanonLabel[$canon] }
    return $canon
}

# ---------------------------------------------------------------------------
#  键名规范化：把各种写法收成显示用的统一形式
# ---------------------------------------------------------------------------
function Normalize-KeyName([string]$k) {
    $k = ($k -replace '\s', '').Trim()
    if (-not $k) { return '' }
    $up = $k.ToUpperInvariant()
    $map = @{
        'SPACE'='Space'; 'ENTER'='Enter'; 'RETURN'='Enter'; 'ESC'='Esc'; 'ESCAPE'='Esc'
        'TAB'='Tab'; 'SHIFT'='Shift'; 'CTRL'='Ctrl'; 'CONTROL'='Ctrl'; 'ALT'='Alt'
        'BACKSPACE'='Backspace'; 'BACK'='Backspace'; 'CAPSLOCK'='CapsLock'
        'UP'='Up'; 'DOWN'='Down'; 'LEFT'='Left'; 'RIGHT'='Right'
        'DEL'='Delete'; 'DELETE'='Delete'; 'INSERT'='Insert'; 'HOME'='Home'
        'END'='End'; 'PAGEUP'='PageUp'; 'PAGEDOWN'='PageDown'
        'MOUSE1'='Mouse1'; 'LMB'='Mouse1'; 'MOUSE2'='Mouse2'; 'RMB'='Mouse2'
        'MOUSE3'='Mouse3'; 'MOUSE4'='Mouse4'; 'MOUSE5'='Mouse5'
        'NUMADD'='Num+'; 'NUMSUBTRACT'='Num-'; 'NUM0'='Num0'; 'NUM1'='Num1'
        'NUM2'='Num2'; 'NUM3'='Num3'; 'NUM4'='Num4'; 'NUM5'='Num5'
        'NUM6'='Num6'; 'NUM7'='Num7'; 'NUM8'='Num8'; 'NUM9'='Num9'
    }
    if ($map.ContainsKey($up)) { return $map[$up] }
    if ($up -match '^F([1-9]|1[0-2])$') { return $up }
    if ($up -eq 'NONE' -or $up -eq '') { return '' }
    # 单字母 / 单数字 / 其它符号保持大写单字符
    return $up
}

function Split-KeyList([string]$v) {
    if (-not $v) { return @() }
    $out = @()
    foreach ($piece in ($v -split ',')) {
        $n = Normalize-KeyName $piece
        if ($n -and ($out -notcontains $n)) { $out += $n }
    }
    return @($out)
}

# ---------------------------------------------------------------------------
#  读文件：返回 { Format; Path; Entries(ordered canon->keys[]); Raw(原始行) }
# ---------------------------------------------------------------------------
function Read-KeyFile([string]$path) {
    $res = [pscustomobject]@{ Format = ''; Path = $path; Entries = [ordered]@{}; Lines = @(); Extra = [ordered]@{} }
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    $lines = @(Get-Content -LiteralPath $path -Encoding UTF8)
    $res.Lines = $lines
    $isBindings = ($path -like '*bindings.ini') -or ($lines -match '^\s*MoveUp\s*=')
    $res.Format = $(if ($isBindings) { 'bindings' } else { 'controls' })
    foreach ($line in $lines) {
        if ($line -match '^\s*[;#]') { continue }
        if ($line -notmatch '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') { continue }
        $name = $matches[1]; $val = $matches[2].Trim()
        $keys = Split-KeyList ($val -replace ';.*$', '')
        if ($isBindings) {
            if ($script:PadToCanon.Contains($name)) {
                $canon = $script:PadToCanon[$name]
                # RT/LT 与 X/A 撞车时保留先到的
                if (-not $res.Entries.Contains($canon) -or $res.Entries[$canon].Count -eq 0) { $res.Entries[$canon] = @($keys) }
            }
        } else {
            if ($name -in @('sensitivity','invert_y','wheel_invert','vehicle_auto_center','keyboard_driving','profile','walk_scale','ads_sensitivity','stick_drag_range','flight_mouse','lmb_melee','flight_throttle_up','flight_throttle_down','flight_yaw_left','flight_yaw_right','flight_pitch_down','flight_pitch_up','flight_roll_left','flight_roll_right','flight_fire','flight_gear')) {
                $res.Extra[$name] = $val
            } else {
                $res.Entries[$name] = @($keys)
            }
        }
    }
    return $res
}

# 在一个 larp 目录里找键位文件（根目录优先）
function Find-KeyFile([string]$dir) {
    foreach ($n in @('controls.ini', 'bindings.ini')) {
        $p = Join-Path $dir $n
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}
function Find-KeyFileType([string]$dir, [string]$kind) {
    $p = Join-Path $dir $(if ($kind -eq 'bindings') { 'bindings.ini' } else { 'controls.ini' })
    if (Test-Path -LiteralPath $p) { return $p }
    return $null
}

# 该目录「本应」是哪一种键位格式（按构建决定，找不到就按已有文件推断）
function Get-KeyFormatFor([string]$dir) {
    $p = Find-KeyFile $dir
    if ($p) { return $(if ($p -like '*bindings.ini') { 'bindings' } else { 'controls' }) }
    $build = ''
    foreach ($n in @('BUILD.txt', 'README.txt', 'version.txt')) {
        $b = Join-Path $dir $n
        if (-not (Test-Path -LiteralPath $b)) { continue }
        foreach ($line in (Get-Content -LiteralPath $b -TotalCount 6 -ErrorAction SilentlyContinue)) {
            if ($line -match 'LarpCity\s+v?(\d+\.\d+[\.\w-]*)')        { $build = $matches[1]; break }
            if ($line -match 'tag\s+([\w\.\-]+)')                       { $build = $matches[1]; break }
            if ($line -match '(?:larp|LARP)[-_ ]?v?(\d+\.\d+[\.\w-]*)') { $build = $matches[1]; break }
        }
        if ($build) { break }
    }
    if ($build -match '^\d+\.\d+' -and [version]($build -replace '[^0-9.].*$','') -ge [version]'1.3') { return 'controls' }
    if (Test-Path -LiteralPath (Join-Path $dir 'controls.example.ini')) { return 'controls' }
    return 'bindings'
}

# ---------------------------------------------------------------------------
#  写文件：entries(ordered canon->keys[]) → 目标格式文本
#  保留原文件的注释与顺序，只改值；目标文件没有的键追加到末尾
# ---------------------------------------------------------------------------
function New-KeyFileContent([string]$format, $entries, $lines, $extra) {
    $isBindings = ($format -eq 'bindings')
    $nl = "`r`n"
    $used = @{}
    $out = [System.Collections.Generic.List[string]]::new()

    if ($isBindings) {
        $hdr = @'
# Keys for mouse and keyboard as in Darner (darner_mouse = on in options.ini).
# One line per pad control: control = key, key, ...  (# starts a comment)
# Keys: letters and digits, Space, Enter, Esc, Tab, Shift, Ctrl, Alt, Backspace,
# Up, Down, Left, Right, Mouse1 (left), Mouse2 (right), Mouse3 (middle), Mouse4, Mouse5.
# Read at the start: a change takes effect at the next start.
'@
    } else {
        $hdr = @'
; Optional custom Mouse & Keyboard configuration for LarpCity (larp.exe)
; Copy this file into your main Larp\ folder (next to options.ini) and rename it to:
;   controls.ini
'@
    }
    $defaultHeader = @($hdr -split "`r?`n")

    foreach ($l in $defaultHeader) { $out.Add($l) }

    if ($lines -and $lines.Count) {
        $out.Clear()
        foreach ($line in $lines) {
            if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
                $name = $matches[1]
                $canon = if ($isBindings) { if ($script:PadToCanon.Contains($name)) { $script:PadToCanon[$name] } else { $null } } else { $name }
                if ($canon -and $entries.Contains($canon) -and -not $used.ContainsKey($canon)) {
                    $used[$canon] = $true
                    $val = @($entries[$canon]) -join ', '
                    if (-not $val) { $val = $(if ($isBindings) { '' } else { 'none' }) }
                    $out.Add("$name = $val")
                } elseif (-not $isBindings -and $extra -and $extra.Contains($name)) {
                    $out.Add("$name = $($extra[$name])")
                } else {
                    $out.Add($line)
                }
            } else {
                $out.Add($line)
            }
        }
    }

    # 追加目标格式里还没有的动作
    $tail = @()
    $seenPad = @{}
    foreach ($pname in @($out | Where-Object { $_ -match '^\s*([A-Za-z][A-Za-z0-9_]*)\s*=' } | ForEach-Object { ($_ -split '=')[0].Trim() })) { $seenPad[$pname] = $true }
    foreach ($canon in $entries.Keys) {
        if ($used.ContainsKey($canon)) { continue }
        if ($isBindings) {
            if (-not $script:CanonToPad.Contains($canon)) { continue }
            $pname = $script:CanonToPad[$canon]
            if ($seenPad.ContainsKey($pname)) { continue }
            $seenPad[$pname] = $true
            $tail += ("{0} = {1}" -f $pname, ((@($entries[$canon])) -join ', '))
        } else {
            $tail += ("{0} = {1}" -f $canon, $(if (@($entries[$canon]).Count) { (@($entries[$canon])) -join ', ' } else { 'none' }))
        }
    }
    if ($tail.Count) {
        if ($out.Count -and $out[$out.Count - 1].Trim()) { $out.Add('') }
        $out.Add($(if ($isBindings) { '# --- added by SaveSync ---' } else { '; --- added by SaveSync ---' }))
        foreach ($t in $tail) { $out.Add($t) }
    }
    # controls.ini 必须保留 profile / 鼠标参数
    if (-not $isBindings) {
        foreach ($need in @('profile')) {
            if (-not ($out | Where-Object { $_ -match "^\s*$need\s*=" })) { $out.Insert(0, "$need = classic") }
        }
    }
    return (($out -join $nl) + $nl)
}

function Write-KeyFile([string]$path, [string]$format, $entries, $lines, $extra) {
    $txt = New-KeyFileContent $format $entries $lines $extra
    $enc = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($path, $txt, $enc)
    return $path
}

# ---------------------------------------------------------------------------
#  导出 / 导入（.gtakeys JSON）
# ---------------------------------------------------------------------------
function Export-KeySet([string[]]$dirs, [string]$outPath, [string]$label) {
    $pack = [ordered]@{
        tool = 'SaveSync'; kind = 'gtakeys'; version = 1
        exportedAt = (Get-Date).ToString('s', [Globalization.CultureInfo]::InvariantCulture)
        label = $label
        sources = @()
    }
    foreach ($d in $dirs) {
        $p = Find-KeyFile $d
        if (-not $p) { continue }
        $kf = Read-KeyFile $p
        $pack.sources += [ordered]@{
            dir = (Split-Path $d -Leaf)
            format = $kf.Format
            file = (Split-Path $p -Leaf)
            entries = $kf.Entries
            extra = $kf.Extra
        }
    }
    if ($pack.sources.Count -eq 0) { throw '没有找到任何 controls.ini / bindings.ini' }
    $json = $pack | ConvertTo-Json -Depth 8
    $enc = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($outPath, $json, $enc)
    return $pack
}

function Import-KeySet([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { throw "文件不存在：$path" }
    $obj = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($obj.kind -ne 'gtakeys' -and -not $obj.sources) { throw '这不是 SaveSync 导出的键位包（缺少 sources）' }
    return $obj
}

# 把一份键位条目迁移/写入到目标目录；返回变更明细
function Apply-KeySet([string]$dstDir, $entries, $extra) {
    $fmt = Get-KeyFormatFor $dstDir
    $p = Find-KeyFileType $dstDir $fmt
    $lines = @(); $oldEntries = [ordered]@{}
    if ($p) {
        $old = Read-KeyFile $p
        $lines = $old.Lines
        $oldEntries = $old.Entries
        $backup = "$p.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item -LiteralPath $p -Destination $backup -Force
    } else {
        $p = Join-Path $dstDir $(if ($fmt -eq 'bindings') { 'bindings.ini' } else { 'controls.ini' })
        $backup = $null
        $extra = $extra
    }
    # 合并：只在目标为空的键上写入来源值；来源没有的键保留目标原值
    $merged = [ordered]@{}
    foreach ($k in $entries.Keys) { $merged[$k] = @($entries[$k]) }
    foreach ($k in $oldEntries.Keys) { if (-not $merged.Contains($k)) { $merged[$k] = @($oldEntries[$k]) } }
    Write-KeyFile $p $fmt $merged $lines $extra
    $diffs = @()
    foreach ($k in $merged.Keys) {
        $a = @(); $b = @()
        if ($oldEntries.Contains($k)) { $a = @($oldEntries[$k]) }
        $b = @($merged[$k])
        if (($a -join ',') -ne ($b -join ',')) {
            $diffs += [pscustomobject]@{ Action = $k; From = $(if ($a.Count) { $a -join ', ' } else { '(无)' }); To = $(if ($b.Count) { $b -join ', ' } else { '(无)' }); Label = (Get-KeyLabel $k) }
        }
    }
    return [pscustomobject]@{ Path = $p; Format = $fmt; Backup = $backup; Diffs = $diffs }
}

# 目录间直接迁移：source 目录的键位 → 目标目录
function Migrate-Keys([string]$srcDir, [string]$dstDir) {
    $sp = Find-KeyFile $srcDir
    if (-not $sp) { throw "$(Split-Path $srcDir -Leaf) 里没有 controls.ini / bindings.ini" }
    $kf = Read-KeyFile $sp
    return Apply-KeySet $dstDir $kf.Entries $kf.Extra
}
# ===== 内联结束：KeyMap.ps1 =====
# ===== 内联：SavePack.ps1 =====
# ============================================================================
#  SavePack —— 存档导入 / 导出（.gtasaves，本质是 zip）
#  ---------------------------------------------------------------------------
#  导出的包只含 data\7952987A\saves 下的内容 + 一份 manifest.json，
#  不碰 options.ini / settings.ini / bindings.ini / bin。
#  导入时按对象目录落位，导入前把目标现存存档整体备份成 saves.before-import-<时间戳>。
# ============================================================================

function Get-SaveMapForSaves([string]$savesDir) {
    # saves 的父是 7952987A，再往上是 data，再往上是游戏目录
    $gameDir = Split-Path (Split-Path (Split-Path $savesDir -Parent) -Parent) -Parent
    $map = Get-SaveMap $gameDir
    return $map
}

function Get-ZipAssembly {
    try { Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop } catch { }
    try { Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop } catch { }
}

function Export-SavePack([string]$savesDir, [string]$outPath, [string]$label) {
    Get-ZipAssembly
    if (-not (Test-Path -LiteralPath $savesDir)) { throw "没有存档目录：$savesDir" }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gtasaves-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    try {
        $map = Get-SaveMapForSaves $savesDir
        $meta = [ordered]@{
            tool = 'SaveSync'; kind = 'gtasaves'; version = 1
            exportedAt = (Get-Date).ToString('s', [Globalization.CultureInfo]::InvariantCulture)
            label = $label
            source = (Split-Path $savesDir -Leaf)
            objects = @()
        }
        foreach ($k in $map.Keys) {
            $meta.objects += [ordered]@{
                name = $k; version = $map[$k].Version; bytes = $map[$k].Bytes
                wrote = $(if ($map[$k].Wrote) { $map[$k].Wrote.ToString('s', [Globalization.CultureInfo]::InvariantCulture) } else { '' })
                rel = $map[$k].ObjRel
            }
        }
        $enc = New-Object System.Text.UTF8Encoding($false)
        [IO.File]::WriteAllText((Join-Path $tmp 'manifest.json'), ($meta | ConvertTo-Json -Depth 6), $enc)
        # 复制存档树到 payload
        $payload = Join-Path $tmp 'saves'
        Copy-Tree $savesDir $payload
        if (Test-Path -LiteralPath $outPath) { [IO.File]::Delete($outPath) }
        [IO.Compression.ZipFile]::CreateFromDirectory($tmp, $outPath, [IO.Compression.CompressionLevel]::Optimal, $false)
        return [pscustomobject]@{ Path = $outPath; Bytes = (Get-Item -LiteralPath $outPath).Length; Objects = $map.Count; Meta = $meta }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Read-SavePack([string]$path) {
    Get-ZipAssembly
    if (-not (Test-Path -LiteralPath $path)) { throw "文件不存在：$path" }
    $zip = [IO.Compression.ZipFile]::OpenRead($path)
    try {
        $e = $zip.Entries | Where-Object { $_.FullName -eq 'manifest.json' } | Select-Object -First 1
        if (-not $e) { throw '这个包里没有 manifest.json，不是 SaveSync 导出的存档包' }
        $sr = New-Object IO.StreamReader($e.Open())
        $txt = $sr.ReadToEnd(); $sr.Close()
        $meta = $txt | ConvertFrom-Json
        if ($meta.kind -ne 'gtasaves') { throw "包类型不对：$($meta.kind)" }
        $meta | Add-Member -NotePropertyName FilePath -NotePropertyValue $path -Force
        return $meta
    } finally { $zip.Dispose() }
}

# ---------------------------------------------------------------------------
#  版本号重排：游戏要求同一对象目录下的 vN 单调且唯一。
#  导入包里的版本号往往远低于目标（4.6.1 的 SARC0015 才到 v2，1.3.0 已到 v101），
#  直接把 v2 塞进去会让 xgamesave 提交阶段判定"没有完整提交的存档版本"而静默失败。
#  做法：整对象替换——旧版全部归档，包里每个对象重编号到 目标最高版本+1 起。
# ---------------------------------------------------------------------------
function Get-MaxVersionOfObject([string]$objDir) {
    if (-not (Test-Path -LiteralPath $objDir)) { return 0 }
    $mx = 0
    foreach ($d in (Get-ChildItem -LiteralPath $objDir -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^v(\d+)$') { $n = [int]$Matches[1]; if ($n -gt $mx) { $mx = $n } }
    }
    return $mx
}

# 找出 payload（解压后的 saves）里所有 <容器>\<guid>\<Object~hash>\vN 三元组
function Get-PackObjectNodes([string]$savesRoot) {
    $out = @()
    if (-not (Test-Path -LiteralPath $savesRoot)) { return @() }
    foreach ($vd in (Get-ChildItem -LiteralPath $savesRoot -Recurse -Directory -ErrorAction SilentlyContinue)) {
        if ($vd.Name -notmatch '^v(\d+)$') { continue }
        $objDir = $vd.Parent
        if (-not $objDir -or $objDir.Name -notlike '*~*') { continue }
        $guidDir = $objDir.Parent
        $contDir = $guidDir.Parent
        $relMid = $objDir.FullName.Substring($savesRoot.TrimEnd('\').Length).TrimStart('\')
        $relMid = Split-Path $relMid -Parent   # 去掉 "对象名\vN" 里的 vN，再取父 = 容器\guid
        $out += [pscustomobject]@{
            SavesRoot = $savesRoot.TrimEnd('\')
            ObjName = $objDir.Name
            Version = [int]$Matches[1]
            VDir = $vd.FullName
            ObjRelMid = $relMid
        }
    }
    return $out
}

function Import-SavePack([string]$path, [string]$dstDir) {
    Get-ZipAssembly
    $meta = Read-SavePack $path
    $savesDst = Get-SavesDir $dstDir
    $parent = Split-Path $savesDst -Parent      # 正常情况下就是 <game>\data\7952987A
    if (-not $parent -or $parent.TrimEnd('\') -eq $savesDst.TrimEnd('\')) { $parent = Join-Path (Join-Path $dstDir 'data') '7952987A' }
    New-Item -ItemType Directory -Force -Path $parent | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $bak = $null

    # 1) 整份备份放在 7952987A 下，绝不能放进 saves 里（否则同一容器 ID 出现两次，
    #    游戏会判定存档容器损坏并且从此拒绝保存）
    if (Test-Path -LiteralPath $savesDst) {
        $bak = Join-Path $parent ("saves.before-import-$stamp")
        if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Recurse -Force }
        Move-Item -LiteralPath $savesDst -Destination $bak -Force
    }

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gtasaves-in-' + [guid]::NewGuid().ToString('N'))
    $report = @()
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($path, $tmp)
        $payload = Join-Path $tmp 'saves'
        if (-not (Test-Path -LiteralPath $payload)) { throw '包里缺 saves 目录' }

        # 2) 清掉 payload 里混进来的备份目录，只保留 <容器>\<guid>\<对象> 结构
        foreach ($junk in (Get-ChildItem -LiteralPath $payload -Force -Directory -ErrorAction SilentlyContinue)) {
            if ($junk.Name -like '.before-*' -or $junk.Name -like 'saves.before-*' -or $junk.Name -like 'saves.replaced-*') {
                Remove-Item -LiteralPath $junk.FullName -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        New-Item -ItemType Directory -Force -Path $savesDst | Out-Null

        # 3) 逐对象落位 + 版本号接续
        $nodes = Get-PackObjectNodes $payload
        foreach ($node in $nodes) {
            $dstObj = Join-Path (Join-Path $savesDst $node.ObjRelMid) $node.ObjName
            $base = Get-MaxVersionOfObject $dstObj
            $newVer = $base + 1
            $dstVDir = Join-Path $dstObj ("v$newVer")
            New-Item -ItemType Directory -Force -Path $dstVDir | Out-Null
            Copy-Tree $node.VDir $dstVDir
            $report += [pscustomobject]@{
                Object = $node.ObjName; From = "v$($node.Version)"; To = "v$newVer"
            }
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }

    $got = Get-SaveMap $dstDir
    return [pscustomobject]@{
        Dir = $dstDir; Name = (Split-Path $dstDir -Leaf); Backup = $bak
        Objects = @($got.Keys | ForEach-Object { "$($_)=v$($got[$_].Version)" })
        Remap = $report
        Meta = $meta
    }
}

# ============================================================================
#  存档体检 / 修复
#  ---------------------------------------------------------------------------
#  症状：导入过存档的那个游戏目录，进游戏后「保存游戏」不再生效（不报错、不写盘，
#  play.log 里也一个字都没有）。原因是 larp 的 xgamesave 模拟层每写一次存档都要
#  先做提交检查（"no complete committed save version"），只要存档树里有一处不合规，
#  它就整份拒绝写入 —— 而且从头到尾不吭声。会触发拒绝的情况：
#    1) 同一个对象目录下残留两个 vN（游戏只认唯一的最高版，其余视为半个提交）
#    2) saves 里混进了备份目录（saves.before-*），同一容器 ID 被枚举两次
#    3) vN 里缺 manifest / 1 / 0
#    4) vN\1 里的「文件长度」「时间戳」与 vN\0 里的 ASAV 头对不上（复制时漏改）
#    5) 目录名不是 <16位容器ID>\<guid>\<对象~hash>\vN 的标准形状
#  本函数只清理、只增补，不删任何 0 数据体；动过的每一个文件都先备份。
# ---------------------------------------------------------------------------

function Get-SaveHealth([string]$dir) {
    $saves = Get-SavesDir $dir
    $issues = New-Object System.Collections.ArrayList
    $info = [ordered]@{
        Dir = $dir; Name = (Split-Path $dir -Leaf); Saves = $saves
        Exists = (Test-Path -LiteralPath $saves); Build = (Get-BuildName $dir)
        Containers = 0; Versions = 0; MaxVersion = 0; Bytes = 0
        Stray = 0; Junk = @(); Multi = @(); Broken = @(); Mismatch = @()
    }
    if (-not $info.Exists) {
        [void]$issues.Add('这个目录下没有存档（data\7952987A\saves 不存在）')
        $info.Issues = @($issues)
        return $info
    }

    # --- 1) saves 顶层：只允许 <16位容器ID> 目录 ---
    foreach ($d in @(Get-ChildItem -LiteralPath $saves -Force -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^[0-9A-Fa-f]{16}$') { $info.Containers++; continue }
        $info.Stray++
        $info.Junk += $d.Name
        [void]$issues.Add("saves 里混着非容器目录「$($d.Name)」—— 同一容器 ID 会被枚举两次，游戏从此拒绝保存")
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $saves -Force -File -ErrorAction SilentlyContinue)) {
        $info.Stray++
        $info.Junk += $f.Name
        [void]$issues.Add("saves 里混着文件「$($f.Name)」")
    }
    if ($info.Containers -eq 0) {
        [void]$issues.Add('saves 里没有任何容器目录（0009000000000001）')
        $info.Issues = @($issues)
        return $info
    }

    # --- 2) 逐对象检查 ---
    $seenObj = @{}
    foreach ($objDir in @(Get-ChildItem -LiteralPath $saves -Recurse -Directory -ErrorAction SilentlyContinue)) {
        $rel = $objDir.FullName.Substring($saves.TrimEnd('\').Length).TrimStart('\')
        if ($rel -match '(^|\\)saves\.(before|replaced|junk|broken)') { continue }
        if ($objDir.Name -notlike '*~*') { continue }
        $vers = @(Get-ChildItem -LiteralPath $objDir.FullName -Directory -ErrorAction SilentlyContinue |
                  Where-Object { $_.Name -match '^v(\d+)$' })
        $seenObj[$objDir.FullName] = $true
        if ($vers.Count -eq 0) {
            $info.Broken += $rel
            [void]$issues.Add("「$($objDir.Name)」下一个 vN 都没有")
            continue
        }
        if ($vers.Count -gt 1) {
            $names = ($vers | Sort-Object { [int]$_.Name.Substring(1) } | ForEach-Object { $_.Name }) -join ', '
            $info.Multi += "$($objDir.Name)（$names）"
            [void]$issues.Add("「$($objDir.Name)」同时存在 $($vers.Count) 个版本（$names）—— 游戏会当成没有完整的提交版本")
        }
        foreach ($v in $vers) {
            $info.Versions++
            $n = [int]$v.Name.Substring(1)
            if ($n -gt $info.MaxVersion) { $info.MaxVersion = $n }
            $blob = Join-Path $v.FullName '0'
            $idx = Join-Path $v.FullName '1'
            $man = Join-Path $v.FullName 'manifest'
            foreach ($need in @($blob, $idx, $man)) {
                if (-not (Test-Path -LiteralPath $need)) {
                    $info.Broken += "$rel\$($v.Name)"
                    [void]$issues.Add("「$($objDir.Name)\$($v.Name)」缺 $(Split-Path $need -Leaf)")
                }
            }
            if (-not (Test-Path -LiteralPath $blob)) { continue }
            $fb = Get-Item -LiteralPath $blob
            $info.Bytes += $fb.Length
            # ASAV 头自检：magic / 版本 / 长度
            $buf = New-Object byte[] 0x24
            $fs = [IO.File]::Open($blob, 'Open', 'Read', 'ReadWrite')
            try { [void]$fs.Read($buf, 0, 0x24) } finally { $fs.Close() }
            $magic = [Text.Encoding]::ASCII.GetString($buf, 0, 4)
            $hdrLen = [BitConverter]::ToUInt32($buf, 0x1C)
            if ($magic -ne 'ASAV') {
                $info.Broken += "$rel\$($v.Name)"
                [void]$issues.Add("「$($objDir.Name)\$($v.Name)\0」不是 ASAV 存档（magic=$magic）")
            } elseif ($hdrLen -ne $fb.Length) {
                # +0x1C 只有 Player(type=3)/Settings(type=2) 才是「文件长度」；
                # SARC(type=1) 那里是压缩流末端偏移（恒比文件大 730 KB 左右），不是损坏。
                $typ = [BitConverter]::ToUInt32($buf, 0x08)
                if ($typ -ne 1) {
                    $info.Mismatch += "$($objDir.Name)\$($v.Name) 头声明 $hdrLen / 实际 $($fb.Length)"
                    [void]$issues.Add("「$($objDir.Name)\$($v.Name)\0」头里的长度 $hdrLen 与文件实际 $($fb.Length) 不符")
                }
            }
            # vN\1 的长度与时间戳必须与 vN\0 一致
            if (Test-Path -LiteralPath $idx) {
                $ib = [IO.File]::ReadAllBytes($idx)
                if ($ib.Length -ge 0x24) {
                    $iLen = [BitConverter]::ToUInt32($ib, 0x04)
                    $iTs = [BitConverter]::ToUInt32($ib, 0x10)
                    $hTs = [BitConverter]::ToUInt32($buf, 0x20)
                    if ($iLen -ne $fb.Length) {
                        $info.Mismatch += "$($objDir.Name)\$($v.Name) 索引长度 $iLen / 实际 $($fb.Length)"
                        [void]$issues.Add("「$($objDir.Name)\$($v.Name)\1」记的长度 $iLen 与 0 文件 $($fb.Length) 不符")
                    }
                    if ($iTs -ne $hTs -and $hTs -ne 0) {
                        $info.Mismatch += "$($objDir.Name)\$($v.Name) 索引时间 $iTs / 头时间 $hTs"
                        [void]$issues.Add("「$($objDir.Name)\$($v.Name)\1」记的时间戳与 0 头里的不一致")
                    }
                }
            }
        }
    }
    if ($seenObj.Count -eq 0) {
        [void]$issues.Add('saves 里一个 <对象~hash> 目录都没找到')
    }
    $info.Issues = @($issues)
    return $info
}

function Repair-SaveBox([string]$dir) {
    # 返回 Backup / Actions / Before / After
    $before = Get-SaveHealth $dir
    if (-not $before.Exists) { throw "这个目录下没有存档：$((Split-Path $dir -Leaf))" }
    $actions = New-Object System.Collections.ArrayList
    $saves = $before.Saves
    $parent = Split-Path $saves -Parent
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

    # 整份存档先留底（放在 7952987A 下，绝不放进 saves 内部）；结构已干净时不留底
    $bak = $null
    if ($before.Issues.Count -gt 0) {
        $bak = Join-Path $parent "saves.before-repair-$stamp"
        $n = 1
        while (Test-Path -LiteralPath $bak) { $bak = Join-Path $parent "saves.before-repair-$stamp-$n"; $n++ }
        Copy-Tree $saves $bak
        [void]$actions.Add("整份存档留底 → $(Split-Path $bak -Leaf)")
    }

    # --- 1) 搬走 saves 里的杂物 ---
    foreach ($nm in $before.Junk) {
        $src = Join-Path $saves $nm
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $parent ("saves.junk-$stamp-" + $nm)
        $k = 1
        while (Test-Path -LiteralPath $dst) { $dst = Join-Path $parent ("saves.junk-$stamp-$k-" + $nm); $k++ }
        Move-Item -LiteralPath $src -Destination $dst -Force
        [void]$actions.Add("搬出杂物 → $(Split-Path $dst -Leaf)")
    }

    # --- 2) 同一对象只留最高版 ---
    foreach ($objDir in @(Get-ChildItem -LiteralPath $saves -Recurse -Directory -ErrorAction SilentlyContinue)) {
        $rel = $objDir.FullName.Substring($saves.TrimEnd('\').Length).TrimStart('\')
        if ($rel -match '(^|\\)saves\.(before|replaced|junk|broken)') { continue }
        if ($objDir.Name -notlike '*~*') { continue }
        $vers = @(Get-ChildItem -LiteralPath $objDir.FullName -Directory -ErrorAction SilentlyContinue |
                  Where-Object { $_.Name -match '^v(\d+)$' } | Sort-Object { [int]$_.Name.Substring(1) } -Descending)
        if ($vers.Count -le 1) { continue }
        $keep = $vers[0]
        foreach ($v in $vers[1..($vers.Count - 1)]) {
            $dst = Join-Path $parent ("saves.stale-$stamp-" + $objDir.Name + '-' + $v.Name)
            $k = 1
            while (Test-Path -LiteralPath $dst) { $dst = Join-Path $parent ("saves.stale-$stamp-$k-" + $objDir.Name + '-' + $v.Name); $k++ }
            Move-Item -LiteralPath $v.FullName -Destination $dst -Force
            [void]$actions.Add("$($objDir.Name)：旧版 $($v.Name) 移到 $(Split-Path $dst -Leaf)，只留 $($keep.Name)")
        }
    }

    # --- 3) 补缺 + 修正 vN\1 里的长度与时间戳 ---
    foreach ($objDir in @(Get-ChildItem -LiteralPath $saves -Recurse -Directory -ErrorAction SilentlyContinue)) {
        $obj = $objDir.Name
        if ($obj -notlike '*~*') { continue }
        $vers = @(Get-ChildItem -LiteralPath $objDir.FullName -Directory -ErrorAction SilentlyContinue |
                  Where-Object { $_.Name -match '^v(\d+)$' })
        foreach ($v in $vers) {
            $blob = Join-Path $v.FullName '0'
            if (-not (Test-Path -LiteralPath $blob)) { continue }
            $fb = Get-Item -LiteralPath $blob
            $buf = New-Object byte[] 0x24
            $fs = [IO.File]::Open($blob, 'Open', 'Read', 'ReadWrite')
            try { [void]$fs.Read($buf, 0, 0x24) } finally { $fs.Close() }
            $hTs = [BitConverter]::ToUInt32($buf, 0x20)
            if ($hTs -eq 0) { $hTs = [int][DateTimeOffset]::new($fb.LastWriteTime).ToUnixTimeSeconds() }
            $hLen = [BitConverter]::ToUInt32($buf, 0x1C)
            $hTyp = [BitConverter]::ToUInt32($buf, 0x08)

            # manifest：按 名字/名字/Save Game Data/Save Game Header 重建
            $man = Join-Path $v.FullName 'manifest'
            if (-not (Test-Path -LiteralPath $man)) {
                $name = ($obj -split '~')[0]
                $ms = New-Object System.IO.MemoryStream
                foreach ($s in @($name, $name, 'Save Game Data', 'Save Game Header')) {
                    $bs = [Text.Encoding]::ASCII.GetBytes($s)
                    $ms.Write([BitConverter]::GetBytes([uint32]$bs.Length), 0, 4)
                    $ms.Write($bs, 0, $bs.Length)
                }
                [IO.File]::WriteAllBytes($man, $ms.ToArray())
                $ms.Dispose()
                [void]$actions.Add("$obj\$($v.Name)：补回 manifest")
            }

            # 1：长度 / 时间戳对齐；其余字节保持，缺了就按 0 造
            $idx = Join-Path $v.FullName '1'
            $ib = $null
            if (Test-Path -LiteralPath $idx) { $ib = [IO.File]::ReadAllBytes($idx) } else { $ib = New-Object byte[] 0x128 }
            if ($ib.Length -lt 0x128) {
                $nb = New-Object byte[] 0x128
                [Array]::Copy($ib, $nb, $ib.Length)
                $ib = $nb
            }
            $changed = $false
            if ([BitConverter]::ToUInt32($ib, 0x04) -ne $fb.Length) {
                [Array]::Copy([BitConverter]::GetBytes([uint32]$fb.Length), 0, $ib, 0x04, 4); $changed = $true
            }
            if ([BitConverter]::ToUInt32($ib, 0x10) -ne $hTs) {
                [Array]::Copy([BitConverter]::GetBytes([uint32]$hTs), 0, $ib, 0x10, 4); $changed = $true
            }
            if ($changed -or -not (Test-Path -LiteralPath $idx)) {
                [IO.File]::WriteAllBytes($idx, $ib)
                [void]$actions.Add("$obj\$($v.Name)：1 文件按 0 的头对齐（长度 $($fb.Length)，时间 $hTs）")
            }

            if ($hTyp -eq 1) {
                # SARC：+0x1C 是压缩流末端，不能当长度校验
                if ($hLen -lt $fb.Length) {
                    [void]$actions.Add("$obj\$($v.Name)：0 文件头末端偏移 $hLen 小于文件长度 $($fb.Length)（异常，仅提示）")
                }
            } elseif ($hLen -ne $fb.Length) {
                # 头长度字段写错：把 0 文件头里的长度改成真实长度
                [void]$actions.Add("$obj\$($v.Name)：0 文件头声明长度 $hLen ≠ 实际 $($fb.Length)（仅提示，未改动数据体）")
            }
        }
    }

    $after = Get-SaveHealth $dir
    return [pscustomobject]@{
        Dir = $dir; Name = (Split-Path $dir -Leaf); Backup = $bak
        Actions = @($actions); Before = $before; After = $after
        Fixed = ($after.Issues.Count -eq 0)
    }
}

function Test-SaveWritable([string]$dir) {
    # 轻量体检：只看会不会挡住游戏保存（杂物 / 多版本 / 缺文件 / 索引长度）
    $h = Get-SaveHealth $dir
    $blocking = @($h.Issues | Where-Object { $_ -match '混着|同时存在|缺 |不到|没有任何容器' })
    return [pscustomobject]@{
        Dir = $dir; Name = (Split-Path $dir -Leaf); Saves = $h.Saves
        Exists = $h.Exists; Ok = ($blocking.Count -eq 0); Blocking = $blocking
        AllIssues = $h.Issues; MaxVersion = $h.MaxVersion; Bytes = $h.Bytes
    }
}
# ===== 内联结束：SavePack.ps1 =====
# ===== 内联：SavePackScan.ps1 =====
# 读取 .gtasaves 包里的对象与版本（只读，不改磁盘上的存档）
function Get-SavePackSummary([string]$path) {
    Get-ZipAssembly
    if (-not (Test-Path -LiteralPath $path)) { throw "文件不存在：$path" }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('gtasaves-scan-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.Compression.ZipFile]::ExtractToDirectory($path, $tmp)
        $payload = Join-Path $tmp 'saves'
        if (-not (Test-Path -LiteralPath $payload)) { throw '包里缺 saves 目录' }
        $nodes = @(Get-PackObjectNodes $payload)
        $rows = @()
        foreach ($n in $nodes) {
            $blob = Join-Path $n.VDir '0'
            $bytes = 0
            if (Test-Path -LiteralPath $blob) { $bytes = (Get-Item -LiteralPath $blob).Length }
            $rows += [pscustomobject]@{
                Object = $n.ObjName; Version = $n.Version; Bytes = $bytes
                Slot = $n.ObjRelMid
            }
        }
        return [pscustomobject]@{ Path = $path; Nodes = $rows; Count = $rows.Count }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
# ===== 内联结束：SavePackScan.ps1 =====

# ============================================================================
#  命令行模式
# ============================================================================
if ($Restore) {
    if (-not $Rest -or $Rest.Count -eq 0) { Write-Host "用法：SaveSync.ps1 -Restore <备份目录> [<备份目录> …]" -ForegroundColor Yellow; return }
    foreach ($bakDir in $Rest) {
        $full = [IO.Path]::GetFullPath($bakDir).TrimEnd('\')
        if (-not (Test-Path -LiteralPath $full)) { Write-Host "  跳过（不存在）：$full" -ForegroundColor DarkGray; continue }
        $pm = Split-Path $full -Parent
        $target = $null
        if ((Split-Path $pm -Leaf) -eq '7952987A') { $target = Split-Path $pm -Parent }
        if (-not $target -or -not (Test-Path -LiteralPath (Join-Path $target $SaveRel))) {
            $probe = $full
            for ($i = 0; $i -lt 6 -and $probe; $i++) {
                $probe = Split-Path $probe -Parent
                if ($probe -and (Test-Path -LiteralPath (Join-Path $probe $SaveRel))) { $target = $probe; break }
            }
        }
        if (-not $target -or (Split-Path $target -Leaf) -eq 'data' -or -not (Test-Path -LiteralPath (Join-Path $target $SaveRel))) {
            Write-Host "  跳过（推不出游戏目录）：$full" -ForegroundColor DarkGray; continue
        }
        Restore-Backup $full $target
        Write-Host "  已回滚：$([IO.Path]::GetFileName($target))  ←  $([IO.Path]::GetFileName($full))" -ForegroundColor Green
    }
    return
}

function Resolve-DirByName([string[]]$dirs, [string]$name) {
    $hit = @($dirs | Where-Object { (Split-Path $_ -Leaf) -ieq $name })
    if ($hit.Count -eq 0) { $hit = @($dirs | Where-Object { (Split-Path $_ -Leaf) -like "*$name*" }) }
    if ($hit.Count -eq 1) { return $hit[0] }
    if ($hit.Count -gt 1) { throw "目录名不唯一：$name" }
    throw "找不到目录：$name"
}

if ($MigrateKeys -or $ExportSaves -or $ImportSaves -or $ExportKeys -or $ImportKeys) {
    $dirs = @(Find-LarpDirs $Root)
    $targets = @(if ($Targets) { $Targets -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ } } else { @() })
    if ($MigrateKeys) {
        if (-not $Source) { throw '需要 -Source <目录名>' }
        $srcDir = Resolve-DirByName $dirs $Source
        $kf = Read-KeyFile (Find-KeyFile $srcDir)
        if (-not $kf) { throw "$Source 里没有 controls.ini / bindings.ini" }
        foreach ($t in $targets) {
            $d = Resolve-DirByName $dirs $t
            $r = Apply-KeySet $d $kf.Entries $kf.Extra
            Write-Host ("  键位 → {0}：{1} 处改动（{2}）" -f (Split-Path $d -Leaf), $r.Diffs.Count, (Split-Path $r.Path -Leaf)) -ForegroundColor Green
        }
        return
    }
    if ($ExportSaves) {
        if (-not $Source -or -not $Out) { throw '需要 -Source <目录名> -Out <文件>' }
        $d = Resolve-DirByName $dirs $Source
        $r = Export-SavePack (Join-Path $d $SaveRel) $Out $Source
        Write-Host ("  已导出 {0}（{1} 个对象，{2}）" -f $Out, $r.Objects, (Format-Size $r.Bytes)) -ForegroundColor Green
        return
    }
    if ($ImportSaves) {
        if (-not $Pack) { throw '需要 -Pack <存档包>' }
        foreach ($t in $targets) {
            $d = Resolve-DirByName $dirs $t
            $r = Import-SavePack $Pack $d
            Write-Host ("  存档 → {0}：{1}" -f (Split-Path $d -Leaf), ($r.Objects -join ' ')) -ForegroundColor Green
        }
        return
    }
    if ($ExportKeys) {
        if (-not $Source -or -not $Out) { throw '需要 -Source <目录名> -Out <文件>' }
        $d = Resolve-DirByName $dirs $Source
        $pk = Export-KeySet @($d) $Out $Source
        Write-Host ("  已导出键位包 {0}" -f $Out) -ForegroundColor Green
        return
    }
    if ($ImportKeys) {
        if (-not $Pack) { throw '需要 -Pack <键位包>' }
        $pk = Import-KeySet $Pack
        $s0 = $pk.sources[0]
        $entries = [ordered]@{}
        foreach ($p in $s0.entries.PSObject.Properties) { $entries[$p.Name] = @($p.Value) }
        $extra = [ordered]@{}
        if ($s0.extra) { foreach ($p in $s0.extra.PSObject.Properties) { $extra[$p.Name] = $p.Value } }
        foreach ($t in $targets) {
            $d = Resolve-DirByName $dirs $t
            $r = Apply-KeySet $d $entries $extra
            Write-Host ("  键位 → {0}：{1} 处改动" -f (Split-Path $d -Leaf), $r.Diffs.Count) -ForegroundColor Green
        }
        return
    }
}

if ($SelfTest -or $Auto) {
    $dirs = @(Find-LarpDirs $Root)
    Write-Host "扫描 $Root ，找到 $($dirs.Count) 个 larp 目录`n" -ForegroundColor Cyan
    $stampList = @()
    foreach ($d in $dirs) {
        $s = Get-DirStamp $d
        $stampList += $s
        $kf = Find-KeyFile $d
        $kt = if ($kf) { "$(Split-Path $kf -Leaf)" } else { '(无键位)' }
        if ($s.HasSaves) {
            Write-Host ('{0,-18} {1,-16} v{2,-4} {3,10}  {4,-16} {5}' -f $s.Name, $s.Build, $s.Version, (Format-Size $s.Bytes), $kt, (Format-Versions $s.Map))
        } else {
            Write-Host ('{0,-18} {1,-16} (无存档)  {2}' -f $s.Name, $s.Build, $kt) -ForegroundColor DarkGray
        }
    }
    $src = if ($Mode -eq 'Single' -and $Source) { (Resolve-DirByName $dirs $Source) } else {
        ($stampList | Where-Object { $_.HasSaves } | Sort-Object Version, Bytes -Descending | Select-Object -First 1).Dir
    }
    if (-not $src) { Write-Host "`n没有任何目录带存档" -ForegroundColor Yellow; return }
    Write-Host "`n策略 $Mode ，来源 $([IO.Path]::GetFileName($src))`n" -ForegroundColor Green

    $res = Get-SyncPlan $dirs $Mode $src
    foreach ($dst in $res.Plan.Keys) {
        $picks = $res.Plan[$dst]
        $todo = @($picks.Keys | Where-Object { $picks[$_].From -ne $dst })
        Write-Host ('[{0}] 需更新 {1} 项' -f [IO.Path]::GetFileName($dst), $todo.Count) -ForegroundColor White
        foreach ($obj in $todo) {
            $p = $picks[$obj]
            Write-Host ("    $obj  ←  $([IO.Path]::GetFileName($p.From))  v$($p.Info.Version)")
        }
    }

    if ($Auto) {
        $tg = if ($Targets) { $Targets -split ',' | ForEach-Object { $_.Trim() } } else { @() }
        Write-Host "`n开始同步…" -ForegroundColor Yellow
        $rep = Invoke-Sync $dirs $res $tg
        foreach ($r in $rep) {
            Write-Host ("  {0,-18} 备份 {1}" -f $r.Name, $(if ($r.BackedUpTo) { Split-Path $r.BackedUpTo -Leaf } else { '(原无存档)' }))
            foreach ($o in $r.Objects) { Write-Host "      $o" }
        }
        Write-Host "`n完成。同步前的存档在各自 data\7952987A\saves.before-sync-* 下，可直接改名回滚。" -ForegroundColor Green
    }
    return
}

# ============================================================================
#  界面
# ============================================================================
# 同上：这两行是 assemble.ps1 的切分锚点，不要包进 if。
# ===== 内联：gui.xaml.ps1 =====
# ============================================================================
#  SaveSync GUI —— 白色现代简约主题
#  三个标签页：存档同步 / 键位迁移 / 导入导出
# ============================================================================

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="SaveSync — GTA6 存档 · 键位工具" Height="760" Width="1080"
        MinHeight="640" MinWidth="980"
        WindowStartupLocation="CenterScreen" Background="#FFFFFFFF"
        FontFamily="Microsoft YaHei UI" FontSize="13" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="Ink" Color="#FF16181D"/>
    <SolidColorBrush x:Key="Muted" Color="#FF6B7280"/>
    <SolidColorBrush x:Key="Hair" Color="#FFE6E8EC"/>
    <SolidColorBrush x:Key="Accent" Color="#FF111827"/>
    <SolidColorBrush x:Key="Soft" Color="#FFF7F8FA"/>

    <Style TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="TextOptions.TextFormattingMode" Value="Display"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontSize" Value="20"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/><Setter Property="FontSize" Value="12"/>
    </Style>
    <Style x:Key="SectionTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
    </Style>

    <Style TargetType="Button">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="16,7"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFF2F4F7"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#FFBFC5CF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFE9ECF1"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#FF111827"/>
      <Setter Property="Foreground" Value="#FFFFFFFF"/>
      <Setter Property="BorderBrush" Value="#FF111827"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FF232B36"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#FF000000"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Height" Value="30"/><Setter Property="Padding" Value="8,2"/>
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Margin" Value="0,0,18,0"/>
    </Style>

    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="RowBackground" Value="#FFFFFFFF"/>
      <Setter Property="AlternatingRowBackground" Value="#FFFBFCFD"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#FFEEF0F3"/>
      <Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="HeadersVisibility" Value="Column"/>
      <Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="SelectionMode" Value="Single"/>
      <Setter Property="RowHeight" Value="30"/>
      <Setter Property="HorizontalScrollBarVisibility" Value="Auto"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#FFF7F8FA"/>
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="BorderThickness" Value="0,0,0,1"/>
      <Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="12"/>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Background="Transparent" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TabControl">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="bd" Background="Transparent" Padding="18,9" Margin="0,0,4,0" CornerRadius="6">
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFF2F4F7"/>
                <Setter Property="Foreground" Value="{StaticResource Ink}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFFAFBFC"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="False">
                <Setter Property="Foreground" Value="{StaticResource Muted}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="Padding" Value="8,6"/><Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- 顶栏 -->
    <Border Grid.Row="0" Background="#FFFFFFFF" BorderBrush="{StaticResource Hair}" BorderThickness="0,0,0,1" Padding="24,18,24,14">
      <DockPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
          <TextBlock Text="SaveSync" Style="{StaticResource H1}"/>
          <TextBlock Text="GTA6 · larp 存档与键位工具" Style="{StaticResource Sub}" VerticalAlignment="Bottom" Margin="10,0,0,3"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
          <TextBlock Text="扫描" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <ComboBox x:Name="RootBox" Width="84" IsEditable="True" ToolTip="选盘符，或直接输入任意根目录"/>
          <Button x:Name="BtnScan" Content="扫描" Margin="8,0,0,0" ToolTip="只扫这一层"/>
          <Button x:Name="BtnScanDeep" Content="深度扫描" Margin="6,0,0,0" ToolTip="任意层级找所有带 data\7952987A 的目录（最多 4 层）"/>
          <Button x:Name="BtnPickDir" Content="选目录…" Margin="6,0,0,0" ToolTip="手动指定一个游戏根目录"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- 主体 -->
    <TabControl Grid.Row="1" x:Name="Tabs" Margin="24,12,24,0">
      <!-- ============ 存档同步 ============ -->
      <TabItem Header="存档同步">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="170"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,10">
            <TextBlock Text="策略" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="0,0,10,0"/>
            <RadioButton x:Name="RbLongest" Content="每个对象取最长的（全场 vN 最高）" GroupName="mode" IsChecked="True"/>
            <RadioButton x:Name="RbSingle" Content="全部从指定母本复制" GroupName="mode"/>
          </StackPanel>

          <TextBlock Grid.Row="1" Style="{StaticResource Sub}" Margin="0,0,0,6"
                     Text="勾选 = 参与同步；● = 母本（仅「单一母本」策略下有意义）。只碰 data\7952987A\saves，设置与修改器一律不动。"/>

          <DataGrid Grid.Row="2" x:Name="GridDirs" Margin="0,0,0,10">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="母本" Width="52">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate><RadioButton GroupName="src" IsChecked="{Binding IsSource, Mode=TwoWay}" HorizontalAlignment="Center" Margin="0"/></DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTemplateColumn Header="参与" Width="52">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate><CheckBox IsChecked="{Binding IsTarget, Mode=TwoWay}" HorizontalAlignment="Center"/></DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="180"/>
              <DataGridTextColumn Header="构建" Binding="{Binding Build}" Width="150"/>
              <DataGridTextColumn Header="最长版本" Binding="{Binding VersionText}" Width="90"/>
              <DataGridTextColumn Header="大小" Binding="{Binding SizeText}" Width="90"/>
              <DataGridTextColumn Header="对象" Binding="{Binding ObjText}" Width="*"/>
              <DataGridTextColumn Header="最后写入" Binding="{Binding WroteText}" Width="120"/>
            </DataGrid.Columns>
          </DataGrid>

          <StackPanel Grid.Row="3" Orientation="Horizontal" Margin="0,0,0,10">
            <Button x:Name="BtnPreview" Content="预演"/>
            <Button x:Name="BtnSync" Content="同步" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnRollback" Content="回滚上次"/>
            <Button x:Name="BtnOpenSaves" Content="打开存档目录"/>
            <Button x:Name="BtnRepairSaves" Content="修复保存存档" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnCheckSaves" Content="体检存档"/>
          </StackPanel>

          <TextBlock Grid.Row="4" x:Name="ResultTitle" Style="{StaticResource Sub}" Margin="0,0,0,6" TextWrapping="Wrap"
                     Text="选好策略后点「预演」"/>

          <DataGrid Grid.Row="5" x:Name="GridDiff">
            <DataGrid.Columns>
              <DataGridTextColumn Header="存档对象" Binding="{Binding Obj}" Width="320"/>
              <DataGridTextColumn Header="目标目录" Binding="{Binding Dst}" Width="180"/>
              <DataGridTextColumn Header="来源" Binding="{Binding From}" Width="180"/>
              <DataGridTextColumn Header="版本" Binding="{Binding Ver}" Width="80"/>
              <DataGridTextColumn Header="动作" Binding="{Binding Action}" Width="*"/>
            </DataGrid.Columns>
          </DataGrid>
        </Grid>
      </TabItem>

      <!-- ============ 键位迁移 ============ -->
      <TabItem Header="键位迁移">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/><RowDefinition Height="200"/>
          </Grid.RowDefinitions>

          <TextBlock Grid.Row="0" Style="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,0,0,10"
                     Text="从任意一个已安装的 larp 目录复制键位到其它目录。左侧选来源（· 单选），右侧勾选要写入的目标。两种格式自动互转：controls.ini（LarpCity v1.3.x）⇄ bindings.ini（larp amd-4.6.x / v1.2.x）。写入前会自动备份成 .bak-时间戳。"/>

          <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <DockPanel Grid.Column="0">
              <TextBlock DockPanel.Dock="Top" Text="来源（只选一个）" Style="{StaticResource SectionTitle}"/>
              <DataGrid x:Name="GridKeySrc" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <DataGrid.Columns>
                  <DataGridTemplateColumn Header="来源" Width="46">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate><RadioButton GroupName="keysrc" IsChecked="{Binding IsSource, Mode=TwoWay}" HorizontalAlignment="Center" Margin="0"/></DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="142"/>
                  <DataGridTextColumn Header="文件" Binding="{Binding FileText}" Width="98"/>
                  <DataGridTextColumn Header="动作数" Binding="{Binding CountText}" Width="54"/>
                  <DataGridTextColumn Header="更新" Binding="{Binding WroteText}" Width="118"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>

            <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="14,18,14,0">
              <TextBlock Text="→" FontSize="22" Foreground="#FF9AA3AF" HorizontalAlignment="Center"/>
            </StackPanel>

            <DockPanel Grid.Column="2">
              <TextBlock DockPanel.Dock="Top" Text="目标（可多选）" Style="{StaticResource SectionTitle}"/>
              <DataGrid x:Name="GridKeyDst" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <DataGrid.Columns>
                  <DataGridTemplateColumn Header="写入" Width="52">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate><CheckBox IsChecked="{Binding IsTarget, Mode=TwoWay}" HorizontalAlignment="Center"/></DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="142"/>
                  <DataGridTextColumn Header="文件" Binding="{Binding FileText}" Width="98"/>
                  <DataGridTextColumn Header="动作数" Binding="{Binding CountText}" Width="54"/>
                  <DataGridTextColumn Header="更新" Binding="{Binding WroteText}" Width="118"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>
          </Grid>

          <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,12,0,10">
            <Button x:Name="BtnKeyPreview" Content="对比差异"/>
            <Button x:Name="BtnKeyApply" Content="迁移到目标" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnKeyOpen" Content="打开键位文件"/>
          </StackPanel>

          <DataGrid Grid.Row="3" x:Name="GridKeyDiff">
            <DataGrid.Columns>
              <DataGridTextColumn Header="动作" Binding="{Binding Action}" Width="170"/>
              <DataGridTextColumn Header="说明" Binding="{Binding Label}" Width="150"/>
              <DataGridTextColumn Header="目标目录" Binding="{Binding Dst}" Width="170"/>
              <DataGridTextColumn Header="当前" Binding="{Binding From}" Width="150"/>
              <DataGridTextColumn Header="迁移后" Binding="{Binding To}" Width="*"/>
            </DataGrid.Columns>
          </DataGrid>
        </Grid>
      </TabItem>

      <!-- ============ 导入导出 ============ -->
      <TabItem Header="导入导出">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
          </Grid.RowDefinitions>

          <!-- 存档包 -->
          <Border Grid.Row="0" Background="{StaticResource Soft}" BorderBrush="{StaticResource Hair}" BorderThickness="1"
                  CornerRadius="10" Padding="18,16" Margin="0,0,0,14">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="存档包  (.gtasaves)" Style="{StaticResource SectionTitle}" Margin="0,0,0,4"/>
              <TextBlock Grid.Row="1" TextWrapping="Wrap" Style="{StaticResource Sub}" Margin="0,0,0,12"
                         Text="把一个目录的整份存档打成 zip 备份，或把备份灌回任意目录。导入前目标现存存档会整体备份成 saves.before-import-时间戳。"/>
              <StackPanel Grid.Row="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="0,34,0,0">
                <ComboBox x:Name="PackSrcBox" Width="250" Margin="0,0,8,0"/>
                <Button x:Name="BtnExportSaves" Content="导出存档包…" Style="{StaticResource Primary}"/>
                <Button x:Name="BtnImportSaves" Content="导入存档包…"/>
                <TextBlock x:Name="PackInfo" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="10,0,0,0"/>
              </StackPanel>
            </Grid>
          </Border>

          <!-- 键位包 -->
          <Border Grid.Row="1" Background="{StaticResource Soft}" BorderBrush="{StaticResource Hair}" BorderThickness="1"
                  CornerRadius="10" Padding="18,16" Margin="0,0,0,14">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="键位包  (.gtakeys)" Style="{StaticResource SectionTitle}" Margin="0,0,0,4"/>
              <TextBlock Grid.Row="1" TextWrapping="Wrap" Style="{StaticResource Sub}" Margin="0,0,0,12"
                         Text="把某个目录的键位配置存成 JSON（两种格式都能存），再一键恢复到任意目录；适合分享自己的键位方案。"/>
              <StackPanel Grid.Row="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="0,34,0,0">
                <ComboBox x:Name="KeyPackSrcBox" Width="250" Margin="0,0,8,0"/>
                <Button x:Name="BtnExportKeys" Content="导出键位包…" Style="{StaticResource Primary}"/>
                <Button x:Name="BtnImportKeys" Content="导入键位包…"/>
                <TextBlock x:Name="KeyPackInfo" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="10,0,0,0"/>
              </StackPanel>
            </Grid>
          </Border>

          <DockPanel Grid.Row="2">
            <TextBlock DockPanel.Dock="Top" Text="记录" Style="{StaticResource SectionTitle}"/>
            <ListBox x:Name="LogBox" FontFamily="Consolas, Microsoft YaHei UI" FontSize="12"/>
          </DockPanel>
        </Grid>
      </TabItem>
    </TabControl>

    <!-- 状态栏 -->
    <Border Grid.Row="2" Background="#FFFFFFFF" BorderBrush="{StaticResource Hair}" BorderThickness="0,1,0,0" Padding="24,10">
      <DockPanel>
        <TextBlock x:Name="StatusText" Style="{StaticResource Sub}" Text="就绪"/>
        <ProgressBar x:Name="Bar" DockPanel.Dock="Right" Width="180" Height="4" VerticalAlignment="Center"
                     Background="Transparent" Foreground="#FF111827" BorderThickness="0" Visibility="Collapsed"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@
# ===== 内联结束：gui.xaml.ps1 =====
# ===== 内联：gui.logic.ps1 =====
# ============================================================================
#  SaveSync GUI 逻辑段 —— 载入 xaml、绑定三个标签页
# ============================================================================

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$GridDirs      = $win.FindName('GridDirs');      $GridDiff   = $win.FindName('GridDiff')
$RootBox       = $win.FindName('RootBox');       $ResultTitle = $win.FindName('ResultTitle')
$RbLongest     = $win.FindName('RbLongest');     $RbSingle   = $win.FindName('RbSingle')
$GridKeySrc    = $win.FindName('GridKeySrc');    $GridKeyDst = $win.FindName('GridKeyDst')
$GridKeyDiff   = $win.FindName('GridKeyDiff')
$PackSrcBox    = $win.FindName('PackSrcBox');    $KeyPackSrcBox = $win.FindName('KeyPackSrcBox')
$PackInfo      = $win.FindName('PackInfo');      $KeyPackInfo = $win.FindName('KeyPackInfo')
$LogBox        = $win.FindName('LogBox');        $Bar       = $win.FindName('Bar')
$StatusText    = $win.FindName('StatusText')

foreach ($dr in [IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -in 'Fixed', 'Removable' -and $_.IsReady }) {
    [void]$RootBox.Items.Add($dr.RootDirectory.FullName)
}
if ($RootBox.Items -contains $Root) { $RootBox.SelectedItem = $Root }
elseif ($RootBox.Items.Count) { $RootBox.SelectedIndex = 0 }
$RootBox.Text = $(if ($Root) { $Root } else { [string]$RootBox.SelectedItem })

$script:Rows        = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:Diffs       = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:KeySrcRows  = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:KeyDstRows  = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:KeyDiffs    = New-Object System.Collections.ObjectModel.ObservableCollection[object]
$script:LastSync    = @()
$script:DirList     = @()
$script:PlanResult  = $null
$GridDirs.ItemsSource = $script:Rows
$GridDiff.ItemsSource = $script:Diffs
$GridKeySrc.ItemsSource = $script:KeySrcRows
$GridKeyDst.ItemsSource = $script:KeyDstRows
$GridKeyDiff.ItemsSource = $script:KeyDiffs

function Add-Log([string]$msg) {
    $line = "$(Get-Date -Format 'HH:mm:ss')  $msg"
    [void]$LogBox.Items.Insert(0, $line)
    while ($LogBox.Items.Count -gt 500) { $LogBox.Items.RemoveAt($LogBox.Items.Count - 1) }
    try { Add-Content -LiteralPath (Join-Path $env:TEMP 'savesync-gui.log') -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue } catch { }
}
function Set-Status([string]$t) { $StatusText.Text = $t }
function Show-Err([string]$t) {
    [Windows.MessageBox]::Show($t, 'SaveSync', 'OK', 'Error') | Out-Null
}

# ---------------------------------------------------------------------------
#  扫描：存档 + 键位
# ---------------------------------------------------------------------------
function Get-KeyRowFor([string]$dir) {
    $p = Find-KeyFile $dir
    if (-not $p) {
        return [pscustomobject]@{ Name = (Split-Path $dir -Leaf); Dir = $dir; FileText = '(无)'; CountText = '—'; WroteText = '—'; IsSource = $false; IsTarget = $false; _path = $null }
    }
    $kf = Read-KeyFile $p
    return [pscustomobject]@{
        Name = (Split-Path $dir -Leaf); Dir = $dir
        FileText = (Split-Path $p -Leaf)
        CountText = "$($kf.Entries.Count)"
        WroteText = (Get-Item -LiteralPath $p).LastWriteTime.ToString('MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture)
        IsSource = $false; IsTarget = $false; _path = $p
    }
}

function Get-RowByName([string]$name) { $script:Rows | Where-Object { $_.Name -eq $name } | Select-Object -First 1 }
function Get-SourceRow { $script:Rows | Where-Object { $_.IsSource } | Select-Object -First 1 }
function Get-Participants { @($script:Rows | Where-Object { $_.IsTarget } | ForEach-Object { $_.Dir }) }
function Get-Mode { if ($RbSingle.IsChecked) { 'Single' } else { 'Longest' } }
function Get-KeySrcRow { $script:KeySrcRows | Where-Object { $_.IsSource } | Select-Object -First 1 }
function Get-KeyDstRows { @($script:KeyDstRows | Where-Object { $_.IsTarget -and $_.Dir }) }

# ---------------------------------------------------------------------------
#  存档：预演 / 同步 / 回滚
# ---------------------------------------------------------------------------
function Refresh-Diff {
    $parts = Get-Participants
    if ($parts.Count -lt 1) { $ResultTitle.Text = '没有勾选任何目录'; return }
    $src = Get-SourceRow
    $srcDir = if ($src) { $src.Dir } else { '' }
    $res = Get-SyncPlan $parts (Get-Mode) $srcDir
    $script:PlanResult = $res
    $script:Diffs.Clear()
    $need = 0
    foreach ($dst in $res.Plan.Keys) {
        foreach ($obj in $res.Plan[$dst].Keys) {
            $p = $res.Plan[$dst][$obj]
            $same = ($p.From -eq $dst)
            if (-not $same) { $need++ }
            [void]$script:Diffs.Add([pscustomobject]@{
                Obj = $obj
                Dst = $(if ($same) { '(母本本身)' } else { [IO.Path]::GetFileName($dst) })
                From = $(if ($same) { '—' } else { [IO.Path]::GetFileName($p.From) })
                Ver = "v$($p.Info.Version)"
                Action = $(if ($same) { '无需改动' } else { '将覆盖' })
            })
        }
    }
    $ResultTitle.Text = "策略 $(Get-Mode)：需写入 $need 项"
}

# ---------------------------------------------------------------------------
#  键位：对比 / 迁移
# ---------------------------------------------------------------------------
function Refresh-KeyDiff {
    $script:KeyDiffs.Clear()
    $src = Get-KeySrcRow
    $dsts = Get-KeyDstRows
    if (-not $src -or -not $src._path) { [Windows.MessageBox]::Show('先选一个带键位文件的来源。','SaveSync') | Out-Null; return }
    if ($dsts.Count -lt 1) { [Windows.MessageBox]::Show('右侧至少勾选一个目标目录。','SaveSync') | Out-Null; return }
    $kf = Read-KeyFile $src._path
    $n = 0
    foreach ($d in $dsts) {
        if ($d.Dir -eq $src.Dir) { continue }
        $dstPath = Find-KeyFile $d.Dir
        $oldEntries = [ordered]@{}
        if ($dstPath) { $oldEntries = (Read-KeyFile $dstPath).Entries }
        foreach ($k in $kf.Entries.Keys) {
            $a = @(); if ($oldEntries.Contains($k)) { $a = @($oldEntries[$k]) }
            $b = @($kf.Entries[$k])
            if (($a -join ',') -ne ($b -join ',')) {
                $n++
                [void]$script:KeyDiffs.Add([pscustomobject]@{
                    Action = $k; Label = (Get-KeyLabel $k); Dst = $d.Name
                    From = $(if ($a.Count) { $a -join ', ' } else { '(无)' })
                    To = $(if ($b.Count) { $b -join ', ' } else { '(无)' })
                })
            }
        }
    }
    Add-Log "键位对比：$($src.Name) → $($dsts.Count) 个目标，$n 处不同"
    Set-Status "键位对比完成，$n 处不同"
}

# ---------------------------------------------------------------------------
#  扫描范围解析
#    输入可以是盘符 D:\ ，也可以是任意目录，甚至直接粘一个游戏包路径
# ---------------------------------------------------------------------------
function Get-ScanRoot {
    $raw = ''
    try { $raw = [string]$RootBox.Text } catch { }
    if (-not $raw) { try { $raw = [string]$RootBox.SelectedItem } catch { } }
    $raw = "$raw".Trim().Trim('"')
    if (-not $raw) { return $null }
    if (-not (Test-Path -LiteralPath $raw)) { return $null }
    return (Resolve-Path -LiteralPath $raw).Path
}

# 把一个输入目录翻译成若干候选游戏根：
#   输入是游戏包本身 → 就是它
#   输入是 ...\data 或 ...\7952987A 或 ...\saves → 往上反推
function Resolve-InputToGameDir([string]$path) {
    $p = [IO.Path]::GetFullPath($path).TrimEnd('\')
    if (Test-Path -LiteralPath (Join-Path $p 'data\7952987A')) { return @($p) }
    $leaf = Split-Path $p -Leaf
    if ($leaf -eq '7952987A') { return @(Split-Path (Split-Path $p -Parent) -Parent) }
    if ($leaf -eq 'saves') {
        $c = Split-Path $p -Parent
        if ((Split-Path $c -Leaf) -eq '7952987A') { return @(Split-Path (Split-Path $c -Parent) -Parent) }
    }
    if ($leaf -eq 'data' -and (Test-Path -LiteralPath (Join-Path $p '7952987A'))) { return @(Split-Path $p -Parent) }
    return @()
}

function Set-DirList([string[]]$dirs, [string]$label) {
    $script:DirList = @($dirs)
    $script:Rows.Clear(); $script:KeySrcRows.Clear(); $script:KeyDstRows.Clear(); $script:KeyDiffs.Clear()
    $script:PlanResult = $null
    foreach ($d in $script:DirList) {
        $s = Get-DirStamp $d
        [void]$script:Rows.Add([pscustomobject]@{
            Name = $s.Name; Dir = $d; Build = $(if ($s.Build) { $s.Build } else { '—' })
            VersionText = $(if ($s.HasSaves) { "v$($s.Version)" } else { '—' })
            SizeText = $(if ($s.HasSaves) { Format-Size $s.Bytes } else { '—' })
            ObjText = (Format-Versions $s.Map)
            WroteText = $(if ($s.Wrote) { ([datetime]$s.Wrote).ToString('MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) } else { '—' })
            IsSource = $false; IsTarget = $true; _s = $s
        })
    }
    $best = $script:Rows | Where-Object { $_._s.HasSaves } |
            Sort-Object @{Expression={ $_._s.Version };Descending=$true}, @{Expression={ $_._s.Bytes };Descending=$true} |
            Select-Object -First 1
    if ($best) { $best.IsSource = $true }

    $kbest = $null
    foreach ($d in $script:DirList) {
        $kr = Get-KeyRowFor $d;  [void]$script:KeySrcRows.Add($kr)
        $kr2 = Get-KeyRowFor $d; [void]$script:KeyDstRows.Add($kr2)
        if ($kr._path -and (-not $kbest -or $kr.WroteText -gt $kbest.WroteText)) { $kbest = $kr }
    }
    if ($kbest) { ($script:KeySrcRows | Where-Object { $_.Dir -eq $kbest.Dir }).IsSource = $true }

    [void]$PackSrcBox.Items.Clear(); [void]$KeyPackSrcBox.Items.Clear()
    foreach ($row in $script:Rows) {
        [void]$PackSrcBox.Items.Add($row.Name)
        [void]$KeyPackSrcBox.Items.Add($row.Name)
    }
    if ($PackSrcBox.Items.Count) { $PackSrcBox.SelectedIndex = 0; $KeyPackSrcBox.SelectedIndex = 0 }

    Set-Status "$label — $($script:Rows.Count) 个游戏目录"
    if ($script:Rows.Count -eq 0) {
        Add-Log "$label ：没找到任何游戏目录（要含 data\7952987A），试试「深度扫描」或「选目录…」"
    } else {
        Add-Log "$label ：$($script:Rows.Count) 个游戏目录"
    }
}

function Refresh-All([switch]$Deep) {
    $root = Get-ScanRoot
    if (-not $root) { Add-Log '扫描路径无效，请重新选择或输入一个存在的目录'; return }

    # 先尝试：输入本身就是一个游戏包（或它的子目录）
    $asGame = @(Resolve-InputToGameDir $root)
    if ($asGame.Count -gt 0) {
        Set-DirList $asGame $root
        return
    }

    if ($Deep) {
        Set-Status "深度扫描 $root …"
        Add-Log "深度扫描 $root （最多 4 层）…"
        $found = @(Find-LarpDirsDeep $root)
        Set-DirList $found $root
        return
    }

    $dirs = @(Find-LarpDirs $root)
    if ($dirs.Count -eq 0 -and (Test-Path -LiteralPath $root)) {
        # 只扫一层没找到，自动升级为深度扫描，省得用户再点一次
        $found = @(Find-LarpDirsDeep $root)
        if ($found.Count -gt 0) {
            Add-Log "$root 一层内没找到，已自动往下找"
            Set-DirList $found $root
            return
        }
    }
    Set-DirList $dirs $root
}

# ---------------------------------------------------------------------------
#  事件绑定
# ---------------------------------------------------------------------------
$win.FindName('BtnScan').Add_Click({ try { Refresh-All } catch { Show-Err $_.Exception.Message } })
$win.FindName('BtnScanDeep').Add_Click({ try { Refresh-All -Deep } catch { Show-Err $_.Exception.Message } })
$win.FindName('BtnPickDir').Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = '选一个游戏根目录（含 data\7952987A 的那一层）'
        $dlg.CheckFileExists = $false
        $dlg.ValidateNames = $false
        $dlg.FileName = '选择此文件夹'
        $dlg.Filter = '文件夹|*.folder'
        $cur = Get-ScanRoot
        if ($cur) { $dlg.InitialDirectory = $cur }
        if ($dlg.ShowDialog()) {
            $picked = Split-Path $dlg.FileName -Parent
            if ($picked) { $RootBox.Text = $picked; Refresh-All }
        }
    } catch { Show-Err $_.Exception.Message }
})
$RootBox.Add_SelectionChanged({ try { Refresh-All } catch { } })
$RootBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { try { Refresh-All } catch { } } })

$win.FindName('BtnPreview').Add_Click({ try { Refresh-Diff } catch { Show-Err $_.Exception.Message } })
$win.FindName('BtnOpenSaves').Add_Click({
    $r = Get-SourceRow
    if ($r) { $p = Join-Path $r.Dir $SaveRel; if (Test-Path -LiteralPath $p) { Start-Process explorer.exe $p } }
})

# --- 存档体检 / 修复保存存档 -----------------------------------------------
function Get-RepairTargets {
    # 优先用勾选的目标（绑定的字段是 IsTarget）；一个都没勾就用母本；再没有就全选
    $rows = @($script:Rows | Where-Object { $_.IsTarget })
    if ($rows.Count -lt 1) { $s = Get-SourceRow; if ($s) { $rows = @($s) } }
    if ($rows.Count -lt 1) { $rows = @($script:Rows) }
    return $rows
}

$win.FindName('BtnCheckSaves').Add_Click({
    try {
        $rows = @(Get-RepairTargets)
        if ($rows.Count -lt 1) { [Windows.MessageBox]::Show('没有可检查的游戏目录。','SaveSync') | Out-Null; return }
        Set-Status '正在体检存档…'
        [Windows.Forms.Application]::DoEvents()
        $script:Diffs.Clear()
        $bad = 0
        for ($ri = 0; $ri -lt $rows.Count; $ri++) {
            $r = $rows[$ri]
            $rName = [string]$r.Name; $rDir = [string]$r.Dir
            $h = Get-SaveHealth $rDir
            if (-not $h.Exists) {
                [void]$script:Diffs.Add([pscustomobject]@{ Obj = $r.Name; Ver = '-'; Need = '没有存档'; Ok = '缺' })
                continue
            }
            foreach ($msg in $h.Issues) {
                $bad++
                [void]$script:Diffs.Add([pscustomobject]@{ Obj = $r.Name; Ver = "v$($h.MaxVersion)"; Need = $msg; Ok = '问题' })
            }
            if ($h.Issues.Count -eq 0) {
                [void]$script:Diffs.Add([pscustomobject]@{ Obj = $r.Name; Ver = "v$($h.MaxVersion)"; Need = "容器 $($h.Containers) / 版本 $($h.Versions) / $([math]::Round($h.Bytes/1MB,1)) MB"; Ok = '正常' })
            }
            $script:GridDiff.Items.Refresh()
            [Windows.Forms.Application]::DoEvents()
        }
        Add-Log "存档体检：$($rows.Count) 个目录，$bad 处问题"
        $verdict = $(if ($bad) { "发现 $bad 处会影响保存的问题，点「修复保存存档」处理" } else { '存档结构正常，游戏内可以保存' })
        Set-Status $verdict
        $script:ResultTitle.Text = "体检：$($rows.Count) 个目录，$bad 处问题"
        Add-Log $verdict
        [Windows.MessageBox]::Show(("已体检 $($rows.Count) 个目录。`n`n" + (($script:Diffs | ForEach-Object { "· $($_.Obj)  $($_.Ver)  $($_.Ok)`n    $($_.Need)" }) -join "`n")), 'SaveSync — 存档体检', 'OK', $(if ($bad) { 'Warning' } else { 'Information' })) | Out-Null
    } catch { Show-Err $_.Exception.Message }
})

$win.FindName('BtnRepairSaves').Add_Click({
    try {
        $rows = @(Get-RepairTargets)
        if ($rows.Count -lt 1) { [Windows.MessageBox]::Show('没有可修复的游戏目录。','SaveSync') | Out-Null; return }
        $msg = "将检查并修复下列目录的存档结构（会先整份留底，不删任何存档数据）：`n`n" + (($rows | ForEach-Object { '· ' + $_.Name }) -join "`n") + "`n`n继续？"
        if ([Windows.MessageBox]::Show($msg, '修复保存存档', 'YesNo', 'Question') -ne 'Yes') { return }
        $script:Diffs.Clear()
        $script:Bar.IsIndeterminate = $true
        $fixed = 0
        foreach ($r in $rows) {
            # 导入包之前的常见坑：低版本对象直接落位，游戏判定「没有完整提交版本」
            try {
                foreach ($pk in @(Get-ChildItem -LiteralPath $r.Dir -Filter '*.gtasaves' -ErrorAction SilentlyContinue)) {
                    $sum = Get-SavePackSummary $pk.FullName
                    $targetMax = (Get-SaveHealth $r.Dir).MaxVersion
                    $low = @($sum.Nodes | Where-Object { $_.Version -lt $targetMax -and $targetMax -gt 0 })
                    if ($low.Count -gt 0) {
                        Add-Log "[$($r.Name)] 警告：$(Split-Path $pk.FullName -Leaf) 里的版本低于现存 v$targetMax，曾直接导入会让游戏拒绝保存；请用「导入存档 + 同步」重导一次"
                    }
                }
            } catch { }
            try {
                if (-not (Test-Path -LiteralPath (Join-Path $r.Dir $SaveRel))) {
                    Add-Log "[$($r.Name)] 没有存档目录，跳过"
                    continue
                }
                $res = Repair-SaveBox $r.Dir
                $bakLeaf = $(if ($res.Backup) { Split-Path $res.Backup -Leaf } else { '无需留底' })
                Add-Log "[$($r.Name)] 修复 $($res.Actions.Count) 处，$bakLeaf"
                foreach ($a in $res.Actions) { Add-Log "    $a" }
                foreach ($i2 in $res.After.Issues) { Add-Log "    残留：$i2" }
                [void]$script:Diffs.Add([pscustomobject]@{
                    Obj = $r.Name; Ver = "v$($res.After.MaxVersion)"
                    Need = $(if ($res.Actions.Count) { ($res.Actions -join '；') } else { '无需修改' })
                    Ok = $(if ($res.Fixed) { '可保存' } else { '仍有问题' })
                })
                if ($res.Fixed) { $fixed++ }
            } catch { Add-Log "[$($r.Name)] 修复失败：$($_.Exception.Message)" }
        }
        $script:Bar.IsIndeterminate = $false
        Set-Status "修复完成：$fixed / $($rows.Count) 个目录现在可以保存"
        Add-Log "修复完成：$fixed / $($rows.Count)"
    } catch { $script:Bar.IsIndeterminate = $false; Show-Err $_.Exception.Message }
})

$win.FindName('BtnSync').Add_Click({
    try {
        Refresh-Diff
        if (-not $script:PlanResult) { return }
        $parts = Get-Participants
        $src = Get-SourceRow
        $mode = Get-Mode
        if ($mode -eq 'Single' -and -not $src) {
            [Windows.MessageBox]::Show('「全部从指定母本复制」需要先在「母本」列勾选一个目录。','SaveSync') | Out-Null; return
        }
        $res = Get-SyncPlan $parts $mode $(if ($src) { $src.Dir } else { '' })
        $script:PlanResult = $res
        $names = ($parts | ForEach-Object { [IO.Path]::GetFileName($_) }) -join "`n  "
        $ans = [Windows.MessageBox]::Show("策略：$mode`n要写入：`n  $names`n`n每个目标目录的存档会先整体备份成 saves.before-sync-时间戳，然后按上表写入。继续？", 'SaveSync — 确认', 'YesNo', 'Question')
        if ($ans -ne 'Yes') { return }
        $Bar.Visibility = 'Visible'; $Bar.IsIndeterminate = $true
        $script:LastSync = Invoke-Sync $parts $script:PlanResult $null
        $Bar.Visibility = 'Collapsed'
        foreach ($r in $script:LastSync) {
            Add-Log "同步 $($r.Name)：备份 → $(if ($r.BackedUpTo) { Split-Path $r.BackedUpTo -Leaf } else { '(原无存档)' })；$($r.Objects -join ' ')"
        }
        Refresh-All
        $ResultTitle.Text = '同步完成'
        Set-Status '同步完成'
        [Windows.MessageBox]::Show("同步完成，共写入 $($script:LastSync.Count) 个目录。`n详见「导入导出 → 记录」。", 'SaveSync') | Out-Null
    } catch { $Bar.Visibility = 'Collapsed'; Show-Err $_.Exception.Message }
})

$win.FindName('BtnRollback').Add_Click({
    if (-not $script:LastSync.Count) { [Windows.MessageBox]::Show('本次运行还没同步过。','SaveSync') | Out-Null; return }
    $names = ($script:LastSync | ForEach-Object { $_.Name }) -join "`n"
    if ([Windows.MessageBox]::Show("把下列目录恢复到同步前？`n`n$names", 'SaveSync — 回滚', 'YesNo', 'Question') -ne 'Yes') { return }
    foreach ($rec in $script:LastSync) {
        if ($rec.BackedUpTo -and (Test-Path -LiteralPath $rec.BackedUpTo)) {
            [void](Restore-Backup $rec.BackedUpTo $rec.Dir)
            Add-Log "回滚 $($rec.Name) ← $(Split-Path $rec.BackedUpTo -Leaf)"
        }
    }
    Refresh-All; $ResultTitle.Text = '已回滚'
})

$win.FindName('BtnKeyPreview').Add_Click({ try { Refresh-KeyDiff } catch { Show-Err $_.Exception.Message } })

$win.FindName('BtnKeyApply').Add_Click({
    try {
        Refresh-KeyDiff
        if ($script:KeyDiffs.Count -eq 0) { [Windows.MessageBox]::Show('没有差异，无需迁移。','SaveSync') | Out-Null; return }
        $src = Get-KeySrcRow; $dsts = Get-KeyDstRows
        if ([Windows.MessageBox]::Show("把 $($src.Name) 的键位写入 $($dsts.Count) 个目录？`n每个目标原文件会先备份成 .bak-时间戳。", 'SaveSync — 迁移键位', 'YesNo', 'Question') -ne 'Yes') { return }
        $kf = Read-KeyFile $src._path
        foreach ($d in $dsts) {
            if ($d.Dir -eq $src.Dir) { continue }
            $r = Apply-KeySet $d.Dir $kf.Entries $kf.Extra
            Add-Log "键位 $($d.Name) ← $($src.Name)：$($r.Diffs.Count) 处改动 → $(Split-Path $r.Path -Leaf)"
        }
        Refresh-All
        [Windows.MessageBox]::Show('键位迁移完成。','SaveSync') | Out-Null
    } catch { Show-Err $_.Exception.Message }
})

$win.FindName('BtnKeyOpen').Add_Click({
    $src = Get-KeySrcRow
    if ($src -and $src._path -and (Test-Path -LiteralPath $src._path)) { Start-Process notepad.exe $src._path }
})

# ---------------------------------------------------------------------------
#  导入 / 导出
# ---------------------------------------------------------------------------
function Pick-SaveDialog([string]$title, [string]$filter, [string]$defName) {
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = $title; $dlg.Filter = $filter; $dlg.FileName = $defName
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    if ($dlg.ShowDialog() -eq $true) { return $dlg.FileName }
    return $null
}
function Pick-OpenDialog([string]$title, [string]$filter) {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = $title; $dlg.Filter = $filter
    $dlg.InitialDirectory = [Environment]::GetFolderPath('Desktop')
    if ($dlg.ShowDialog() -eq $true) { return $dlg.FileName }
    return $null
}

$win.FindName('BtnExportSaves').Add_Click({
    try {
        $name = [string]$PackSrcBox.SelectedItem
        $row = Get-RowByName $name
        if (-not $row) { [Windows.MessageBox]::Show('先在上面选一个目录。','SaveSync') | Out-Null; return }
        $saves = Join-Path $row.Dir $SaveRel
        if (-not (Test-Path -LiteralPath $saves)) { [Windows.MessageBox]::Show("$name 没有存档。",'SaveSync') | Out-Null; return }
        $def = "$name-$(Get-Date -Format 'yyyyMMdd-HHmm').gtasaves"
        $out = Pick-SaveDialog '导出存档包' 'SaveSync 存档包 (*.gtasaves)|*.gtasaves|Zip (*.zip)|*.zip' $def
        if (-not $out) { return }
        $Bar.Visibility = 'Visible'; $Bar.IsIndeterminate = $true
        $r = Export-SavePack $saves $out $name
        $Bar.Visibility = 'Collapsed'
        $PackInfo.Text = "$([IO.Path]::GetFileName($out))  ·  $($r.Objects) 个对象 · $(Format-Size $r.Bytes)"
        Add-Log "导出存档包 $([IO.Path]::GetFileName($out))（$($r.Objects) 个对象，$(Format-Size $r.Bytes)）"
        [Windows.MessageBox]::Show("已导出：`n$out`n`n$($r.Objects) 个对象 · $(Format-Size $r.Bytes)", 'SaveSync') | Out-Null
    } catch { $Bar.Visibility = 'Collapsed'; Show-Err $_.Exception.Message }
})

$win.FindName('BtnImportSaves').Add_Click({
    try {
        $f = Pick-OpenDialog '导入存档包' 'SaveSync 存档包 (*.gtasaves)|*.gtasaves|Zip (*.zip)|*.zip|所有文件 (*.*)|*.*'
        if (-not $f) { return }
        $meta = Read-SavePack $f
        $objs = ($meta.objects | ForEach-Object { "$($_.name)=v$($_.version)" }) -join '  '
        $pick = [Windows.MessageBox]::Show("包内容：$objs`n导出时间：$($meta.exportedAt)`n`n要导入到哪个目录？`n点「是」＝全部带存档的目录都导入，`n点「否」＝只导入上面指定的单个目录。", 'SaveSync — 导入存档', 'YesNoCancel', 'Question')
        if ($pick -eq 'Cancel') { return }
        $targets = @()
        if ($pick -eq 'Yes') {
            $targets = @($script:Rows | Where-Object { $_._s.HasSaves } | ForEach-Object { $_.Dir })
        } else {
            $name = [string]$PackSrcBox.SelectedItem
            $row = Get-RowByName $name
            if ($row) { $targets = @($row.Dir) }
        }
        if (-not $targets.Count) { [Windows.MessageBox]::Show('没有可导入的目标目录。','SaveSync') | Out-Null; return }
        $names = ($targets | ForEach-Object { [IO.Path]::GetFileName($_) }) -join "`n  "
        if ([Windows.MessageBox]::Show("确认导入到：`n  $names`n`n目标现存存档会整体备份成 saves.before-import-时间戳。", 'SaveSync — 确认', 'YesNo', 'Question') -ne 'Yes') { return }
        $Bar.Visibility = 'Visible'; $Bar.IsIndeterminate = $true
        foreach ($t in $targets) {
            $r = Import-SavePack $f $t
            Add-Log "导入存档 → $($r.Name)：$($r.Objects -join ' ')；备份 $(if ($r.Backup) { Split-Path $r.Backup -Leaf } else { '(原无存档)' })"
        }
        $Bar.Visibility = 'Collapsed'
        Refresh-All
        $PackInfo.Text = "已导入 $([IO.Path]::GetFileName($f)) → $($targets.Count) 个目录"
        [Windows.MessageBox]::Show('导入完成。','SaveSync') | Out-Null
    } catch { $Bar.Visibility = 'Collapsed'; Show-Err $_.Exception.Message }
})

$win.FindName('BtnExportKeys').Add_Click({
    try {
        $name = [string]$KeyPackSrcBox.SelectedItem
        $row = Get-RowByName $name
        if (-not $row) { [Windows.MessageBox]::Show('先选一个目录。','SaveSync') | Out-Null; return }
        $def = "$name-键位-$(Get-Date -Format 'yyyyMMdd-HHmm').gtakeys"
        $out = Pick-SaveDialog '导出键位包' 'SaveSync 键位包 (*.gtakeys)|*.gtakeys|JSON (*.json)|*.json' $def
        if (-not $out) { return }
        $pk = Export-KeySet @($row.Dir) $out $name
        $KeyPackInfo.Text = "$([IO.Path]::GetFileName($out))"
        Add-Log "导出键位包 $([IO.Path]::GetFileName($out))（$($pk.sources[0].entries.PSObject.Properties.Name.Count) 个动作）"
        [Windows.MessageBox]::Show("已导出：`n$out", 'SaveSync') | Out-Null
    } catch { Show-Err $_.Exception.Message }
})

$win.FindName('BtnImportKeys').Add_Click({
    try {
        $f = Pick-OpenDialog '导入键位包' 'SaveSync 键位包 (*.gtakeys)|*.gtakeys|JSON (*.json)|*.json|所有文件 (*.*)|*.*'
        if (-not $f) { return }
        $pk = Import-KeySet $f
        $s0 = $pk.sources[0]
        $dsts = Get-KeyDstRows
        if ($dsts.Count -lt 1) {
            $name = [string]$KeyPackSrcBox.SelectedItem
            $row = Get-RowByName $name
            if ($row) { $dsts = @([pscustomobject]@{ Dir = $row.Dir; Name = $row.Name }) }
        }
        if (-not $dsts.Count) { [Windows.MessageBox]::Show('先在「键位迁移」页勾选目标目录。','SaveSync') | Out-Null; return }
        $names = ($dsts | ForEach-Object { $_.Name }) -join "`n  "
        if ([Windows.MessageBox]::Show("把 $([IO.Path]::GetFileName($f)) 的键位写入：`n  $names", 'SaveSync — 导入键位', 'YesNo', 'Question') -ne 'Yes') { return }
        $entries = [ordered]@{}
        foreach ($p in $s0.entries.PSObject.Properties) { $entries[$p.Name] = @($p.Value) }
        $extra = [ordered]@{}
        if ($s0.extra) { foreach ($p in $s0.extra.PSObject.Properties) { $extra[$p.Name] = $p.Value } }
        foreach ($d in $dsts) {
            $dDir = $(if ($d.Dir) { $d.Dir } else { (Get-RowByName $d.Name).Dir })
            $r = Apply-KeySet $dDir $entries $extra
            Add-Log "导入键位 → $(Split-Path $dDir -Leaf)：$($r.Diffs.Count) 处改动"
        }
        Refresh-All
        [Windows.MessageBox]::Show('键位导入完成。','SaveSync') | Out-Null
    } catch { Show-Err $_.Exception.Message }
})

Refresh-All
Add-Log 'SaveSync 已启动'
[void]$win.ShowDialog()
# ===== 内联结束：gui.logic.ps1 =====
