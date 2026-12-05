<#
Folders of music -> Spotify playlists. Windows PowerShell, nothing to install.

One-time setup:
 1. https://developer.spotify.com/dashboard -> Create app.
    Redirect URI: http://127.0.0.1:8888/callback   (tick "Web API")
 2. Copy the app's Client ID (no secret needed).

Run (dry run first - matches only, creates nothing):
  powershell -ExecutionPolicy Bypass -File folders-to-spotify.ps1 `
    -ClientId YOUR_ID -Root "$env:USERPROFILE\OneDrive (Norbot)\1 - DJ SETS\1 - DJ Archive" -DryRun -Only "Dream House"
Then drop -DryRun / -Only.
Outputs next to the script: match_cache.json, missing.csv
#>
param(
  [Parameter(Mandatory=$true)][string]$ClientId,
  [Parameter(Mandatory=$true)][string]$Root,
  [string[]]$Only,
  [string[]]$Skip = @("0 - Mixes","0 - Playlists","1 - To sort"),
  [string]$Prefix = "DJ Archive - ",
  [int]$DelayMs = 1500,
  [int]$MaxSearches = 0,   # 0 = no limit. Stop cleanly after this many new tracks searched (e.g. 400).
  [switch]$Public,
  [switch]$DryRun
)
$ErrorActionPreference = "Stop"
# With "powershell -File", comma lists arrive as one string - split them.
$Skip = @($Skip | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($Only) { $Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
$redirect = "http://127.0.0.1:8888/callback"
$cacheFile = Join-Path $PSScriptRoot "match_cache.json"
$missingFile = Join-Path $PSScriptRoot "missing.csv"
$exts = ".flac",".wav",".aiff",".mp3",".m4a"

# ---------- Spotify login (PKCE, no secret) ----------
function B64Url([byte[]]$b){ [Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_') }
$verifier = B64Url ([byte[]](1..64 | ForEach-Object { Get-Random -Max 256 }))
$challenge = B64Url ([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes($verifier)))
$scope = [uri]::EscapeDataString("playlist-modify-private playlist-modify-public playlist-read-private")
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

function Api([string]$Method,[string]$Path,$Body=$null,[hashtable]$Query=@{}) {
  $uri = if ($Path -like "http*") { $Path } else { "https://api.spotify.com/v1$Path" }
  if ($Query.Count) { $uri += "?" + (($Query.GetEnumerator() | ForEach-Object { "$($_.Key)=$([uri]::EscapeDataString([string]$_.Value))" }) -join "&") }
  for ($try=0; $try -lt 6; $try++) {
    try {
      $p = @{ Method=$Method; Uri=$uri; Headers=@{ Authorization="Bearer $script:token" } }
      if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json -Depth 5); $p.ContentType = "application/json" }
      return Invoke-RestMethod @p
    } catch {
      $r = $_.Exception.Response; $code = if ($r) { [int]$r.StatusCode } else { 0 }
      if ($code -eq 429) {
        $w = 5; try { $w = [int]$r.Headers["Retry-After"] + 1 } catch {}
        Write-Host ("   rate-limited by Spotify - waiting {0}s (about {1} min)..." -f $w, [math]::Ceiling($w/60))
        if ($w -gt 900) { throw "Spotify asked us to wait $([math]::Ceiling($w/60)) minutes. Stop now (Ctrl+C) and re-run later; progress is saved." }
        Start-Sleep $w; continue }
      if ($code -ge 500 -and $code -le 599) {
        $w = 5 * ($try + 1)
        Write-Host "   Spotify server error $code - retrying in ${w}s..."
        Start-Sleep $w; continue }
      if ($code -eq 401 -and $script:refresh) {
        $t = Invoke-RestMethod -Method Post -Uri "https://accounts.spotify.com/api/token" -Body @{ client_id=$ClientId; grant_type="refresh_token"; refresh_token=$script:refresh }
        $script:token = $t.access_token; continue }
      throw
    }
  }
  throw "Spotify API kept failing for $uri"
}

# ---------- matching ----------
function Find-Track([string]$name) {
  $artist = $null; $title = $name
  if ($name -match '^(.+?)\s+-\s+(.+)$') { $artist = $Matches[1]; $title = $Matches[2] }
  $clean = ($title -replace '\s*[\(\[].*?[\)\]]','' -replace '\s*-\s*(Original|Extended).*$','').Trim()
  $queries = @()
  if ($artist) {
    $a = ($artist -split '\s*(?:feat\.?|ft\.?|;|,|&)\s*')[0]
    $queries += "track:`"$clean`" artist:`"$a`""
    $queries += "$a $clean"
  } else {
    $queries += $clean
  }
  foreach ($q in $queries) {
    $r = Api GET "/search" -Query @{ q=$q; type="track"; limit=1 }
    if ($r.tracks.items.Count) { return $r.tracks.items[0].uri }
  }
  return $null
}

$script:searched = 0
$cache = @{}
if (Test-Path $cacheFile) { (Get-Content $cacheFile -Raw | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $cache[$_.Name] = $_.Value } }
$missing = New-Object System.Collections.ArrayList

# ---------- one playlist per folder ----------
$me = Api GET "/me"
$existing = @{}
$next = "/me/playlists?limit=50"
while ($next) { $pg = Api GET $next; $pg.items | ForEach-Object { if ($_) { $existing[$_.name] = $_.id } }; $next = $pg.next }

Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $Skip -notcontains $_.Name } | ForEach-Object {
  $folder = $_.Name
  if ($Only -and -not ($Only | Where-Object { $folder -like "*$_*" })) { return }
  $names = Get-ChildItem -LiteralPath $_.FullName -Recurse -File |
    Where-Object { $exts -contains $_.Extension.ToLower() -and $_.BaseName -notmatch 'DownloadConflict' } |
    ForEach-Object { $_.BaseName -replace '^\d+[\s._-]+','' } | Sort-Object -Unique
  if (-not $names) { return }
  Write-Host "`n== $folder ($(@($names).Count) tracks)"
  $uris = New-Object System.Collections.ArrayList
  foreach ($n in $names) {
    if (-not $cache.ContainsKey($n)) {
      if ($MaxSearches -gt 0 -and $script:searched -ge $MaxSearches) {
        Write-Host "`nReached -MaxSearches ($MaxSearches). Stopping cleanly; progress is saved. Run again later (e.g. tomorrow) to continue."
        exit 0
      }
      $script:searched++
      $cache[$n] = Find-Track $n
      Start-Sleep -Milliseconds $DelayMs
      $cache | ConvertTo-Json | Set-Content -Encoding UTF8 $cacheFile
    }
    if ($cache[$n]) { if (-not $uris.Contains($cache[$n])) { [void]$uris.Add($cache[$n]) } }
    else { [void]$missing.Add([pscustomobject]@{ playlist=$folder; track=$n }) }
  }
  Write-Host "   matched $($uris.Count)/$(@($names).Count)"
  if ($DryRun -or -not $uris.Count) { return }
  $plName = "$Prefix$folder"
  if ($existing.ContainsKey($plName)) {
    $id = $existing[$plName]; $have = @{}
    $nx = "/playlists/$id/items?limit=100"
    while ($nx) {
      try { $pg = Api GET $nx }
      catch { if ($nx -like "*/items*") { $nx = $nx -replace '/items','/tracks'; $pg = Api GET $nx } else { throw } }
      foreach ($it in $pg.items) {
        $t = if ($it.track) { $it.track } elseif ($it.item) { $it.item } else { $null }
        if ($t) { $have[$t.uri] = 1 }
      }
      $nx = $pg.next
    }
    $uris = [Collections.ArrayList]@($uris | Where-Object { -not $have.ContainsKey($_) })
  } else {
    $id = (Api POST "/me/playlists" @{ name=$plName; public=[bool]$Public }).id
    $existing[$plName] = $id
  }
  for ($i=0; $i -lt $uris.Count; $i+=100) {
    $chunk = @($uris[$i..([Math]::Min($i+99,$uris.Count-1))])
    try { [void](Api POST "/playlists/$id/items" @{ uris=$chunk }) }
    catch { [void](Api POST "/playlists/$id/tracks" @{ uris=$chunk }) }
  }
  Write-Host "   added $($uris.Count) tracks"
}
if ($missing.Count) { $missing | Export-Csv -NoTypeInformation -Encoding UTF8 $missingFile; Write-Host "`n$($missing.Count) unmatched tracks -> $missingFile" }
Write-Host "`nDone."
