#!/usr/bin/env pwsh
<#
.SYNOPSIS
Generates an XML-heavy scale-test fixture for the GitHub Copilot IntelliJ
plugin's bundled language server (`copilot-language-server`).

.DESCRIPTION
Writes a configurable number of XML files of a configurable size into
`src/xml/g<N>/doc-<I>.xml`, plus a root `pom.xml` so IntelliJ recognises
the directory as a Maven project. Used to reproduce memory pressure
in `copilot-language-server` on large repositories — see the README and
microsoft/copilot-intellij-feedback#1637.

Generation is parallelised via PowerShell 7+ runspaces; expect ~15-30
minutes for the default profile on a fast SSD.

.PARAMETER Files
Total number of XML files to generate. Default 20000.

The IntelliJ plugin caps the number of watched files it sends to the
language server at 20,000 per workspace, so values above 20,000 inflate
disk usage but do NOT increase the CLS-side payload.

.PARAMETER FileSizeKB
Per-file size in KiB. Default 200. Each file stays under
`maxIndexableFileSize` = 1.5 MiB (the CLS-side per-file cap), so any
value up to 1500 is meaningful.

.PARAMETER GroupCount
Number of `g<N>/` subdirectories to spread files across, so no single
directory has tens of thousands of children. Default 200.

.PARAMETER OutDir
Output directory. Default is the current directory. Existing files inside
will be overwritten EXCEPT for `README.md`, `LICENSE`, and `generate.ps1`,
which are treated as repo-owned.

.PARAMETER ThrottleLimit
Parallel-write concurrency. Defaults to logical CPU count.

.PARAMETER NoGit
Skip `git init`. Default is to initialise an empty repo (no commit).

.PARAMETER Force
Wipe `OutDir` of generated content before generating. Preserves `.git/`,
`README.md`, `LICENSE`, and `generate.ps1`.

.EXAMPLE
.\generate.ps1

.EXAMPLE
.\generate.ps1 -Files 10000 -FileSizeKB 100 -Force

.EXAMPLE
.\generate.ps1 -Files 20000 -FileSizeKB 512 -OutDir ..\fixture-bigger
#>
[CmdletBinding()]
param(
    [int]$Files = 50000,
    [int]$FileSizeKB = 100,
    [int]$GroupCount = 250,
    [string]$OutDir,
    [int]$ThrottleLimit = [Environment]::ProcessorCount,
    [switch]$NoGit,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

if (-not $OutDir) { $OutDir = (Get-Location).Path }
$rootDir = (Resolve-Path $OutDir -ErrorAction SilentlyContinue)
if (-not $rootDir) {
    $null = New-Item -ItemType Directory -Path $OutDir -Force
    $rootDir = (Resolve-Path $OutDir).Path
} else {
    $rootDir = $rootDir.Path
}

if ($Files -le 0)      { throw "Files must be positive (got $Files)" }
if ($FileSizeKB -le 0) { throw "FileSizeKB must be positive (got $FileSizeKB)" }
if ($GroupCount -le 0) { throw "GroupCount must be positive (got $GroupCount)" }
$bytesPerXml = $FileSizeKB * 1024

# Files we never touch, even with -Force (treated as repo-owned).
$preservedFiles = @('README.md', 'LICENSE', 'generate.ps1', '.gitignore')
$preservedDirs  = @('.git')

Write-Host ''
Write-Host "OutDir         : $rootDir"
Write-Host "Files          : $Files"
Write-Host "FileSizeKB     : $FileSizeKB (~$([math]::Round($Files * $bytesPerXml / 1GB, 2)) GB total)"
Write-Host "GroupCount     : $GroupCount"
Write-Host "ThrottleLimit  : $ThrottleLimit"
Write-Host "NoGit          : $NoGit"
Write-Host "Force          : $Force"
Write-Host ''

if ($Force) {
    Write-Host "Wiping generated content from $rootDir ..." -ForegroundColor Yellow
    Get-ChildItem -Path $rootDir -Force | ForEach-Object {
        if ($_.PSIsContainer) {
            if ($preservedDirs -notcontains $_.Name) { Remove-Item -Recurse -Force $_.FullName }
        } else {
            if ($preservedFiles -notcontains $_.Name) { Remove-Item -Force $_.FullName }
        }
    }
}

# ── prepare directories ──────────────────────────────────────────────────
$xmlRoot = Join-Path $rootDir 'src/xml'
0..($GroupCount - 1) | ForEach-Object {
    $null = New-Item -ItemType Directory -Path (Join-Path $xmlRoot "g$_") -Force
}

# ── parallel write ───────────────────────────────────────────────────────
$targets = 0..($Files - 1) | ForEach-Object {
    Join-Path $xmlRoot "g$($_ % $GroupCount)" "doc-$_.xml"
}

# Chunk into ThrottleLimit groups so each runspace amortises startup cost.
$chunks = New-Object 'System.Collections.Generic.List[object]'
$chunkSize = [math]::Ceiling($Files / $ThrottleLimit)
for ($i = 0; $i -lt $Files; $i += $chunkSize) {
    $end = [math]::Min($i + $chunkSize - 1, $Files - 1)
    $slice = ,@($targets[$i..$end])
    $chunks.Add($slice[0])
}

Write-Host "Writing $Files files (~$([math]::Round($bytesPerXml/1024,0)) KiB each) ..."
$sw = [Diagnostics.Stopwatch]::StartNew()

$chunks | ForEach-Object -Parallel {
    $bytes = $using:bytesPerXml
    foreach ($p in $_) {
        $idx = [int]([System.IO.Path]::GetFileNameWithoutExtension($p) -replace 'doc-','')
        $sb = [System.Text.StringBuilder]::new($bytes)
        [void]$sb.Append("<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<root id=`"$idx`">`n")
        $line = "  <e v=`"filler-entry-content-padding-the-file-out-to-a-realistic-config-document-$idx`"/>`n"
        while ($sb.Length -lt ($bytes - 20 - $line.Length)) { [void]$sb.Append($line) }
        [void]$sb.Append("</root>`n")
        [System.IO.File]::WriteAllText($p, $sb.ToString())
    }
} -ThrottleLimit $ThrottleLimit

$sw.Stop()
Write-Host ("Done in {0:N1}s ({1:N0} files/s)" -f $sw.Elapsed.TotalSeconds, ($Files / [math]::Max(1, $sw.Elapsed.TotalSeconds)))

# ── root pom.xml so IntelliJ treats this as a Maven project ──────────────
$pomPath = Join-Path $rootDir 'pom.xml'
@"
<?xml version="1.0" encoding="UTF-8"?>
<project xmlns="http://maven.apache.org/POM/4.0.0">
  <modelVersion>4.0.0</modelVersion>
  <groupId>repro.fixture</groupId>
  <artifactId>many-xml-files-fixture</artifactId>
  <version>1.0.0-SNAPSHOT</version>
  <packaging>jar</packaging>
</project>
"@ | Set-Content -Path $pomPath -Encoding utf8

# ── sentinel with the parameters used ────────────────────────────────────
$sentinel = Join-Path $rootDir '.fixture-ready'
@{
    files         = $Files
    fileSizeKB    = $FileSizeKB
    groupCount    = $GroupCount
    approxDiskGB  = [math]::Round($Files * $bytesPerXml / 1GB, 2)
    generatedAt   = (Get-Date).ToString('o')
} | ConvertTo-Json | Set-Content -Path $sentinel -Encoding utf8

# ── git init (no commit; we don't want a 5 GB .git store) ────────────────
if (-not $NoGit -and -not (Test-Path (Join-Path $rootDir '.git'))) {
    Push-Location $rootDir
    try {
        git init --quiet 2>&1 | Out-Null
    } finally { Pop-Location }
}

Write-Host ''
Write-Host "Fixture ready at: $rootDir" -ForegroundColor Green
Write-Host "Open it in IntelliJ IDEA: File - Open... - $rootDir"
