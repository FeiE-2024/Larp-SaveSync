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