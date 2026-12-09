<#
Which tracks in my "My Style" playlists are NOT in my "DJ Archive - ..." playlists?
Spotify's API can't read library folders, so the script lists your playlists and you pick the My Style ones by number.

Run:
  powershell -ExecutionPolicy Bypass -File .\compare-style-to-archive.ps1 -ClientId YOUR_ID
Output (next to the script): not_in_dj_archive.csv
#>
param(
  [Parameter(Mandatory=$true)][string]$ClientId,
  [string]$ArchivePrefix = "DJ Archive - ",
  [string]$StyleList   # optional text file: one My Style playlist name per line
)
$ErrorActionPreference = "Stop"
$redirect = "http://127.0.0.1:8888/callback"
$outFile = Join-Path $PSScriptRoot "not_in_dj_archive.csv"

# ---------- Spotify login (PKCE, no secret) ----------
function B64Url([byte[]]$b){ [Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_') }
$verifier = B64Url ([byte[]](1..64 | ForEach-Object { Get-Random -Max 256 }))
$challenge = B64Url ([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($verifier)))
$scope = [uri]::EscapeDataString("playlist-read-private playlist-read-collaborative")
$authUrl = "https://accounts.spotify.com/authorize?client_id=$ClientId&response_type=code&redirect_uri=$([uri]::EscapeDataString($redirect))&scope=$scope&code_challenge_method=S256&code_challenge=$challenge"
$listener = [Net.HttpListener]::new(); $listener.Prefixes.Add("http://127.0.0.1:8888/"); $listener.Start()
Start-Process $authUrl
Write-Host "Approve access in the browser window that just opened..."
$ctx = $listener.GetContext()
$code = $ctx.Request.QueryString["code"]
$msg = [Text.Encoding]::UTF8.GetBytes("<h3>Done - you can close this tab.</h3>")
$ctx.Response.OutputStream.Write($msg,0,$msg.Length); $ctx.Response.Close(); $listener.Stop()
if (-not $code) { throw "No authorisation code received." }
$tok = Invoke-RestMethod -Method Post -Uri "https://accounts.spotify.com/api/token" -Body @{
  client_id=$ClientId; grant_type="authorization_code"; code=$code; redirect_uri=$redirect; code_verifier=$verifier }
$script:token = $tok.access_token
$script:refresh = $tok.refresh_token

function Api([string]$Path) {
  $uri = if ($Path -like "http*") { $Path } else { "https://api.spotify.com/v1$Path" }
  for ($try=0; $try -lt 6; $try++) {
    try { return Invoke-RestMethod -Method Get -Uri $uri -Headers @{ Authorization="Bearer $script:token" } }
    catch {
      $r = $_.Exception.Response; $c = if ($r) { [int]$r.StatusCode } else { 0 }
      if ($c -eq 429) { $w = 5; try { $w = [int]$r.Headers["Retry-After"] + 1 } catch {}; Start-Sleep $w; continue }
      if ($c -ge 500 -and $c -le 599) { Start-Sleep (5 * ($try + 1)); continue }
      if ($c -eq 401 -and $script:refresh) {
        $t = Invoke-RestMethod -Method Post -Uri "https://accounts.spotify.com/api/token" -Body @{ client_id=$ClientId; grant_type="refresh_token"; refresh_token=$script:refresh }
        $script:token = $t.access_token; continue }
      throw
    }
  }
  throw "Spotify API kept failing for $uri"
}

function Norm([string]$artist,[string]$title) {
  $a = ($artist -split ',')[0]
  $s = "$a $title".ToLower() -replace '\(.*?\)|\[.*?\]','' -replace 'feat\.?|ft\.?','' -replace '[^\p{L}\p{N}]',''
  return $s
}
function Get-PlaylistTracks([string]$id) {
  $out = New-Object System.Collections.ArrayList
  $next = "/playlists/$id/items?limit=100"
  while ($next) {
    try { $pg = Api $next } catch { if ($next -like "*/items*") { $next = $next -replace '/items','/tracks'; $pg = Api $next } else { throw } }
    foreach ($it in $pg.items) {
      $t = if ($it.track) { $it.track } elseif ($it.item) { $it.item } else { $null }
      if ($t -and $t.uri -like "spotify:track:*") { [void]$out.Add($t) }
    }
    $next = $pg.next
  }
  return $out
}

# ---------- list playlists ----------
$all = New-Object System.Collections.ArrayList
$next = "/me/playlists?limit=50"
while ($next) { $pg = Api $next; foreach ($p in $pg.items) { if ($p) { [void]$all.Add($p) } }; $next = $pg.next }
$archive = @($all | Where-Object { $_.name -like "$ArchivePrefix*" })
$others = @($all | Where-Object { $_.name -notlike "$ArchivePrefix*" })
Write-Host "`nFound $($archive.Count) '$ArchivePrefix' playlists and $($others.Count) other playlists.`n"
if (-not $archive.Count) { throw "No playlists start with '$ArchivePrefix'. Run folders-to-spotify.ps1 first." }
for ($i=0; $i -lt $others.Count; $i++) { "{0,3}  {1}" -f ($i+1), $others[$i].name }
$pick = New-Object System.Collections.ArrayList
if ($StyleList) {
  # match names from the file (ignoring case, spaces and punctuation)
  $N = { param($s) ($s.ToLower() -replace '[^\p{L}\p{N}]','') }
  $wanted = @(Get-Content -LiteralPath $StyleList | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
  foreach ($w in $wanted) {
    $hits = @(0..($others.Count-1) | Where-Object { (& $N $others[$_].name) -eq (& $N $w) })
    if ($hits.Count) { $hits | ForEach-Object { [void]$pick.Add($_+1) } }
    else { Write-Host "   NOT FOUND in your Spotify library: $w" }
  }
  Write-Host "`nUsing $($pick.Count) playlists from $StyleList"
} else {
$ans = Read-Host "`nType the numbers of your My Style playlists (e.g. 3,5,10-12) OR a word in their names (e.g. style)"
if ($ans -match '[^\d,\s\-]') {
  # text -> match playlist names containing any of the comma-separated words
  $words = @($ans -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  for ($i=0; $i -lt $others.Count; $i++) {
    foreach ($w in $words) { if ($others[$i].name -like "*$w*") { [void]$pick.Add($i+1); break } }
  }
  Write-Host "Matched: " ($pick | ForEach-Object { $others[$_-1].name }) -Separator "`n   "
  $ok = Read-Host "Use these? (y/n)"
  if ($ok -ne 'y') { throw "Cancelled." }
} else {
  foreach ($part in ($ans -split '[,\s]+' | Where-Object { $_ })) {
    if ($part -match '^(\d+)-(\d+)$') { $Matches[1]..$Matches[2] | ForEach-Object { [void]$pick.Add([int]$_) } }
    elseif ($part -match '^\d+$') { [void]$pick.Add([int]$part) }
  }
}
}
$style = @($pick | Sort-Object -Unique | Where-Object { $_ -ge 1 -and $_ -le $others.Count } | ForEach-Object { $others[$_-1] })
if (-not $style.Count) { throw "No valid playlists chosen." }

# ---------- build archive lookup ----------
$haveUri = @{}; $haveIsrc = @{}; $haveNorm = @{}
foreach ($pl in $archive) {
  Write-Host "Reading archive: $($pl.name)"
  foreach ($t in (Get-PlaylistTracks $pl.id)) {
    $haveUri[$t.uri] = 1
    if ($t.external_ids.isrc) { $haveIsrc[$t.external_ids.isrc] = 1 }
    $haveNorm[(Norm $t.artists[0].name $t.name)] = 1
  }
}
Write-Host "Archive holds $($haveUri.Count) distinct tracks.`n"

# ---------- compare ----------
$missing = @{}
foreach ($pl in $style) {
  $n = 0
  foreach ($t in (Get-PlaylistTracks $pl.id)) {
    $isrc = $t.external_ids.isrc
    if ($haveUri.ContainsKey($t.uri) -or ($isrc -and $haveIsrc.ContainsKey($isrc)) -or $haveNorm.ContainsKey((Norm $t.artists[0].name $t.name))) { continue }
    if (-not $missing.ContainsKey($t.uri)) {
      $missing[$t.uri] = [pscustomobject]@{
        artist = ($t.artists | ForEach-Object { $_.name }) -join ", "
        title = $t.name
        style_playlist = $pl.name
        link = "https://open.spotify.com/track/" + ($t.uri -replace 'spotify:track:','')
      }
      $n++
    } else { $missing[$t.uri].style_playlist += "; " + $pl.name }
  }
  Write-Host ("{0}: {1} not in archive" -f $pl.name, $n)
}
$rows = $missing.Values | Sort-Object artist, title
$rows | Export-Csv -NoTypeInformation -Encoding UTF8 $outFile
Write-Host "`n$($rows.Count) tracks in My Style are not in the DJ Archive -> $outFile"
