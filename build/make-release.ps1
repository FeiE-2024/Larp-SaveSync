param(
    [string]$Root,
    [string]$Version = '2.0.1',
    [string]$Exe
)
$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path $PSScriptRoot -Parent }
$dist = Join-Path $Root 'dist'
if (Test-Path $dist) { Remove-Item $dist -Recurse -Force }
New-Item -ItemType Directory -Force -Path $dist | Out-Null

$name = "SaveSync-v$Version-win-x64"
$stage = Join-Path $dist $name
New-Item -ItemType Directory -Force -Path $stage | Out-Null
$stamp = (Get-Date).Date

# 发布包：只放 exe + 许可 + 说明。源码在仓库 src\，不重复塞进包里
if (-not $Exe) {
    foreach ($c in @((Join-Path $Root 'build\SaveSync.exe'), (Join-Path $Root 'SaveSync.exe'))) {
        if (Test-Path $c) { $Exe = $c; break }
    }
}
if (-not $Exe -or -not (Test-Path $Exe)) {
    throw '找不到 SaveSync.exe。请用 -Exe <路径> 指定，或先执行 build\assemble.ps1 + build\make-exe.ps1 生成'
}
Copy-Item $Exe                             (Join-Path $stage 'SaveSync.exe') -Force
Copy-Item (Join-Path $Root 'README.md')    (Join-Path $stage 'README.md')    -Force
Copy-Item (Join-Path $Root 'LICENSE')      (Join-Path $stage 'LICENSE')      -Force

# 打包前把 stage 内所有时间统一成构建时间，避免 SHA256 随机漂移
Get-ChildItem $stage -Recurse -File | ForEach-Object { $_.LastWriteTime = $stamp }

$zip = Join-Path $dist "$name.zip"
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
Remove-Item $stage -Recurse -Force

$f = Get-Item $zip
Write-Output ("发布包 {0}  {1:N0} 字节" -f $f.Name, $f.Length)

$h = (Get-FileHash $zip -Algorithm SHA256).Hash
Write-Output ('SHA256 ' + $h)
Set-Content (Join-Path $dist 'SHA256SUMS.txt') ("$h  $name.zip") -Encoding ASCII
if (-not $ExeBytes) { $ExeBytes = (Get-Item $Exe).Length }
Write-Output ('EXEBYTES ' + $ExeBytes)

# 同步 README 里的两处尺寸：下载节「SaveSync.exe（N B）」与 zip 大小占位
$readme = Join-Path $Root 'README.md'
if (Test-Path $readme) {
    $rd = [IO.File]::ReadAllText($readme, [Text.Encoding]::UTF8)
    $new0 = [regex]::Replace($rd, '`SaveSync\.exe`（[\d,]+ B）', "``SaveSync.exe``（$('{0:N0}' -f $ExeBytes) B）")
    if ($new0 -ne $rd) { [IO.File]::WriteAllText($readme, $new0, (New-Object Text.UTF8Encoding($false))); Write-Output 'README exe 尺寸已更新' }
}
Write-Output '--- dist ---'
Get-ChildItem $dist | ForEach-Object { "{0,12}  {1}" -f $_.Length, $_.Name }