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
$__modRoot = $PSScriptRoot
if (-not $__modRoot) {
    # PS2EXE / runspace 宿主下 $PSScriptRoot 和 $MyInvocation.MyCommand.Path 都是空的，
    # 必须先判空再调 Split-Path —— Split-Path -Parent $null 会抛异常，把整块模块加载炸掉。
    $__selfPath = $null
    try { $__selfPath = $MyInvocation.MyCommand.Path } catch { }
    if ($__selfPath) {
        try { $__modRoot = Split-Path -Parent $__selfPath } catch { $__modRoot = $null }
    }
}
foreach ($__m in @('KeyMap.ps1', 'SavePack.ps1', 'SavePackScan.ps1')) {
    if (-not $__modRoot) { break }
    $__p = Join-Path $__modRoot $__m
    if (Test-Path -LiteralPath $__p) { . $__p }
}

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
. (Join-Path $PSScriptRoot 'gui.xaml.ps1')
. (Join-Path $PSScriptRoot 'gui.logic.ps1')