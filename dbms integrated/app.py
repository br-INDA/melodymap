"""
Music Recommendation System - Flask backend (Oracle 19c via python-oracledb)
Run:  python app.py      then open http://localhost:5000
"""
import os
import re
from urllib.parse import quote_plus
from datetime import datetime, date
from functools import wraps

import oracledb
from flask import Flask, jsonify, request, session, send_from_directory, g
from werkzeug.security import generate_password_hash, check_password_hash

# ---------------------------------------------------------------- config
DB_USER = os.getenv("DB_USER", "music")
DB_PASS = os.getenv("DB_PASS", "music123")
DB_DSN = os.getenv("DB_DSN", "localhost:1521/ORCLPDB")

app = Flask(__name__, static_folder="static", static_url_path="")
app.secret_key = os.getenv("SECRET_KEY", "dev-secret-change-me")

# Thin mode: no Oracle Client install needed
pool = oracledb.create_pool(user=DB_USER, password=DB_PASS, dsn=DB_DSN,
                            min=1, max=5, increment=1)


# ---------------------------------------------------------------- helpers
def _clean(v):
    if isinstance(v, (datetime, date)):
        return v.isoformat()
    return v


def rows_to_dicts(cur, rows):
    cols = [d[0].lower() for d in cur.description]
    return [dict(zip(cols, (_clean(v) for v in r))) for r in rows]


def query(sql, params=None):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute(sql, params or {})
            return rows_to_dicts(cur, cur.fetchall())


def query_one(sql, params=None):
    r = query(sql, params)
    return r[0] if r else None


def recommend(artist_id, limit=10):
    """Calls the PL/SQL function fn_recommend (returns a SYS_REFCURSOR)."""
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            ref = cur.callfunc("fn_recommend", oracledb.DB_TYPE_CURSOR,
                               [artist_id, limit])
            return rows_to_dicts(ref, ref.fetchall())


GENRES_SUBQUERY = """(SELECT LISTAGG(g.genre_name, ', ') WITHIN GROUP (ORDER BY g.genre_name)
                        FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id
                       WHERE ag.artist_id = a.artist_id)"""


def login_required(f):
    @wraps(f)
    def wrapper(*a, **kw):
        if g.get("uid") is None:
            return jsonify(error="Login required"), 401
        return f(*a, **kw)
    return wrapper


def admin_required(f):
    @wraps(f)
    def wrapper(*a, **kw):
        if g.get("role") != "ADMIN":
            return jsonify(error="Admin access required"), 403
        return f(*a, **kw)
    return wrapper


@app.errorhandler(oracledb.IntegrityError)
def integrity_error(e):
    return jsonify(error="Constraint violation: " + str(e).split("\n")[0]), 400


@app.errorhandler(oracledb.DatabaseError)
def db_error(e):
    err = e.args[0] if e.args else None
    code = getattr(err, "code", None)
    msg = str(e).split("\n")[0]
    if code and 20000 <= code <= 20999:
        # RAISE_APPLICATION_ERROR from our own PL/SQL: show just the friendly text
        return jsonify(error=msg.split(": ", 1)[-1]), 400
    return jsonify(error="Database error: " + msg), 500


def _accts():
    """All accounts logged in on this browser: {"<user_id>": "<username>"}."""
    return dict(session.get("accts") or {})


@app.before_request
def check_session():
    """Works out who is acting on THIS request.

    One browser can hold several logged-in accounts (the session cookie keeps the list).
    Each browser tab remembers which one it is using and sends it in the X-User-Id header,
    so an admin tab and a user tab can run side by side. A tab with no header uses the
    most recently logged-in account.

    Every call also re-checks the account in the database: a suspended user is logged out
    at once, and a role change by an admin takes effect immediately."""
    g.uid = g.username = g.role = None
    if not request.path.startswith("/api/") or request.path in ("/api/login", "/api/register"):
        return None
    accts = _accts()
    hdr = (request.headers.get("X-User-Id") or "").strip()
    if hdr:
        uid = hdr if hdr in accts else None            # this tab asked for a specific account
    else:
        act = str(session.get("active") or "")
        uid = act if act in accts else next(iter(accts), None)
    if uid is None:
        return None
    u = query_one("SELECT username, user_role, is_active FROM users WHERE user_id = :u", {"u": int(uid)})
    if not u or u["is_active"] != 1:
        accts.pop(uid, None)
        session["accts"] = accts
        if str(session.get("active")) == uid:
            session["active"] = int(next(iter(accts))) if accts else None
        if request.path == "/api/me":
            return None
        return jsonify(error="Your account is not active"), 401
    g.uid, g.username, g.role = int(uid), u["username"], u["user_role"]
    return None


def audit(cur, action, target_type=None, target_id=None, details=None):
    """Writes one row to audit_log through the PL/SQL procedure sp_audit."""
    cur.callproc("sp_audit", [g.uid, action, target_type, target_id, details])


# ---------------------------------------------------------------- pages
@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


# ---------------------------------------------------------------- auth
@app.post("/api/register")
def register():
    d = request.get_json(force=True)
    username = (d.get("username") or "").strip()
    email = (d.get("email") or "").strip()
    password = d.get("password") or ""
    if not username or not email or len(password) < 6:
        return jsonify(error="Username, email and a 6+ char password are required"), 400
    try:
        with pool.acquire() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO users (username, email, password_hash) VALUES (:u, :e, :p)",
                    u=username, e=email, p=generate_password_hash(password))
            conn.commit()
    except oracledb.IntegrityError as e:
        if "USERNAME" in str(e).upper():
            return jsonify(error="That username is taken"), 409
        return jsonify(error="Email already registered"), 409
    return jsonify(ok=True), 201


@app.post("/api/login")
def login():
    d = request.get_json(force=True)
    u = query_one(
        "SELECT user_id, username, password_hash, user_role, is_active FROM users "
        "WHERE email = LOWER(TRIM(:e))", {"e": d.get("email", "")})
    if not u or not check_password_hash(u["password_hash"], d.get("password", "")):
        return jsonify(error="Invalid email or password"), 401
    if u["is_active"] != 1:
        return jsonify(error="This account has been suspended. Contact an admin."), 403
    accts = _accts()
    accts[str(u["user_id"])] = u["username"]          # keep any other accounts already logged in
    session["accts"] = accts
    session["active"] = u["user_id"]
    return jsonify(user_id=u["user_id"], username=u["username"], role=u["user_role"])


@app.post("/api/logout")
def logout():
    """Logs out only the account this tab is using; other accounts stay logged in."""
    accts = _accts()
    if g.uid is not None:
        accts.pop(str(g.uid), None)
    session["accts"] = accts
    if str(session.get("active")) not in accts:
        session["active"] = int(next(iter(accts))) if accts else None
    return jsonify(ok=True)


@app.get("/api/me")
def me():
    accounts = [{"user_id": int(k), "username": v} for k, v in _accts().items()]
    if g.uid is None:
        return jsonify(loggedIn=False, accounts=accounts)
    unread = query_one("SELECT COUNT(*) AS n FROM message WHERE receiver_id = :u AND is_read = 0",
                       {"u": g.uid})["n"]
    return jsonify(loggedIn=True, user_id=g.uid, username=g.username, role=g.role,
                   unread=unread, accounts=accounts)


# ---------------------------------------------------------------- artists
@app.get("/api/genres")
def genres():
    return jsonify(query("SELECT genre_id, genre_name FROM genre ORDER BY genre_name"))


@app.get("/api/artists/top")
def top_artists():
    genre_id = request.args.get("genre_id", type=int)
    sql = f"SELECT a.artist_id, a.artist_name, a.popularity, {GENRES_SUBQUERY} AS genres FROM artist a "
    params = {}
    if genre_id:
        sql += "WHERE EXISTS (SELECT 1 FROM artist_genre x WHERE x.artist_id = a.artist_id AND x.genre_id = :g) "
        params["g"] = genre_id
    sql += "ORDER BY a.popularity DESC FETCH FIRST 12 ROWS ONLY"
    return jsonify(query(sql, params))


@app.get("/api/search")
def search():
    q = (request.args.get("q") or "").strip()
    if not q:
        return jsonify([])
    sql = f"""SELECT a.artist_id, a.artist_name, a.popularity, {GENRES_SUBQUERY} AS genres
                FROM artist a
               WHERE UPPER(a.artist_name) LIKE '%' || UPPER(:q) || '%'
               ORDER BY CASE WHEN UPPER(a.artist_name) LIKE UPPER(:q) || '%' THEN 0 ELSE 1 END,
                        a.popularity DESC
               FETCH FIRST 10 ROWS ONLY"""
    return jsonify(query(sql, {"q": q}))


@app.get("/api/artists/<int:aid>")
def artist_detail(aid):
    a = query_one(f"SELECT a.artist_id, a.artist_name, a.popularity, {GENRES_SUBQUERY} AS genres "
                  "FROM artist a WHERE a.artist_id = :id", {"id": aid})
    if not a:
        return jsonify(error="Artist not found"), 404
    a["songs"] = query(
        """SELECT s.song_id, s.song_name, s.duration, s.youtube_url, al.album_name
             FROM song s JOIN album al ON al.album_id = s.album_id
            WHERE al.artist_id = :id
            ORDER BY al.release_date, s.song_id""", {"id": aid})
    return jsonify(a)


@app.get("/api/artists/<int:aid>/similar")
def similar(aid):
    limit = min(request.args.get("limit", 10, type=int), 30)
    return jsonify(recommend(aid, limit))


@app.get("/api/artists/<int:aid>/graph")
def graph(aid):
    """Nodes + links for the D3 circular network."""
    limit = min(request.args.get("limit", 10, type=int), 20)
    center = query_one(f"SELECT a.artist_id, a.artist_name, a.popularity, {GENRES_SUBQUERY} AS genres "
                       "FROM artist a WHERE a.artist_id = :id", {"id": aid})
    if not center:
        return jsonify(error="Artist not found"), 404
    sims = recommend(aid, limit)
    nodes = [dict(center, center=True)] + [dict(s, center=False) for s in sims]
    ids = [n["artist_id"] for n in nodes]

    binds = {f"i{k}": v for k, v in enumerate(ids)}
    ph = ",".join(f":{k}" for k in binds)
    rows = query(
        f"""SELECT artist_id_1 AS source, artist_id_2 AS target, similarity_score
              FROM artist_relationship
             WHERE artist_id_1 IN ({ph}) AND artist_id_2 IN ({ph})
               AND artist_id_1 < artist_id_2""", binds)
    # keep every link touching the centre, and only strong links between others
    links = [r for r in rows if aid in (r["source"], r["target"]) or r["similarity_score"] >= 0.6]
    return jsonify(nodes=nodes, links=links)


# ---------------------------------------------------------------- playlists
@app.get("/api/playlists")
@login_required
def list_playlists():
    return jsonify(query(
        """SELECT p.playlist_id, p.playlist_name, p.created_at, p.is_public, COUNT(ps.song_id) AS song_count
             FROM playlist p LEFT JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
            WHERE p.user_id = :u
            GROUP BY p.playlist_id, p.playlist_name, p.created_at, p.is_public
            ORDER BY p.created_at DESC""", {"u": g.uid}))


@app.post("/api/playlists")
@login_required
def create_playlist():
    name = (request.get_json(force=True).get("name") or "").strip()
    if not name:
        return jsonify(error="Playlist name required"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            new_id = cur.var(int)
            cur.execute("INSERT INTO playlist (playlist_name, user_id) VALUES (:n, :u) "
                        "RETURNING playlist_id INTO :id",
                        n=name, u=g.uid, id=new_id)
        conn.commit()
    return jsonify(playlist_id=new_id.getvalue()[0]), 201


def _owns(pid):
    return query_one("SELECT 1 AS ok FROM playlist WHERE playlist_id = :p AND user_id = :u",
                     {"p": pid, "u": g.uid})


@app.get("/api/playlists/<int:pid>")
@login_required
def playlist_detail(pid):
    if not _owns(pid):
        return jsonify(error="Not found"), 404
    songs = query(
        """SELECT s.song_id, s.song_name, s.duration, s.youtube_url, ar.artist_name, ps.added_at
             FROM playlist_song ps
             JOIN song s   ON s.song_id = ps.song_id
             JOIN album al ON al.album_id = s.album_id
             JOIN artist ar ON ar.artist_id = al.artist_id
            WHERE ps.playlist_id = :p ORDER BY ps.added_at""", {"p": pid})
    return jsonify(songs)


@app.post("/api/playlists/<int:pid>/songs")
@login_required
def add_song(pid):
    if not _owns(pid):
        return jsonify(error="Not found"), 404
    song_id = request.get_json(force=True).get("song_id")
    try:
        with pool.acquire() as conn:
            with conn.cursor() as cur:
                cur.execute("INSERT INTO playlist_song (playlist_id, song_id) VALUES (:p, :s)",
                            p=pid, s=song_id)
            conn.commit()
    except oracledb.IntegrityError:
        return jsonify(error="Song already in playlist or does not exist"), 409
    return jsonify(ok=True), 201


@app.delete("/api/playlists/<int:pid>/songs/<int:sid>")
@login_required
def remove_song(pid, sid):
    if not _owns(pid):
        return jsonify(error="Not found"), 404
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM playlist_song WHERE playlist_id = :p AND song_id = :s",
                        p=pid, s=sid)
        conn.commit()
    return jsonify(ok=True)


@app.delete("/api/playlists/<int:pid>")
@login_required
def delete_playlist(pid):
    if not _owns(pid):
        return jsonify(error="Not found"), 404
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM playlist WHERE playlist_id = :p", p=pid)
        conn.commit()
    return jsonify(ok=True)


# ---------------------------------------------------------------- admin
def _save_genres(cur, artist_id, genre_ids):
    cur.execute("DELETE FROM artist_genre WHERE artist_id = :a", a=artist_id)
    for g in genre_ids:
        cur.execute("INSERT INTO artist_genre (artist_id, genre_id) VALUES (:a, :g)",
                    a=artist_id, g=int(g))
    # trigger trg_artist_genre_refresh recomputes this artist's relationships


@app.post("/api/admin/artists")
@admin_required
def admin_add_artist():
    d = request.get_json(force=True)
    name = (d.get("name") or "").strip()
    if not name:
        return jsonify(error="Artist name required"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            new_id = cur.var(int)
            cur.execute("INSERT INTO artist (artist_name, popularity) VALUES (:n, :p) "
                        "RETURNING artist_id INTO :id",
                        n=name, p=int(d.get("popularity", 50)), id=new_id)
            aid = new_id.getvalue()[0]
            _save_genres(cur, aid, d.get("genre_ids", []))
            audit(cur, "ADD_ARTIST", "ARTIST", aid, name)
        conn.commit()
    return jsonify(artist_id=aid), 201


@app.put("/api/admin/artists/<int:aid>")
@admin_required
def admin_edit_artist(aid):
    d = request.get_json(force=True)
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE artist SET artist_name = :n, popularity = :p WHERE artist_id = :id",
                        n=(d.get("name") or "").strip(), p=int(d.get("popularity", 50)), id=aid)
            if "genre_ids" in d:
                _save_genres(cur, aid, d["genre_ids"])
            else:
                # popularity changed -> refresh relationships via the PL/SQL procedure
                cur.callproc("sp_refresh_artist", [aid])
            audit(cur, "EDIT_ARTIST", "ARTIST", aid, (d.get("name") or "").strip())
        conn.commit()
    return jsonify(ok=True)


@app.delete("/api/admin/artists/<int:aid>")
@admin_required
def admin_delete_artist(aid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM artist WHERE artist_id = :id", id=aid)  # cascades
            audit(cur, "DELETE_ARTIST", "ARTIST", aid)
        conn.commit()
    return jsonify(ok=True)


# ================================================================ SOCIAL
def _user_ok(uid):
    return query_one("SELECT user_id, username FROM users WHERE user_id = :u AND is_active = 1", {"u": uid})


@app.get("/api/users")
@login_required
def users_directory():
    """People directory: best taste match first (fn_taste_match runs inside the query)."""
    q = (request.args.get("q") or "").strip()
    sql = """SELECT u.user_id, u.username, u.bio,
                    (SELECT COUNT(*) FROM user_follow f WHERE f.followee_id = u.user_id) AS followers,
                    (SELECT COUNT(*) FROM user_follow f
                      WHERE f.follower_id = :me AND f.followee_id = u.user_id) AS i_follow,
                    fn_taste_match(:me, u.user_id) AS match_score
               FROM users u
              WHERE u.is_active = 1 AND u.user_role = 'USER' AND u.user_id <> :me """
    params = {"me": g.uid}
    if q:
        sql += "AND UPPER(u.username) LIKE '%' || UPPER(:q) || '%' "
        params["q"] = q
    sql += "ORDER BY match_score DESC, followers DESC, u.username FETCH FIRST 60 ROWS ONLY"
    return jsonify(query(sql, params))


@app.get("/api/suggestions")
@login_required
def suggestions():
    """People you may like: PL/SQL function fn_suggest_friends (returns a SYS_REFCURSOR)."""
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            ref = cur.callfunc("fn_suggest_friends", oracledb.DB_TYPE_CURSOR,
                               [g.uid, 6])
            return jsonify(rows_to_dicts(ref, ref.fetchall()))


@app.get("/api/users/<int:uid>")
@login_required
def user_profile(uid):
    me_id = g.uid
    u = query_one("SELECT user_id, username, bio, created_at FROM users "
                  "WHERE user_id = :u AND is_active = 1", {"u": uid})
    if not u:
        return jsonify(error="User not found"), 404
    u["is_self"] = uid == me_id
    u["followers"] = query_one("SELECT COUNT(*) AS n FROM user_follow WHERE followee_id = :u", {"u": uid})["n"]
    u["following"] = query_one("SELECT COUNT(*) AS n FROM user_follow WHERE follower_id = :u", {"u": uid})["n"]
    u["i_follow"] = bool(query_one("SELECT 1 AS ok FROM user_follow WHERE follower_id = :a AND followee_id = :b",
                                   {"a": me_id, "b": uid}))
    u["match"] = None if u["is_self"] else query_one(
        "SELECT fn_taste_match(:a, :b) AS m FROM dual", {"a": me_id, "b": uid})["m"]
    see_all = u["is_self"] or g.role == "ADMIN"
    u["playlists"] = query(
        """SELECT p.playlist_id, p.playlist_name, p.is_public, COUNT(ps.song_id) AS song_count
             FROM playlist p LEFT JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
            WHERE p.user_id = :u """ + ("" if see_all else "AND p.is_public = 1 ") +
        """GROUP BY p.playlist_id, p.playlist_name, p.is_public
            ORDER BY p.playlist_id DESC""", {"u": uid})
    u["top_artists"] = query(
        """SELECT ar.artist_name, COUNT(*) AS songs
             FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
             JOIN song s ON s.song_id = ps.song_id
             JOIN album al ON al.album_id = s.album_id
             JOIN artist ar ON ar.artist_id = al.artist_id
            WHERE p.user_id = :u """ + ("" if see_all else "AND p.is_public = 1 ") +
        """GROUP BY ar.artist_name ORDER BY songs DESC, ar.artist_name FETCH FIRST 5 ROWS ONLY""", {"u": uid})
    return jsonify(u)


@app.post("/api/users/<int:uid>/follow")
@login_required
def follow_toggle(uid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            out = cur.var(int)
            cur.callproc("sp_follow_toggle", [g.uid, uid, out])
            following = out.getvalue() == 1
        conn.commit()
    n = query_one("SELECT COUNT(*) AS n FROM user_follow WHERE followee_id = :u", {"u": uid})["n"]
    return jsonify(following=following, followers=n)


@app.get("/api/users/<int:uid>/connections")
@login_required
def connections(uid):
    kind = request.args.get("type", "followers")
    if kind == "following":
        sql = """SELECT u.user_id, u.username FROM user_follow f JOIN users u ON u.user_id = f.followee_id
                  WHERE f.follower_id = :u AND u.is_active = 1 ORDER BY u.username"""
    else:
        sql = """SELECT u.user_id, u.username FROM user_follow f JOIN users u ON u.user_id = f.follower_id
                  WHERE f.followee_id = :u AND u.is_active = 1 ORDER BY u.username"""
    return jsonify(query(sql, {"u": uid}))


@app.put("/api/me/profile")
@login_required
def update_profile():
    bio = (request.get_json(force=True).get("bio") or "").strip()[:200]
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE users SET bio = :b WHERE user_id = :u", b=bio or None, u=g.uid)
        conn.commit()
    return jsonify(ok=True)


@app.get("/api/feed")
@login_required
def feed():
    """Activity of the people you follow. Playlists must still be public, parties still live."""
    return jsonify(query(
        """SELECT a.activity_id, a.user_id, u.username, a.action_type, a.ref_text, a.ref_id, a.created_at
             FROM activity_feed a JOIN users u ON u.user_id = a.user_id
            WHERE a.user_id IN (SELECT followee_id FROM user_follow WHERE follower_id = :me)
              AND u.is_active = 1
              AND (a.action_type <> 'PLAYLIST' OR EXISTS
                     (SELECT 1 FROM playlist p WHERE p.playlist_id = a.ref_id AND p.is_public = 1))
              AND (a.action_type <> 'PARTY' OR EXISTS
                     (SELECT 1 FROM listening_party lp WHERE lp.party_id = a.ref_id AND lp.status = 'LIVE'))
            ORDER BY a.activity_id DESC FETCH FIRST 30 ROWS ONLY""", {"me": g.uid}))


# ---- sharing playlists
@app.put("/api/playlists/<int:pid>")
@login_required
def update_playlist(pid):
    if not _owns(pid):
        return jsonify(error="Not found"), 404
    d = request.get_json(force=True)
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            if "is_public" in d:
                cur.execute("UPDATE playlist SET is_public = :v WHERE playlist_id = :p",
                            v=1 if d["is_public"] else 0, p=pid)   # trigger logs it to the feed
            if (d.get("name") or "").strip():
                cur.execute("UPDATE playlist SET playlist_name = :n WHERE playlist_id = :p",
                            n=d["name"].strip()[:100], p=pid)
        conn.commit()
    return jsonify(ok=True)


@app.get("/api/playlists/<int:pid>/view")
@login_required
def playlist_view(pid):
    """Owner, or anyone if the playlist is public (admins can see all)."""
    p = query_one("""SELECT p.playlist_id, p.playlist_name, p.is_public, p.user_id AS owner_id,
                            u.username AS owner
                       FROM playlist p JOIN users u ON u.user_id = p.user_id
                      WHERE p.playlist_id = :p""", {"p": pid})
    mine = p and p["owner_id"] == g.uid
    if not p or not (mine or p["is_public"] == 1 or g.role == "ADMIN"):
        return jsonify(error="Playlist not found or private"), 404
    p["mine"] = bool(mine)
    p["songs"] = query(
        """SELECT s.song_id, s.song_name, s.duration, s.youtube_url, ar.artist_name, ar.artist_id
             FROM playlist_song ps JOIN song s ON s.song_id = ps.song_id
             JOIN album al ON al.album_id = s.album_id
             JOIN artist ar ON ar.artist_id = al.artist_id
            WHERE ps.playlist_id = :p ORDER BY ps.added_at, ps.song_id""", {"p": pid})
    return jsonify(p)


@app.post("/api/playlists/<int:pid>/copy")
@login_required
def playlist_copy(pid):
    """Save a copy of a public playlist. Both inserts commit together or not at all."""
    p = query_one("SELECT playlist_name, user_id, is_public FROM playlist WHERE playlist_id = :p", {"p": pid})
    if not p or not (p["is_public"] == 1 or p["user_id"] == g.uid):
        return jsonify(error="Playlist not found or private"), 404
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            new_id = cur.var(int)
            cur.execute("INSERT INTO playlist (playlist_name, user_id) VALUES (:n, :u) "
                        "RETURNING playlist_id INTO :id",
                        n=(p["playlist_name"] + " (copy)")[:100], u=g.uid, id=new_id)
            nid = new_id.getvalue()[0]
            cur.execute("INSERT INTO playlist_song (playlist_id, song_id) "
                        "SELECT :n, song_id FROM playlist_song WHERE playlist_id = :o", n=nid, o=pid)
        conn.commit()
    return jsonify(playlist_id=nid), 201


# ================================================================ DIRECT MESSAGES
@app.get("/api/messages")
@login_required
def conversations():
    return jsonify(query(
        """SELECT u.user_id, u.username, m.body AS last_body, m.sent_at AS last_at,
                  (SELECT COUNT(*) FROM message x
                    WHERE x.sender_id = u.user_id AND x.receiver_id = :me AND x.is_read = 0) AS unread
             FROM (SELECT CASE WHEN sender_id = :me THEN receiver_id ELSE sender_id END AS other_id,
                          MAX(message_id) AS last_id
                     FROM message WHERE sender_id = :me OR receiver_id = :me
                    GROUP BY CASE WHEN sender_id = :me THEN receiver_id ELSE sender_id END) c
             JOIN message m ON m.message_id = c.last_id
             JOIN users u ON u.user_id = c.other_id
            ORDER BY m.message_id DESC""", {"me": g.uid}))


@app.get("/api/messages/<int:other>")
@login_required
def thread(other):
    since = request.args.get("since", 0, type=int)
    who = query_one("SELECT user_id, username, is_active FROM users WHERE user_id = :u", {"u": other})
    if not who:
        return jsonify(error="User not found"), 404
    me_id = g.uid
    msgs = query(
        """SELECT message_id, sender_id, body, sent_at FROM message
            WHERE ((sender_id = :me AND receiver_id = :o) OR (sender_id = :o AND receiver_id = :me))
              AND message_id > :s
            ORDER BY message_id FETCH FIRST 200 ROWS ONLY""", {"me": me_id, "o": other, "s": since})
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE message SET is_read = 1 WHERE receiver_id = :me AND sender_id = :o AND is_read = 0",
                        me=me_id, o=other)
        conn.commit()
    return jsonify(user=who, messages=msgs)


@app.post("/api/messages/<int:other>")
@login_required
def send_message(other):
    body = (request.get_json(force=True).get("body") or "").strip()
    if not body:
        return jsonify(error="Message cannot be empty"), 400
    if other == g.uid:
        return jsonify(error="You cannot message yourself"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            # trigger trg_message_guard blocks suspended recipients and trims the text
            cur.execute("INSERT INTO message (sender_id, receiver_id, body) VALUES (:s, :r, :b)",
                        s=g.uid, r=other, b=body[:500])
        conn.commit()
    return jsonify(ok=True), 201


# ================================================================ LISTENING PARTIES
def _is_member(pid):
    return query_one("SELECT 1 AS ok FROM party_member WHERE party_id = :p AND user_id = :u",
                     {"p": pid, "u": g.uid})


@app.get("/api/parties")
@login_required
def parties():
    return jsonify(query(
        """SELECT lp.party_id, lp.party_name, lp.host_id, u.username AS host, lp.is_playing,
                  (SELECT COUNT(*) FROM party_member pm WHERE pm.party_id = lp.party_id) AS listeners,
                  (SELECT COUNT(*) FROM playlist_song ps WHERE ps.playlist_id = lp.playlist_id) AS tracks,
                  (SELECT COUNT(*) FROM party_member pm
                    WHERE pm.party_id = lp.party_id AND pm.user_id = :me) AS joined
             FROM listening_party lp JOIN users u ON u.user_id = lp.host_id
            WHERE lp.status = 'LIVE' ORDER BY lp.created_at DESC""", {"me": g.uid}))


@app.post("/api/parties")
@login_required
def create_party():
    d = request.get_json(force=True)
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            pid, code = cur.var(int), cur.var(oracledb.DB_TYPE_VARCHAR, size=20)
            cur.callproc("sp_create_party", [g.uid, d.get("name"), d.get("playlist_id"), pid, code])
            party_id, invite = pid.getvalue(), code.getvalue()
        conn.commit()
    return jsonify(party_id=party_id, invite_code=invite), 201


@app.post("/api/parties/join-code")
@login_required
def join_by_code():
    code = (request.get_json(force=True).get("code") or "").strip().upper()
    p = query_one("SELECT party_id FROM listening_party WHERE invite_code = :c", {"c": code})
    if not p:
        return jsonify(error="No party with that code"), 404
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_join_party", [p["party_id"], g.uid])
        conn.commit()
    return jsonify(party_id=p["party_id"])


@app.post("/api/parties/<int:pid>/join")
@login_required
def join_party(pid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_join_party", [pid, g.uid])
        conn.commit()
    return jsonify(ok=True)


@app.post("/api/parties/<int:pid>/leave")
@login_required
def leave_party(pid):
    p = query_one("SELECT host_id FROM listening_party WHERE party_id = :p", {"p": pid})
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            if p and p["host_id"] == g.uid:
                cur.callproc("sp_end_party", [pid, g.uid, 0])   # host leaving ends it
            else:
                cur.execute("DELETE FROM party_member WHERE party_id = :p AND user_id = :u",
                            p=pid, u=g.uid)
        conn.commit()
    return jsonify(ok=True)


@app.post("/api/parties/<int:pid>/end")
@login_required
def end_party(pid):
    is_admin = 1 if g.role == "ADMIN" else 0
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_end_party", [pid, g.uid, is_admin])
            if is_admin:
                audit(cur, "END_PARTY", "PARTY", pid)
        conn.commit()
    return jsonify(ok=True)


@app.post("/api/parties/<int:pid>/control")
@login_required
def party_control(pid):
    action = (request.get_json(force=True).get("action") or "")
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_party_control", [pid, g.uid, action])
        conn.commit()
    return jsonify(ok=True)


@app.post("/api/parties/<int:pid>/chat")
@login_required
def party_chat(pid):
    body = (request.get_json(force=True).get("body") or "").strip()[:300]
    if not body:
        return jsonify(error="Message cannot be empty"), 400
    if not _is_member(pid):
        return jsonify(error="Join the party to chat"), 403
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("INSERT INTO party_message (party_id, user_id, body) VALUES (:p, :u, :b)",
                        p=pid, u=g.uid, b=body)
        conn.commit()
    return jsonify(ok=True), 201


def _party_row(pid):
    return query_one(
        """SELECT lp.party_id, lp.party_name, lp.host_id, u.username AS host, lp.status, lp.invite_code,
                  lp.is_playing, lp.current_idx, lp.playlist_id
             FROM listening_party lp JOIN users u ON u.user_id = lp.host_id
            WHERE lp.party_id = :p""", {"p": pid})


@app.get("/api/parties/<int:pid>")
@login_required
def party_state(pid):
    """Polled every few seconds by every listener. Everyone sees the same track and position
    because the state lives in the database, not in the browsers."""
    p = _party_row(pid)
    if not p:
        return jsonify(error="Party not found"), 404
    if not _is_member(pid):
        return jsonify(error="Join the party first", needs_join=True, party_name=p["party_name"],
                       status=p["status"]), 403
    tracks = query(
        """SELECT s.song_id, s.song_name, s.duration, s.youtube_url, ar.artist_name,
                  ROW_NUMBER() OVER (ORDER BY ps.added_at, ps.song_id) - 1 AS idx
             FROM playlist_song ps JOIN song s ON s.song_id = ps.song_id
             JOIN album al ON al.album_id = s.album_id
             JOIN artist ar ON ar.artist_id = al.artist_id
            WHERE ps.playlist_id = :pl ORDER BY ps.added_at, ps.song_id""", {"pl": p["playlist_id"]})
    elapsed = query_one("SELECT fn_party_elapsed(:p) AS e FROM dual", {"p": pid})["e"] or 0

    # if the playing track has finished, let the database move to the next one
    if p["status"] == "LIVE" and p["is_playing"] == 1 and p["current_idx"] < len(tracks) \
            and elapsed >= tracks[p["current_idx"]]["duration"]:
        with pool.acquire() as conn:
            with conn.cursor() as cur:
                cur.callproc("sp_party_tick", [pid])
            conn.commit()
        p = _party_row(pid)
        elapsed = query_one("SELECT fn_party_elapsed(:p) AS e FROM dual", {"p": pid})["e"] or 0

    since = request.args.get("since", 0, type=int)
    members = query(
        """SELECT u.user_id, u.username, CASE WHEN u.user_id = lp.host_id THEN 1 ELSE 0 END AS is_host
             FROM party_member pm JOIN users u ON u.user_id = pm.user_id
             JOIN listening_party lp ON lp.party_id = pm.party_id
            WHERE pm.party_id = :p ORDER BY is_host DESC, pm.joined_at""", {"p": pid})
    chat = query(
        """SELECT m.msg_id, m.user_id, u.username, m.body, m.sent_at
             FROM party_message m JOIN users u ON u.user_id = m.user_id
            WHERE m.party_id = :p AND m.msg_id > :s ORDER BY m.msg_id FETCH FIRST 100 ROWS ONLY""",
        {"p": pid, "s": since})
    p.pop("playlist_id", None)
    return jsonify(party=p, tracks=tracks, elapsed=float(elapsed), members=members, chat=chat,
                   is_host=p["host_id"] == g.uid)


# ================================================================ ANNOUNCEMENTS (public read)
@app.get("/api/announcements")
def announcements():
    return jsonify(query("SELECT announcement_id, message, created_at FROM announcement "
                         "ORDER BY announcement_id DESC FETCH FIRST 3 ROWS ONLY"))


# ================================================================ ADMIN CONSOLE
@app.get("/api/admin/stats")
@admin_required
def admin_stats():
    s = query_one("""SELECT
        (SELECT COUNT(*) FROM users)                                   AS users,
        (SELECT COUNT(*) FROM users WHERE is_active = 0)               AS suspended,
        (SELECT COUNT(*) FROM users WHERE user_role = 'ADMIN')         AS admins,
        (SELECT COUNT(*) FROM artist)                                  AS artists,
        (SELECT COUNT(*) FROM song)                                    AS songs,
        (SELECT COUNT(*) FROM playlist)                                AS playlists,
        (SELECT COUNT(*) FROM playlist WHERE is_public = 1)            AS public_playlists,
        (SELECT COUNT(*) FROM user_follow)                             AS follows,
        (SELECT COUNT(*) FROM message)                                 AS messages,
        (SELECT COUNT(*) FROM listening_party WHERE status = 'LIVE')   AS live_parties,
        (SELECT COUNT(*) FROM listening_party)                         AS total_parties
        FROM dual""")
    s["top_followed"] = query(
        """SELECT u.username, COUNT(*) AS followers FROM user_follow f JOIN users u ON u.user_id = f.followee_id
            GROUP BY u.username ORDER BY followers DESC, u.username FETCH FIRST 5 ROWS ONLY""")
    s["top_artists"] = query(
        """SELECT ar.artist_name, COUNT(*) AS adds
             FROM playlist_song ps JOIN song s ON s.song_id = ps.song_id
             JOIN album al ON al.album_id = s.album_id
             JOIN artist ar ON ar.artist_id = al.artist_id
            GROUP BY ar.artist_name ORDER BY adds DESC, ar.artist_name FETCH FIRST 5 ROWS ONLY""")
    return jsonify(s)


@app.get("/api/admin/users")
@admin_required
def admin_users():
    q = (request.args.get("q") or "").strip()
    sql = """SELECT u.user_id, u.username, u.email, u.user_role, u.is_active, u.created_at,
                    (SELECT COUNT(*) FROM user_follow f WHERE f.followee_id = u.user_id) AS followers,
                    (SELECT COUNT(*) FROM playlist p WHERE p.user_id = u.user_id) AS playlists
               FROM users u """
    params = {}
    if q:
        sql += "WHERE UPPER(u.username) LIKE '%' || UPPER(:q) || '%' OR UPPER(u.email) LIKE '%' || UPPER(:q) || '%' "
        params["q"] = q
    sql += "ORDER BY u.user_id FETCH FIRST 100 ROWS ONLY"
    return jsonify(query(sql, params))


@app.post("/api/admin/users/<int:uid>/status")
@admin_required
def admin_user_status(uid):
    active = 1 if request.get_json(force=True).get("active") else 0
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_admin_set_status", [g.uid, uid, active])
        conn.commit()
    return jsonify(ok=True)


@app.post("/api/admin/users/<int:uid>/role")
@admin_required
def admin_user_role(uid):
    role = (request.get_json(force=True).get("role") or "").upper()
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_admin_set_role", [g.uid, uid, role])
        conn.commit()
    return jsonify(ok=True)


@app.delete("/api/admin/users/<int:uid>")
@admin_required
def admin_delete_user(uid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.callproc("sp_admin_delete_user", [g.uid, uid])
        conn.commit()
    return jsonify(ok=True)


@app.get("/api/admin/audit")
@admin_required
def admin_audit():
    return jsonify(query(
        """SELECT l.log_id, u.username AS admin, l.action, l.target_type, l.target_id, l.details, l.created_at
             FROM audit_log l LEFT JOIN users u ON u.user_id = l.admin_id
            ORDER BY l.log_id DESC FETCH FIRST 100 ROWS ONLY"""))


@app.post("/api/admin/announcements")
@admin_required
def admin_add_announcement():
    msg = (request.get_json(force=True).get("message") or "").strip()[:300]
    if not msg:
        return jsonify(error="Write a message first"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("INSERT INTO announcement (message, created_by) VALUES (:m, :u)",
                        m=msg, u=g.uid)
            audit(cur, "ANNOUNCE", "ANNOUNCEMENT", None, msg)
        conn.commit()
    return jsonify(ok=True), 201


@app.delete("/api/admin/announcements/<int:aid>")
@admin_required
def admin_del_announcement(aid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM announcement WHERE announcement_id = :a", a=aid)
            audit(cur, "DELETE_ANNOUNCEMENT", "ANNOUNCEMENT", aid)
        conn.commit()
    return jsonify(ok=True)


# ---- catalogue control: genres, songs
@app.post("/api/admin/genres")
@admin_required
def admin_add_genre():
    name = (request.get_json(force=True).get("name") or "").strip()[:50]
    if not name:
        return jsonify(error="Genre name required"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("INSERT INTO genre (genre_name) VALUES (:n)", n=name)
            audit(cur, "ADD_GENRE", "GENRE", None, name)
        conn.commit()
    return jsonify(ok=True), 201


@app.put("/api/admin/genres/<int:gid>")
@admin_required
def admin_rename_genre(gid):
    name = (request.get_json(force=True).get("name") or "").strip()[:50]
    if not name:
        return jsonify(error="Genre name required"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE genre SET genre_name = :n WHERE genre_id = :g", n=name, g=gid)
            audit(cur, "RENAME_GENRE", "GENRE", gid, name)
        conn.commit()
    return jsonify(ok=True)


@app.delete("/api/admin/genres/<int:gid>")
@admin_required
def admin_delete_genre(gid):
    used = query_one("SELECT COUNT(*) AS n FROM song WHERE genre_id = :g", {"g": gid})["n"]
    if used:
        return jsonify(error=f"This genre is used by {used} songs. Reassign or delete them first."), 409
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM genre WHERE genre_id = :g", g=gid)
            audit(cur, "DELETE_GENRE", "GENRE", gid)
        conn.commit()
    return jsonify(ok=True)


YT_OK = re.compile(r"^https://((www|m|music)\.)?(youtube\.com|youtu\.be)/", re.I)


def yt_search(title, artist):
    """Fallback link: a YouTube search for the song, so every song has something to watch."""
    return "https://www.youtube.com/results?search_query=" + quote_plus(f"{title} {artist}")


@app.post("/api/admin/songs")
@admin_required
def admin_add_song():
    d = request.get_json(force=True)
    name = (d.get("song_name") or "").strip()[:150]
    artist_id, genre_id = d.get("artist_id"), d.get("genre_id")
    duration = int(d.get("duration") or 0)
    link = (d.get("youtube_url") or "").strip()
    if not name or not artist_id or not genre_id or duration <= 0:
        return jsonify(error="Song name, artist, genre and a duration in seconds are required"), 400
    if link and not YT_OK.match(link):
        return jsonify(error="The link must be a YouTube address starting with https://"), 400
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT artist_name FROM artist WHERE artist_id = :a", a=artist_id)
            row = cur.fetchone()
            if not row:
                return jsonify(error="Artist not found"), 404
            artist_name = row[0]
            album_name = (d.get("album_name") or "").strip()[:150] or artist_name + " - Singles"
            cur.execute("SELECT album_id FROM album WHERE artist_id = :a AND album_name = :n",
                        a=artist_id, n=album_name)
            row = cur.fetchone()
            if row:
                album_id = row[0]
            else:
                nid = cur.var(int)
                cur.execute("INSERT INTO album (album_name, release_date, artist_id) VALUES (:n, SYSDATE, :a) "
                            "RETURNING album_id INTO :id", n=album_name, a=artist_id, id=nid)
                album_id = nid.getvalue()[0]
            sid = cur.var(int)
            cur.execute("INSERT INTO song (song_name, duration, album_id, genre_id, youtube_url) "
                        "VALUES (:n, :d, :al, :g, :y) RETURNING song_id INTO :id",
                        n=name, d=duration, al=album_id, g=int(genre_id),
                        y=link or yt_search(name, artist_name), id=sid)
            song_id = sid.getvalue()[0]
            audit(cur, "ADD_SONG", "SONG", song_id, name)
        conn.commit()
    return jsonify(song_id=song_id), 201


@app.put("/api/admin/songs/<int:sid>/youtube")
@admin_required
def admin_set_song_link(sid):
    """Set a direct YouTube link for a song. An empty link resets it to a YouTube search."""
    link = (request.get_json(force=True).get("url") or "").strip()
    if link and not YT_OK.match(link):
        return jsonify(error="The link must be a YouTube address starting with https://"), 400
    song = query_one("""SELECT s.song_name, ar.artist_name FROM song s
                          JOIN album al ON al.album_id = s.album_id
                          JOIN artist ar ON ar.artist_id = al.artist_id
                         WHERE s.song_id = :s""", {"s": sid})
    if not song:
        return jsonify(error="Song not found"), 404
    link = link or yt_search(song["song_name"], song["artist_name"])
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("UPDATE song SET youtube_url = :u WHERE song_id = :s", u=link[:300], s=sid)
            audit(cur, "SET_SONG_LINK", "SONG", sid, song["song_name"])
        conn.commit()
    return jsonify(ok=True, url=link)


@app.delete("/api/admin/songs/<int:sid>")
@admin_required
def admin_delete_song(sid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM song WHERE song_id = :s", s=sid)
            if cur.rowcount == 0:
                return jsonify(error="Song not found"), 404
            audit(cur, "DELETE_SONG", "SONG", sid)
        conn.commit()
    return jsonify(ok=True)


# ---- moderation: parties and playlists
@app.get("/api/admin/parties")
@admin_required
def admin_parties():
    return jsonify(query(
        """SELECT lp.party_id, lp.party_name, u.username AS host, lp.status, lp.created_at,
                  (SELECT COUNT(*) FROM party_member pm WHERE pm.party_id = lp.party_id) AS listeners
             FROM listening_party lp JOIN users u ON u.user_id = lp.host_id
            ORDER BY lp.party_id DESC FETCH FIRST 50 ROWS ONLY"""))


@app.post("/api/admin/parties/cleanup")
@admin_required
def admin_party_cleanup():
    hours = float(request.get_json(force=True).get("hours", 6))
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            out = cur.var(int)
            cur.callproc("sp_cleanup_stale_parties", [g.uid, hours, out])   # explicit cursor
            ended = out.getvalue()
        conn.commit()
    return jsonify(ended=ended)


@app.get("/api/admin/playlists")
@admin_required
def admin_playlists():
    return jsonify(query(
        """SELECT p.playlist_id, p.playlist_name, p.is_public, u.username AS owner,
                  (SELECT COUNT(*) FROM playlist_song ps WHERE ps.playlist_id = p.playlist_id) AS song_count
             FROM playlist p JOIN users u ON u.user_id = p.user_id
            ORDER BY p.is_public DESC, p.playlist_id DESC FETCH FIRST 50 ROWS ONLY"""))


@app.delete("/api/admin/playlists/<int:pid>")
@admin_required
def admin_delete_playlist(pid):
    with pool.acquire() as conn:
        with conn.cursor() as cur:
            cur.execute("DELETE FROM playlist WHERE playlist_id = :p", p=pid)
            if cur.rowcount == 0:
                return jsonify(error="Playlist not found"), 404
            audit(cur, "DELETE_PLAYLIST", "PLAYLIST", pid)
        conn.commit()
    return jsonify(ok=True)


# ---------------------------------------------------------------- startup
def ensure_admin():
    """Creates a default admin account the first time the app runs."""
    if not query_one("SELECT 1 AS ok FROM users WHERE user_role = 'ADMIN'"):
        with pool.acquire() as conn:
            with conn.cursor() as cur:
                cur.execute(
                    "INSERT INTO users (username, email, password_hash, user_role) "
                    "VALUES ('admin', 'admin@music.com', :p, 'ADMIN')",
                    p=generate_password_hash("admin123"))
            conn.commit()
        print("Created default admin: admin@music.com / admin123")


if __name__ == "__main__":
    ensure_admin()
    app.run(debug=True, port=5000)
