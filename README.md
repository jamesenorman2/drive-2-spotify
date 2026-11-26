# drive-2-spotify

Rebuild playlists on Spotify from folders of FLACs on a NAS. Each folder becomes one playlist.

## Setup

1. Mount the NAS share (Windows: map `\\NAS\music`; Linux: `mount -t cifs`).
2. `pip install spotipy mutagen`
3. Create an app at https://developer.spotify.com/dashboard with redirect URI `http://127.0.0.1:8888/callback`, then set `SPOTIPY_CLIENT_ID`, `SPOTIPY_CLIENT_SECRET`, `SPOTIPY_REDIRECT_URI`.

## Run

Dry run first (matches only, changes nothing):

```bash
python nas_to_spotify.py /mnt/nas/music --dry-run --only "Road Trip"
```

Then drop `--dry-run`. Use `--depth 2` if playlists live at `Artist/Album`.

- Matching: ISRC tag, then artist+title, then loose search. Cached in `match_cache.json`.
- Unmatched tracks are listed in `missing.csv`.
- Playlists are private by default; re-running only adds missing tracks.
