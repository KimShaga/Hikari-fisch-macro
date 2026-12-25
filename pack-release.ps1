#Requires -Version 5.1
<#
.SYNOPSIS
  Pack the current working tree, including new modules, into a source release.
.DESCRIPTION
  Uses version.txt for the release name and checks the in-app changelog.
  Leaves personal AppData untouched. By default the ZIP is next to the project.
#>
[CmdletBinding()]
param(
    [switch]$SkipWipe,  # Retained for existing callers. No settings are erased.
    [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$ProjectRoot = $PSScriptRoot
$FolderName = Split-Path -Leaf $ProjectRoot
$Version = (Get-Content -LiteralPath (Join-Path $ProjectRoot 'version.txt') -Raw -Encoding UTF8).Trim()
if ($Version -cnotmatch '^v\d+\.\d+\.\d+$') {
    throw 'Expected vMAJOR.MINOR.PATCH in version.txt'
}
$History = Get-Content -LiteralPath (Join-Path $ProjectRoot 'shared\HikariChangelog.ahk') -Raw -Encoding UTF8
$Latest = [regex]::Match($History, '(?m)^\s*"(v\d+\.\d+\.\d+)\s').Groups[1].Value
if ($Latest -cne $Version) {
    throw "Changelog header ($Latest) and version.txt ($Version) must agree."
}
if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Split-Path -Parent $ProjectRoot
}
$OutDir = (Resolve-Path -LiteralPath $OutDir).ProviderPath
$ZipPath = Join-Path $OutDir ("{0} {1}.zip" -f $FolderName, $Version)
$FixedTime = [DateTimeOffset]::new(1980, 1, 1, 0, 0, 0, [TimeSpan]::Zero)

# Ship runtime data and test fixtures explicitly. Do not collect a developer's
# settings, .env files, dumps, backups, or ZIPs from earlier releases.
$Files = [Collections.Generic.SortedDictionary[string,string]]::new([StringComparer]::Ordinal)
foreach ($File in 'Main_fisch.ahk','version.txt','README.md','LICENSE','NOTICE','pack-release.bat','pack-release.ps1','START-HERE.txt') {
    $Source = Get-Item -LiteralPath (Join-Path $ProjectRoot $File)
    if ($Source.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked source: $File" }
    $Files.Add($File, $Source.FullName)
}
$Patterns = @{
    images   = '\.png$'
    library  = '\.ahk$'
    shared   = '\.ahk$'
    ui       = '\.ahk$'
    settings = '^settings/(offsets\.json|resilience\.tsv|[^/]+\.md)$'
    tools    = '^tools/[^/]+\.(py|ahk)$'
    tests    = '^tests/([^/]+\.(ahk|ps1|md|png)|fixtures/([^/]+\.(txt|csv)|cinder-boots\.zip))$'
}
foreach ($Dir in $Patterns.Keys) {
    $SourceDir = Get-Item -LiteralPath (Join-Path $ProjectRoot $Dir)
    if ($SourceDir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked folder: $Dir" }
    foreach ($File in (Get-ChildItem -LiteralPath $SourceDir.FullName -Recurse -File)) {
        $Rel = $File.FullName.Substring($ProjectRoot.Length+1).Replace('\','/')
        if ($Rel -match '(^|/)(\.|__pycache__/|node_modules/|backups?/|bin/|obj/)' -or $Rel -notmatch $Patterns[$Dir]) { continue }
        if ($File.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked source: $Rel" }
        $Files.Add($Rel, $File.FullName)
    }
}
foreach ($Required in 'settings/offsets.json','settings/resilience.tsv','shared/Fish.ahk','ui/Gui.ahk','library/JSON.ahk') {
    if (!$Files.ContainsKey($Required)) { throw "Missing release file: $Required" }
}

# Build before replacing an existing archive. Only the member timestamps are
# normalized so Windows Explorer still shows when this ZIP was created.
Add-Type -AssemblyName System.IO.Compression
$Buffer = [IO.MemoryStream]::new()
try {
    $Archive = [IO.Compression.ZipArchive]::new($Buffer, [IO.Compression.ZipArchiveMode]::Create, $true, [Text.UTF8Encoding]::new($false))
    try {
        foreach ($Item in $Files.GetEnumerator()) {
            $Entry = $Archive.CreateEntry("$FolderName/$($Item.Key)", [IO.Compression.CompressionLevel]::Optimal)
            $Entry.LastWriteTime = $FixedTime
            $Target = $Entry.Open()
            try {
                $InputStream = [IO.File]::OpenRead($Item.Value)
                try { $InputStream.CopyTo($Target) } finally { $InputStream.Dispose() }
            } finally { $Target.Dispose() }
        }
    } finally { $Archive.Dispose() }
    $Buffer.Position = 0
    $Check = [IO.Compression.ZipArchive]::new($Buffer, [IO.Compression.ZipArchiveMode]::Read, $true)
    try {
        if ($Check.Entries.Count -ne $Files.Count) { throw 'Unexpected ZIP entry count' }
        foreach ($Entry in $Check.Entries) {
            $Rel = $Entry.FullName.Substring($FolderName.Length+1)
            if (!$Files.ContainsKey($Rel) -or $Entry.Length -ne (Get-Item -LiteralPath $Files[$Rel]).Length) {
                throw "Unexpected release entry: $Rel"
            }
        }
    } finally { $Check.Dispose() }
    if ((Test-Path -LiteralPath $ZipPath) -and ((Get-Item -LiteralPath $ZipPath).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Refusing to overwrite a linked archive.'
    }
    [IO.File]::WriteAllBytes($ZipPath, $Buffer.ToArray())
} finally { $Buffer.Dispose() }
Write-Host ("{0} ({1:N0} bytes, {2} files)" -f $ZipPath, (Get-Item -LiteralPath $ZipPath).Length, $Files.Count)
$Hasher = [Security.Cryptography.SHA256]::Create()
try {
    $SavedZip = [IO.File]::OpenRead($ZipPath)
    try { $Digest = $Hasher.ComputeHash($SavedZip) } finally { $SavedZip.Dispose() }
} finally { $Hasher.Dispose() }
Write-Host ("SHA256 {0}" -f [BitConverter]::ToString($Digest).Replace('-', ''))
