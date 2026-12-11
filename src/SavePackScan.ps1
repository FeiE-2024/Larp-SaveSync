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