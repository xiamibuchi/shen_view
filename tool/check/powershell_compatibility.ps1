[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$files = @(& git -C $root ls-files -- '*.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Cannot list PowerShell scripts.' }
foreach ($relative in $files) {
  $path = Join-Path $root $relative
  $bytes = [IO.File]::ReadAllBytes($path)
  # PowerShell 5.1 otherwise uses the machine ANSI code page for non-ASCII text.
  $nonAscii = [Text.Encoding]::UTF8.GetString($bytes) -match '[^\x00-\x7F]'
  if ($nonAscii -and -not ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)) {
    throw "UTF-8 BOM required for Windows PowerShell 5.1: $relative"
  }
  $tokens = $null
  $errors = $null
  [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors) | Out-Null
  if ($errors.Count) { throw "Invalid PowerShell script: $relative`n$errors" }
}
. (Join-Path $root 'tool/paths.ps1')
if (-not (Get-FileHash -LiteralPath (Join-Path $root 'LICENSE') -Algorithm SHA256).Hash) {
  throw 'System hash module is unavailable after loading the shared build entry.'
}
$archiveTestRoot = Join-Path ([IO.Path]::GetTempPath()) ('shenview-archive-compat-' + [guid]::NewGuid().ToString('N'))
try {
  [IO.Directory]::CreateDirectory($archiveTestRoot) | Out-Null
  $sourceFile = Join-Path $archiveTestRoot 'file with spaces.txt'
  $zipFile = Join-Path $archiveTestRoot 'archive.zip'
  $extractRoot = Join-Path $archiveTestRoot 'extracted'
  [IO.File]::WriteAllText($sourceFile, 'archive compatibility')
  Compress-Archive -LiteralPath $sourceFile -DestinationPath $zipFile
  Expand-Archive -LiteralPath $zipFile -DestinationPath $extractRoot
  $extractedFile = Join-Path $extractRoot 'file with spaces.txt'
  if ([IO.File]::ReadAllText($extractedFile) -cne 'archive compatibility') {
    throw 'System archive module did not extract the expected content.'
  }
  [IO.File]::WriteAllText($extractedFile, 'replace this content')
  Expand-Archive -LiteralPath $zipFile -DestinationPath $extractRoot -Force
  if ([IO.File]::ReadAllText($extractedFile) -cne 'archive compatibility') {
    throw 'System archive module did not overwrite existing content.'
  }
} finally {
  if (Test-Path -LiteralPath $archiveTestRoot) {
    Remove-Item -LiteralPath $archiveTestRoot -Recurse -Force
  }
}
Write-Host "PowerShell $($PSVersionTable.PSVersion): $($files.Count) scripts passed."
