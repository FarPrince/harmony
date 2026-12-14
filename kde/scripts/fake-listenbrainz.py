#!/usr/bin/env python3
"""A stand-in for api.listenbrainz.org with made-up data for one user ("demo"), to try the app without an account:

    scripts/fake-listenbrainz.py 8765 &
    HARMONY_LISTENBRAINZ=http://127.0.0.1:8765/1/ target/release/harmony-kde

Any token signs in. Submitted listens are printed. The numbers are random but the same on every run.
"""
import json
import random
import sys
import time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

USER = "demo"
ARTISTS = [
    ("Aurora Vale", "GBR", "dream pop"), ("The Lanterns", "USA", "indie rock"), ("Kiri Moana", "NZL", "folk"),
    ("Nordlys", "NOR", "ambient"), ("Halcyon Drive", "USA", "synthwave"), ("Mira Okafor", "NGA", "afrobeat"),
    ("Paper Cranes", "JPN", "city pop"), ("Silver Fennel", "SWE", "indie pop"), ("Oskar Brandt", "DEU", "techno"),
    ("Lune Rouge", "FRA", "chanson"), ("Delta Sparrow", "CAN", "blues rock"), ("Tidepool", "AUS", "electronic"),
]
ALBUMS = ["Northern Lights", "Paper Boats", "Low Tide", "Glasshouse", "Second Summer", "Static Bloom", "Field Notes", "Afterglow"]
TRACKS = ["Morning Static", "Lantern Light", "Slow Burn", "Harbour", "Neon Rain", "Quiet Hours", "Maple", "Satellite",
          "Winter Coat", "Runaway Train", "Blue Hour", "Daydream", "Embers", "Open Window", "Salt", "Fever Dream"]
GENRES = ["dream pop", "indie rock", "folk", "ambient", "synthwave", "afrobeat", "city pop", "techno", "electronic", "blues rock"]
DAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
MBID = "00000000-0000-4000-8000-%012d"


def rng(*key):
    return random.Random(repr(key))


def artist(i):
    n, c, _ = ARTISTS[i % len(ARTISTS)]
    return {"artist_name": n, "artist_mbid": MBID % i, "country": c}


def row(kind, i, r):
    a = artist(i)
    n = rng(kind, i, r).randint(20, 400) // (1 + i // 3)
    base = {"artist_name": a["artist_name"], "artist_mbids": [a["artist_mbid"]], "listen_count": max(1, n), "caa_id": None, "caa_release_mbid": None}
    if kind == "artists":
        return {"artist_name": a["artist_name"], "artist_mbid": a["artist_mbid"], "listen_count": max(1, n)}
    if kind == "release-groups":
        return {**base, "release_group_name": ALBUMS[i % len(ALBUMS)], "release_group_mbid": MBID % (100 + i)}
    if kind == "releases":
        return {**base, "release_name": ALBUMS[i % len(ALBUMS)], "release_mbid": MBID % (100 + i)}
    return {**base, "track_name": TRACKS[i % len(TRACKS)] + ("" if i < len(TRACKS) else f" {i // len(TRACKS) + 1}"),
            "release_name": ALBUMS[i % len(ALBUMS)], "recording_mbid": MBID % (200 + i)}


def stats_list(kind, q):
    r = q.get("range", ["all_time"])[0]
    count = int(q.get("count", ["25"])[0])
    # a range holds a few of the entries in another order, so the comparison arrows have something to show
    order = list(range(60))
    rng("order", r).shuffle(order)
    total = {"artists": 40, "release-groups": 55, "releases": 55, "recordings": 60}[kind]
    key = {"artists": "artists", "release-groups": "release_groups", "releases": "releases", "recordings": "recordings"}[kind]
    order = [x for x in order if x < total]
    rows = [row(kind, order[i], r) for i in range(min(count, total))]
    rows.sort(key=lambda x: -x["listen_count"])
    return {"payload": {key: rows, "count": len(rows), "offset": 0, "range": r, "user_id": USER,
                        f"total_{ {'artists': 'artist', 'release-groups': 'release_group', 'releases': 'release', 'recordings': 'recording'}[kind]}_count": total}}


def slices(r):
    now = datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)
    out = []
    if r in ("this_week", "week"):
        start = now - timedelta(days=now.weekday() + (7 if r == "week" else 0))
        out = [(start + timedelta(days=i), start + timedelta(days=i + 1), start.strftime("%A")) for i in range(7)]
    elif r in ("this_month", "month"):
        first = now.replace(day=1)
        if r == "month":
            first = (first - timedelta(days=1)).replace(day=1)
        d = first
        while d.month == first.month:
            out.append((d, d + timedelta(days=1), d.strftime("%d %B %Y")))
            d += timedelta(days=1)
    elif r in ("this_year", "year"):
        y = now.year - (1 if r == "year" else 0)
        for m in range(1, 13):
            a, b = datetime(y, m, 1, tzinfo=timezone.utc), datetime(y + (m == 12), m % 12 + 1, 1, tzinfo=timezone.utc)
            out.append((a, b, f"{MONTHS[m - 1]} {y}"))
    else:
        for y in range(now.year - 6, now.year + 1):
            out.append((datetime(y, 1, 1, tzinfo=timezone.utc), datetime(y + 1, 1, 1, tzinfo=timezone.utc), str(y)))
    return out


def activity(r):
    bars = []
    for a, b, name in slices(r):
        n = rng("act", r, a.isoformat()).randint(10, 90) * (40 if r == "all_time" else 6 if r.endswith("year") else 1)
        bars.append({"from_ts": int(a.timestamp()), "to_ts": int(b.timestamp()) - 1, "listen_count": n, "time_range": name})
    return {"payload": {"listening_activity": bars, "range": r, "user_id": USER}}


def daily():
    g = rng("daily")
    return {"payload": {"daily_activity": {d: [{"hour": h, "listen_count": int(max(0, g.gauss(40 if 8 <= h <= 23 else 4, 15)) * (1.4 if d in DAYS[4:] else 1))}
                                                for h in range(24)] for d in DAYS}, "user_id": USER}}


def genres():
    g = rng("genre")
    return {"payload": {"genre_activity": [{"genre": n, "hour": h, "listen_count": max(0, int(g.gauss(25 if (h + i * 3) % 24 in range(9, 20) else 4, 8)))}
                                            for i, n in enumerate(GENRES) for h in range(24)], "user_id": USER}}


def era():
    g = rng("era")
    return {"payload": {"era_activity": [{"year": y, "listen_count": max(1, int(g.gauss(60 + (y - 1970) * 5, 40)))} for y in range(1968, 2027)], "user_id": USER}}


def evolution(r):
    units = [s[2].split()[0] if r.endswith("year") else s[2] for s in slices(r)]
    if r in ("this_month", "month"):
        units = [str(i + 1) for i in range(len(units))]
    g = rng("evo", r)
    return {"payload": {"artist_evolution_activity": [{**{k: artist(i)[k] for k in ("artist_name", "artist_mbid")}, "listen_count": max(0, int(g.gauss(30 - i * 2, 12))), "time_unit": u}
                                                        for i in range(10) for u in units], "user_id": USER}}


def artist_map():
    out = {}
    for i, (n, c, _) in enumerate(ARTISTS):
        e = out.setdefault(c, {"country": c, "artist_count": 0, "listen_count": 0, "artists": []})
        e["artist_count"] += 1
        e["listen_count"] += 500 - i * 30
        e["artists"].append({"artist_name": n, "artist_mbid": MBID % i, "listen_count": 500 - i * 30})
    return {"payload": {"artist_map": list(out.values()), "user_id": USER}}


def year_in_music(year):
    if year < 2021 or year >= datetime.now().year:
        return None
    a = [row("artists", i, "y") for i in range(5)]
    return {"payload": {"data": {"day_of_week": "Thursday", "total_listen_count": 12345, "total_listening_time": 2400000.5, "total_artists_count": 321,
            "total_new_artists_discovered": 87, "total_recordings_count": 2000, "total_release_groups_count": 410,
            "top_artists": sorted(a, key=lambda x: -x["listen_count"]),
            "top_release_groups": [row("release-groups", i, "y") for i in range(4)],
            "top_genres": [{"genre": n, "genre_count": 100 - i * 9, "genre_count_percent": 22.5 - i * 2.5} for i, n in enumerate(GENRES[:5])]}, "user_id": USER}}


def listens(count):
    now = int(time.time())
    out = []
    for i in range(count):
        a = artist(i * 5)
        out.append({"listened_at": now - 600 - i * 230, "track_metadata": {"artist_name": a["artist_name"], "track_name": TRACKS[(i * 7) % len(TRACKS)],
                    "release_name": ALBUMS[(i * 3) % len(ALBUMS)], "additional_info": {"duration_ms": 180000 + (i % 9) * 11000}}})
    return {"payload": {"count": len(out), "listens": out, "user_id": USER, "latest_listen_ts": out[0]["listened_at"], "oldest_listen_ts": out[-1]["listened_at"]}}


class H(BaseHTTPRequestHandler):
    def send(self, code, body):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def route(self, post):
        u = urlparse(self.path)
        q = parse_qs(u.query)
        p = u.path.removeprefix("/1/").strip("/").split("/")
        rng_ = q.get("range", ["all_time"])[0]
        if p[0] == "validate-token":
            return 200, {"code": 200, "message": "Token valid.", "valid": True, "user_name": USER}
        if p[0] == "submit-listens":
            n = int(self.headers.get("Content-Length", 0))
            print("submit-listens:", self.rfile.read(n).decode(), flush=True)
            return 200, {"status": "ok"}
        if p[0] == "user":
            if p[2] == "listens":
                return 200, listens(min(int(q.get("count", ["25"])[0]), 300))
            if p[2] == "playing-now":
                return 200, {"payload": {"count": 0, "listens": [], "playing_now": True, "user_id": USER}}
            if p[2] == "listen-count":
                return 200, {"payload": {"count": 54321}}
        if p[0] == "stats" and p[1] == "user":
            what = p[3]
            if what in ("artists", "release-groups", "releases", "recordings"):
                return 200, stats_list(what, q)
            if what == "listening-activity":
                return 200, activity(rng_)
            if what == "daily-activity":
                return 200, daily()
            if what == "genre-activity":
                return 200, genres()
            if what == "era-activity":
                return 200, era()
            if what == "artist-evolution-activity":
                return 200, evolution(rng_)
            if what == "artist-map":
                return 200, artist_map()
            if what == "year-in-music":
                y = year_in_music(int(p[4]))
                return (200, y) if y else (204, None)
        if p[:2] == ["metadata", "lookup"]:
            a = q.get("artist_name", [""])[0]
            i = next((i for i, x in enumerate(ARTISTS) if x[0].lower() == a.lower()), 0)
            return 200, {"artist_credit_name": ARTISTS[i][0], "artist_mbids": [MBID % i], "recording_mbid": MBID % 999, "recording_name": q.get("recording_name", [""])[0],
                         "release_name": ALBUMS[i % len(ALBUMS)], "metadata": {"recording": {"length": 201000}, "release": {},
                         "tag": {"artist": [{"tag": ARTISTS[i][2], "count": 5}], "recording": []}}}
        if p[:2] == ["metadata", "artist"]:
            m = q.get("artist_mbids", [""])[0]
            i = int(m[-12:]) if m else 0
            return 200, [{"name": ARTISTS[i % len(ARTISTS)][0], "artist_mbid": m, "area": "Somewhere", "type": "Group", "begin_year": 2009,
                          "tag": {"artist": [{"tag": ARTISTS[i % len(ARTISTS)][2], "count": 7}]}}]
        if p[:2] == ["popularity", "artist"]:
            return 200, [{"total_listen_count": 987654, "total_user_count": 4321}]
        if p[:1] == ["popularity"] and p[1].startswith("top-recordings"):
            return 200, [{**{k: v for k, v in row("recordings", i, "p").items() if k in ("artist_name",)}, "recording_name": TRACKS[i], "total_listen_count": 9000 - i * 700, "total_user_count": 900 - i * 60} for i in range(8)]
        if p[:1] == ["popularity"] and p[1].startswith("top-release-groups"):
            return 200, [{"artist_name": "x", "release_group_name": ALBUMS[i], "total_listen_count": 5000 - i * 500, "total_user_count": 400 - i * 30} for i in range(5)]
        return 404, {"code": 404, "error": "Not found: " + u.path}

    def do_GET(self):
        code, body = self.route(False)
        self.send(code, body)

    def do_POST(self):
        code, body = self.route(True)
        self.send(code, body)

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8765), H).serve_forever()
