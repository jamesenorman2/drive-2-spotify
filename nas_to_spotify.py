#!/usr/bin/env python3
"""Rebuild playlists on Spotify from folders of FLAC files (e.g. on a NAS).

Each folder `--depth` levels below the music root becomes one playlist.
Matching order: ISRC tag -> artist+title -> loose search.
Matches are cached in match_cache.json; misses go to missing.csv.
"""
import argparse, csv, json, os, re, sys
from pathlib import Path

import mutagen
import spotipy
from spotipy.oauth2 import SpotifyOAuth

CACHE_FILE = Path("match_cache.json")
MISSING_FILE = Path("missing.csv")


def read_tags(path: Path):
    try:
        t = mutagen.File(path, easy=True) or {}
    except Exception:
        t = {}
    first = lambda k: (t.get(k) or [None])[0]
    title, artist, isrc = first("title"), first("artist"), first("isrc")
    if not title:  # fall back to filename: "01 - Artist - Title" / "Artist - Title"
        stem = re.sub(r"^\d+[\s.\-_]*", "", path.stem)
        if " - " in stem:
            a, title = stem.split(" - ", 1)
            artist = artist or a
        else:
            title = stem
    return title, artist, isrc


def search(sp, title, artist, isrc):
    queries = []
    if isrc:
        queries.append(f"isrc:{isrc}")
    if artist:
        queries.append(f'track:"{title}" artist:"{artist}"')
    queries.append(f"{artist or ''} {title}".strip())
    for q in queries:
        items = sp.search(q, type="track", limit=1)["tracks"]["items"]
        if items:
            return items[0]["uri"]
    return None


def write_catalogue(root: Path, folders, out: Path):
    """The shared music catalogue (described in the Tracks repo, docs/music-catalogue.md)."""
    tracks = []
    for folder, files in folders:
        for f in files:
            title, artist, _ = read_tags(f)
            item = {"title": title or f.stem, "artist": artist, "genre": folder.name, "location": str(f)}
            try:
                tags = mutagen.File(f) or {}
                bpm = float((tags.get("bpm") or ["0"])[0])
                key = str((tags.get("initialkey") or tags.get("key") or [""])[0]).strip().upper()
            except Exception:
                bpm, key = 0, ""
            if bpm > 0:
                item["bpm"] = round(bpm, 1)
            if re.fullmatch(r"(1[0-2]|[1-9])[AB]", key):
                item["key"] = key
            tracks.append({k: v for k, v in item.items() if v})
    out.write_text(json.dumps({"format": "jn-music", "version": 1, "source": "drive-2-spotify", "tracks": tracks},
                              ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"Wrote {len(tracks)} tracks to {out}")


def find_playlists(root: Path, depth: int, only):
    dirs = [root] if depth == 0 else [
        d for d in root.glob("/".join(["*"] * depth)) if d.is_dir()]
    for d in sorted(dirs):
        if only and not any(o.lower() in d.name.lower() for o in only):
            continue
        files = sorted(d.rglob("*.flac"))
        if files:
            yield d, files


def existing_playlist(sp, name):
    res = sp.current_user_playlists(limit=50)
    while res:
        for p in res["items"]:
            if p and p["name"] == name:
                return p["id"]
        res = sp.next(res) if res["next"] else None
    return None


def playlist_uris(sp, pid):
    uris, res = set(), sp.playlist_items(pid, fields="items.track.uri,next", limit=100)
    while res:
        uris.update(i["track"]["uri"] for i in res["items"] if i.get("track"))
        res = sp.next(res) if res.get("next") else None
    return uris


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path, help="music root, e.g. /mnt/nas/music")
    ap.add_argument("--depth", type=int, default=1, help="folder depth that counts as a playlist")
    ap.add_argument("--only", action="append", help="only folders whose name contains this (repeatable)")
    ap.add_argument("--public", action="store_true")
    ap.add_argument("--dry-run", action="store_true", help="match only, change nothing on Spotify")
    ap.add_argument("--catalogue", type=Path, metavar="FILE",
                    help="write the folders as a music catalogue and stop, without touching Spotify")
    args = ap.parse_args()

    if args.catalogue:
        write_catalogue(args.root, find_playlists(args.root, args.depth, args.only), args.catalogue)
        return

    sp = spotipy.Spotify(auth_manager=SpotifyOAuth(
        scope="playlist-modify-private playlist-modify-public playlist-read-private",
        redirect_uri=os.environ.get("SPOTIPY_REDIRECT_URI", "http://127.0.0.1:8888/callback")))
    cache = json.loads(CACHE_FILE.read_text()) if CACHE_FILE.exists() else {}
    missing = []

    for folder, files in find_playlists(args.root, args.depth, args.only):
        print(f"\n== {folder.name} ({len(files)} files)")
        uris = []
        for f in files:
            key = str(f.relative_to(args.root))
            if key not in cache:
                title, artist, isrc = read_tags(f)
                cache[key] = search(sp, title, artist, isrc)
                CACHE_FILE.write_text(json.dumps(cache, indent=1))
                if not cache[key]:
                    missing.append((folder.name, artist, title, key))
            if cache[key] and cache[key] not in uris:
                uris.append(cache[key])
        print(f"   matched {len(uris)}/{len(files)}")
        if args.dry_run or not uris:
            continue
        pid = existing_playlist(sp, folder.name)
        if pid:
            have = playlist_uris(sp, pid)
            uris = [u for u in uris if u not in have]
        else:
            pid = sp.current_user_playlist_create(folder.name, public=args.public)["id"]
        for i in range(0, len(uris), 100):
            sp.playlist_add_items(pid, uris[i:i + 100])
        print(f"   added {len(uris)} tracks")

    if missing:
        new = not MISSING_FILE.exists()
        with MISSING_FILE.open("a", newline="", encoding="utf-8") as fh:
            w = csv.writer(fh)
            if new:
                w.writerow(["playlist", "artist", "title", "file"])
            w.writerows(missing)
        print(f"\n{len(missing)} unmatched tracks written to {MISSING_FILE}")


if __name__ == "__main__":
    sys.exit(main())
