param(
    [string]$InFile = '',
    [string]$ExeOut = '',
    [string]$Ps2ExeDir = ''
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path $here -Parent
if (-not $InFile)  { $InFile  = Join-Path $here 'SaveSync.ps1' }
if (-not $ExeOut)  { $ExeOut  = Join-Path $here 'SaveSync.exe' }

# PS2EXE 是打包工具，不进仓库。按顺序找：
#   1) -Ps2ExeDir 参数
#   2) 仓库上一级的 _private\ps2exe
#   3) 已安装的模块
if (-not $Ps2ExeDir) {
    $cand = Join-Path (Split-Path $root -Parent) '_private\ps2exe'
    if (Test-Path $cand) { $Ps2ExeDir = $cand }
}
if ($Ps2ExeDir) {
    $psd1 = Get-ChildItem $Ps2ExeDir -Recurse -Filter 'ps2exe.psd1' -ErrorAction SilentlyContinue |
            Sort-Object FullName -Descending | Select-Object -First 1
    if ($psd1) { Import-Module $psd1.FullName -Force }
}
if (-not (Get-Module ps2exe)) {
    $avail = Get-Module -ListAvailable ps2exe
    if ($avail) { Import-Module $avail[0].Path -Force }
}
if (-not (Get-Module ps2exe)) {
    throw '找不到 PS2EXE。请先执行：Save-Module ps2exe -Path <目录>，再用 -Ps2ExeDir 指向该目录'
}
Write-Output ('PS2EXE ' + (Get-Module ps2exe).Version)

# 目标机器只保证有 Windows PowerShell 5.1，所以打包前把 #requires -Version 7.0 去掉。
# 脚本本身没有用 PS7 专属语法（三元 / ?? / ?. / -Parallel 均未使用）。
$src = [System.IO.File]::ReadAllText($InFile)
$stripped = $src -replace '(?m)^\s*#requires\s+-Version\s+7\.0\s*\r?\n', ''
if ($stripped -ne $src) { Write-Output '已移除 #requires -Version 7.0（兼容 PowerShell 5.1）' }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ('SaveSync_pack_' + [guid]::NewGuid().ToString('N') + '.ps1')
[System.IO.File]::WriteAllText($tmp, $stripped, (New-Object System.Text.UTF8Encoding($true)))

try {
    Invoke-PS2EXE `
        -inputFile    $tmp `
        -outputFile   $ExeOut `
        -noConsole    $true `
        -title        'SaveSync — GTA6 存档 · 键位工具' `
        -description  'GTA6 larp 存档同步 / 键位迁移 / 导入导出' `
        -product      'SaveSync' `
        -company      'SaveSync' `
        -version      '2.0.0.0' `
        -copyright    'SNCL-1.0' `
        -STA          $true `
        -requireAdmin $false `
        -iconFile     (Join-Path $root 'assets\icon.ico')
} finally {
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}

if (Test-Path $ExeOut) {
    $f = Get-Item $ExeOut
    Write-Output ('已生成 {0}  {1:N0} 字节  {2}' -f $f.Name, $f.Length, $f.LastWriteTime)
} else { throw '打包失败：exe 未生成' }