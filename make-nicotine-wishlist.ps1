<#
Adds the tracks from not_in_dj_archive.csv to the Nicotine+ wishlist (the "autosearch" setting in its config).
Close Nicotine+ completely first. A backup of the config is made next to it (config.mybackup).

Dry run (changes nothing, shows what it would add):
  powershell -ExecutionPolicy Bypass -File .\make-nicotine-wishlist.ps1 -DryRun
Apply:
  powershell -ExecutionPolicy Bypass -File .\make-nicotine-wishlist.ps1
By default tracks that appear ONLY in the playlist named "90's Rave" are left out; add -IncludeRave to include them.
#>
param(
  [string]$Csv = (Join-Path $PSScriptRoot "not_in_dj_archive.csv"),
  [string]$Config = "$env:APPDATA\nicotine\config\config",
  [string]$ExcludeOnlyPlaylist = "90's Rave",
  [switch]$IncludeRave,
  [switch]$DryRun
)
$ErrorActionPreference = "Stop"
if (-not (Test-Path -LiteralPath $Csv)) { throw "CSV not found: $Csv (run compare-style-to-archive.ps1 first)" }
if (-not (Test-Path -LiteralPath $Config -PathType Leaf)) { throw "Config file not found: $Config" }
if (-not $DryRun -and (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*nicotine*" })) {
  throw "Nicotine+ is running. Quit it completely (including the tray icon) and run this again."
}

function Clean([string]$s) {
  $s = $s -replace '(?i)\b(feat|ft|featuring)\.?\b.*?(?=\s-\s|$)',''
  $s = $s -replace '["“”\(\)\[\]]',' '
  return $s
}
function Make-Term([string]$artist,[string]$title) {
  $a = Clean (($artist -split ',')[0])
  $t = Clean $title
  $t = $t -replace '(?i)\b(original|extended|radio|edit|mix|version|remastered|remaster|club|album|single|instrumental|vocal|\d{4}|12|7)\b',' '
  $t = $t -replace '\s-\s',' '
  $s = "$a $t"
  $s = $s -replace "[^\w\s']",' '
  return (($s -replace '\s+',' ').Trim())
}

$utf8 = New-Object Text.UTF8Encoding $false
$lines = [IO.File]::ReadAllLines($Config, $utf8)
$idx = -1; for ($i=0; $i -lt $lines.Count; $i++) { if ($lines[$i] -like 'autosearch = *') { $idx = $i; break } }
if ($idx -lt 0) { throw "No 'autosearch = ' line found in $Config" }
$line = $lines[$idx].TrimEnd()
if (-not $line.EndsWith(']')) { throw "Unexpected autosearch format." }

# existing wishlist entries (to avoid duplicates)
$have = @{}
[regex]::Matches($line, "'((?:[^'\\]|\\.)*)'|""((?:[^""\\]|\\.)*)""") | ForEach-Object {
  $v = if ($_.Groups[1].Success) { $_.Groups[1].Value } else { $_.Groups[2].Value }
  $have[$v.ToLower()] = 1
}
$existingCount = $have.Count

$add = New-Object System.Collections.ArrayList
$skippedRave = 0
foreach ($r in (Import-Csv -LiteralPath $Csv -Encoding UTF8)) {
  $pls = @($r.style_playlist -split ';' | ForEach-Object { $_.Trim() })
  if (-not $IncludeRave -and (@($pls | Where-Object { $_ -ne $ExcludeOnlyPlaylist }).Count -eq 0)) { $skippedRave++; continue }
  $t = Make-Term $r.artist $r.title
  if (-not $t -or $have.ContainsKey($t.ToLower())) { continue }
  $have[$t.ToLower()] = 1
  [void]$add.Add($t)
}
Write-Host "Existing wishlist entries : $existingCount"
Write-Host "New entries to add        : $($add.Count)"
Write-Host "Skipped (only in '$ExcludeOnlyPlaylist'): $skippedRave"
Write-Host "First few: " ($add | Select-Object -First 5 | ForEach-Object { "'$_'" }) -Separator "  "
if ($DryRun) { Write-Host "`nDry run - nothing changed."; return }
if (-not $add.Count) { Write-Host "Nothing to add."; return }

Copy-Item -LiteralPath $Config "$Config.mybackup" -Force
$items = $add | ForEach-Object { if ($_.Contains("'")) { '"' + $_ + '"' } else { "'" + $_ + "'" } }
$sep = if ($line -match '\[\s*\]$') { '' } else { ', ' }
$lines[$idx] = $line.Substring(0, $line.Length - 1) + $sep + ($items -join ', ') + ']'
[IO.File]::WriteAllLines($Config, $lines, $utf8)
Write-Host "`nDone. Backup: $Config.mybackup  - start Nicotine+ and open the Wishlist to check."
