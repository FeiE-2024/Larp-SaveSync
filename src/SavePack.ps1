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
        # 平铺在 saves 根上的对象不算「没有存档」，Repair-SaveBox 会把它嵌进容器
        $flat = @($info.Junk | Where-Object { $_ -match '^[^\\]+~[0-9A-Fa-f]{8,}$' })
        if ($flat.Count -eq 0) {
            [void]$issues.Add('saves 里没有任何容器目录（0009000000000001）')
            $info.Issues = @($issues)
            return $info
        }
        [void]$issues.Add("saves 里没有容器目录，$($flat.Count) 个存档对象平铺在根上 —— 游戏找不到它们，点「修复保存存档」自动嵌入容器")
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
        # 平铺在 saves 根上的对象：位置错，但内容可以正常体检（Repair-SaveBox 会把它嵌进容器）
        $flatHint = $false
        if ($objDir.Parent -and $objDir.Parent.FullName.TrimEnd('\') -eq $saves.TrimEnd('\')) { $flatHint = $true }
        $tag = $(if ($flatHint) { '（平铺在 saves 根上，需嵌进容器）' } else { '' })
        if ($vers.Count -eq 0) {
            $info.Broken += $rel
            [void]$issues.Add("「$($objDir.Name)」下一个 vN 都没有$tag")
            continue
        }
        if ($vers.Count -gt 1) {
            $names = ($vers | Sort-Object { [int]$_.Name.Substring(1) } | ForEach-Object { $_.Name }) -join ', '
            $info.Multi += "$($objDir.Name)（$names）"
            [void]$issues.Add("「$($objDir.Name)」同时存在 $($vers.Count) 个版本（$names）—— 游戏会当成没有完整的提交版本$tag")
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
    # <名字>~<hash> 不是「杂物」，而是存档对象被平铺在了 saves 根上（游戏只认 saves\<16位容器ID>\<对象~hash>）。
    # 这类目录要嵌进唯一的容器 ID 目录里，绝不能搬走 —— 搬走就等于把玩家的全部存档搬没了。
    $objRe = '^[^\\]+~[0-9A-Fa-f]{8,}$'
    $flatObjs = @($before.Junk | Where-Object { $_ -match $objRe })
    $realJunk = @($before.Junk | Where-Object { $_ -notmatch $objRe })
    foreach ($nm in $realJunk) {
        $src = Join-Path $saves $nm
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $parent ("saves.junk-$stamp-" + $nm)
        $k = 1
        while (Test-Path -LiteralPath $dst) { $dst = Join-Path $parent ("saves.junk-$stamp-$k-" + $nm); $k++ }
        Move-Item -LiteralPath $src -Destination $dst -Force
        [void]$actions.Add("搬出杂物 → $(Split-Path $dst -Leaf)")
    }
    # 平铺对象：选一个容器 ID（优先已有的合法容器，其次全 0 容器），把对象目录移进去
    if ($flatObjs.Count -gt 0) {
        $cont = @(Get-ChildItem -LiteralPath $saves -Force -Directory -ErrorAction SilentlyContinue |
                  Where-Object { $_.Name -match '^[0-9A-Fa-f]{16}$' } |
                  Sort-Object { $_.Name } | Select-Object -First 1)
        if ($cont.Count -eq 0) {
            $cid = '0009000000000001'
            $cdir = Join-Path $saves $cid
            New-Item -ItemType Directory -Path $cdir -Force | Out-Null
            [void]$actions.Add("新建容器目录 $cid")
        } else {
            $cdir = $cont[0].FullName
        }
        foreach ($nm in $flatObjs) {
            $src = Join-Path $saves $nm
            if (-not (Test-Path -LiteralPath $src)) { continue }
            $dst = Join-Path $cdir $nm
            if (Test-Path -LiteralPath $dst) {
                # 容器里已有同名对象：只把源里缺的 vN 补进去
                foreach ($v in @(Get-ChildItem -LiteralPath $src -Directory -ErrorAction SilentlyContinue)) {
                    $vt = Join-Path $dst $v.Name
                    if (-not (Test-Path -LiteralPath $vt)) { Move-Item -LiteralPath $v.FullName -Destination $vt -Force }
                }
                Remove-Item -LiteralPath $src -Recurse -Force -ErrorAction SilentlyContinue
                [void]$actions.Add("$nm：并入容器 $(Split-Path $cdir -Leaf)（已有同名对象，只补缺版本）")
            } else {
                Move-Item -LiteralPath $src -Destination $dst -Force
                [void]$actions.Add("$nm：嵌进容器 $(Split-Path $cdir -Leaf)")
            }
        }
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
