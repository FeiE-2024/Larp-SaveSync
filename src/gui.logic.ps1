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

# 数据刷新后自动选中第一行，方便直接按「打开存档目录」等按钮
function Select-FirstRow([System.Windows.Controls.DataGrid]$grid) {
    if (-not $grid) { return }
    try {
        if ($grid.Items.Count -gt 0) {
            $grid.SelectedIndex = 0
            $grid.ScrollIntoView($grid.Items[0])
        }
    } catch { }
}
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
    Select-FirstRow $GridDiff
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
    Select-FirstRow $GridKeyDiff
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

    Select-FirstRow $GridDirs
    Select-FirstRow $GridKeySrc
    Select-FirstRow $GridKeyDst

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
