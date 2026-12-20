$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$baseDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$moduleDir = Join-Path $baseDir 'module'
$outZip = Join-Path $baseDir 'Sms-Call-Bark-v2.0.0.zip'

if (Test-Path $outZip) { Remove-Item -Force $outZip }

$fs = [System.IO.File]::Open($outZip, [System.IO.FileMode]::Create)
$zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    $files = Get-ChildItem -Path $moduleDir -File -Recurse | Sort-Object FullName
    foreach ($f in $files) {
        $rel = $f.FullName.Substring($moduleDir.Length + 1).Replace('\', '/')
        $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        # Strip UTF-8 BOM if present and normalize CRLF -> LF
        if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) {
            $text = $text.Substring(1)
        }
        $text = $text.Replace("`r`n", "`n")
        $outBytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($text)

        $entry = $zip.CreateEntry($rel, [System.IO.Compression.CompressionLevel]::Optimal)
        $stream = $entry.Open()
        try {
            $stream.Write($outBytes, 0, $outBytes.Length)
        } finally {
            $stream.Close()
        }
    }
} finally {
    $zip.Dispose()
    $fs.Close()
}

$size = (Get-Item $outZip).Length
Write-Output "Built $outZip ($size bytes)"
