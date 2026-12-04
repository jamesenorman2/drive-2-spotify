<#
Lists the tracks in each folder that were NOT matched on Spotify (so not added to its playlist).
Uses match_cache.json from folders-to-spotify.ps1 - no Spotify login, no searching.
Tracks never searched yet (folder not processed) are marked "not searched yet".

Run:
  powershell -ExecutionPolicy Bypass -File .\list-unmatched.ps1 -Root "$env:USERPROFILE\OneDrive\1 - DJ SETS\1 - DJ Archive"
Output: unmatched_by_playlist.csv (also printed on screen)
#>
param(
  [Parameter(Mandatory=$true)][string]$Root,
  [string[]]$Skip = @("0 - Mixes","0 - Playlists","0 - To sort","1 - To sort"),
  [string]$Prefix = "DJ Archive - "
)
$Skip = @($Skip | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$cacheFile = Join-Path $PSScriptRoot "match_cache.json"
if (-not (Test-Path $cacheFile)) { throw "match_cache.json not found next to this script. Run folders-to-spotify.ps1 first." }
$cache = @{}
(Get-Content $cacheFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $cache[$_.Name] = $_.Value }
$exts = ".flac",".wav",".aiff",".mp3",".m4a"
$rows = New-Object System.Collections.ArrayList

Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $Skip -notcontains $_.Name } | ForEach-Object {
  $folder = $_.Name
  $names = Get-ChildItem -LiteralPath $_.FullName -Recurse -File |
    Where-Object { $exts -contains $_.Extension.ToLower() -and $_.BaseName -notmatch 'DownloadConflict' } |
    ForEach-Object { $_.BaseName -replace '^\d+[\s._-]+','' } | Sort-Object -Unique
  foreach ($n in $names) {
    if (-not $cache.ContainsKey($n)) { [void]$rows.Add([pscustomobject]@{ playlist="$Prefix$folder"; track=$n; status="not searched yet" }) }
    elseif (-not $cache[$n]) { [void]$rows.Add([pscustomobject]@{ playlist="$Prefix$folder"; track=$n; status="no Spotify match" }) }
  }
}
$out = Join-Path $PSScriptRoot "unmatched_by_playlist.csv"
$rows | Export-Csv -NoTypeInformation -Encoding UTF8 $out
$rows | Group-Object playlist | ForEach-Object {
  "`n== {0}  ({1} not added)" -f $_.Name, $_.Count
  $_.Group | ForEach-Object { "   [{0}] {1}" -f $_.status, $_.track }
}
"`n{0} tracks in total -> {1}" -f $rows.Count, $out
