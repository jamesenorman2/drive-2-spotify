# Running this with Claude Code on your PC

Claude Code on your own computer can see your OneDrive folder, run the script and fix errors for you.

## Install (Windows)

1. Install Node.js LTS from https://nodejs.org
2. In PowerShell: `npm install -g @anthropic-ai/claude-code`
   (or use the Claude desktop app's Code tab, or follow https://code.claude.com/docs)
3. Get the repo:

```bash
git clone https://github.com/jamesenorman2/drive-2-spotify
cd drive-2-spotify
git checkout claude/zen-galileo-oua9pg
claude
```

## Prompt to paste into Claude Code

> Read folders-to-spotify.ps1. My music is in `%USERPROFILE%\OneDrive (Norbot)\1 - DJ SETS\1 - DJ Archive`, one folder per genre. Run it as a dry run on the "Dream House" folder with my Spotify Client ID (I'll give it to you), fix any errors, and show me the match rate and missing.csv. When I approve, run it for all folders. Playlists are prefixed "DJ Archive - ". Never commit match_cache.json, missing.csv or playlists/ (public repo).

## Spotify setup (once)

1. https://developer.spotify.com/dashboard -> Create app, redirect URI `http://127.0.0.1:8888/callback`, tick Web API.
2. Copy the Client ID (no secret needed).

## Nesting under "DJ Archive"

Spotify's API cannot create or fill playlist folders. Every playlist is named `DJ Archive - <folder>`. Then, in the Spotify desktop app:

1. Right-click in the left Library, choose **Create folder**, and name it `DJ Archive`.
2. Click the Library search icon and type `DJ Archive - `.
3. Select all the results (Ctrl+A) and drag them into the `DJ Archive` folder.
