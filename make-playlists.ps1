# Builds one "Artist - Title" list per folder. No installs needed (Windows PowerShell).
# Usage: right-click > Run with PowerShell, or:
#   powershell -ExecutionPolicy Bypass -File make-playlists.ps1 -Root "C:\Users\YOU\OneDrive (Norbot)\1 - DJ SETS\1 - DJ Archive"
param(
  [Parameter(Mandatory=$true)][string]$Root,
  [string]$Out = ".\playlists",
  [string[]]$Skip = @("0 - Mixes","0 - Playlists","1 - To sort")
)
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$ext = ".flac",".wav",".aiff",".mp3"
Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $Skip -notcontains $_.Name } | ForEach-Object {
  $name = $_.Name
  $tracks = Get-ChildItem -LiteralPath $_.FullName -Recurse -File |
    Where-Object { $ext -contains $_.Extension.ToLower() -and $_.BaseName -notmatch 'DownloadConflict' } |
    ForEach-Object { $_.BaseName -replace '^\d+[\s._-]+','' } | Sort-Object -Unique
  if ($tracks) {
    $safe = $name -replace '[\\/:*?"<>|]','_'
    $tracks | Set-Content -Encoding UTF8 -LiteralPath (Join-Path $Out "$safe.txt")
    "{0}: {1} tracks" -f $name, @($tracks).Count
  }
}
