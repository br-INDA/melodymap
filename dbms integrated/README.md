# Tunemap - Music Melody Map (DBMS project)

Oracle 19c + Flask + a single-page frontend. Artists are linked by a similarity score computed
inside the database (PL/SQL). Users follow each other, chat, share playlists and hold group
listening parties. Every song has a YouTube link. Admins get a full console with an audit trail.

## First-time setup (run from this folder, as user MUSIC)
```
sqlplus music/music123@//localhost:1521/ORCLPDB
@01_schema_data.sql
@02_plsql.sql
@06_social_schema.sql
@07_social_plsql.sql
@10_catalog_songs.sql
@08_social_seed.sql
EXIT
```
Then:
```
pip install -r requirements.txt
python app.py
```
Open http://localhost:5000. First start creates the admin account admin@music.com / admin123.

## Upgrading a database that already has 01, 02, 06 and 07
```
@07_social_plsql.sql      (applies the 90% cap on taste match)
@10_catalog_songs.sql     (102 real songs + YouTube links; playlists keep working)
@08_social_seed.sql       (20 demo users; replaces the old @demo.com users)
```
Restart `python app.py` and press Ctrl+F5 in the browser so it loads the new page.

## Logins
| Account | Email | Password |
|---|---|---|
| Admin | admin@music.com | admin123 |
| 20 demo users | maya@demo.com, ananya, isha, tara, sana, vikram, karan, dev, leo, rahul, nikhil, arjun, priya, meera, simran, kavya, neha, zoya, aditya, rohan (all @demo.com) | demo123 |

## Several accounts at once
One browser can hold several logged-in accounts, and every tab uses its own. Open two tabs, log in
as maya in the first, then in the second tab press Accounts, "Log in with another account" and sign in
as admin. Both tabs keep working side by side. "Accounts" also switches a tab to another account.

## Similarity map
On every artist page the artist sits in the centre and similar artists are placed on concentric rings.
The closer an artist is to the centre, the more similar it is; as similarity drops the ring gets larger.
Each ring is labelled with a match percentage. Hover for details, click an artist to re-centre on it.

## Admin
Admins can suspend or activate users, make or remove admins, delete users, manage genres, songs and
playlists, end parties, publish announcements and read the audit log. Admins cannot reset or view
user passwords.

## YouTube links
Each song has a Watch button (artist page, playlists, shared playlists, listening party). The links
open a YouTube search for that song. An admin can paste a direct video link on the artist page
("Set link") or when adding a song (Admin, Content).

## Taste match
Taste match between two users = 60% shared artists + 40% shared genres, capped at 90%.
The demo users range from about 5% to 90%.

## Demo scripts
| File | Shows |
|---|---|
| 03_demo_queries.sql | joins, aggregates, subqueries, set operators, constraint errors |
| 04_acid_demo.sql | atomicity, consistency, durability, isolation (two windows) |
| 05_cursor_trigger_demo.sql | explicit cursor, REF CURSOR, email trigger |
| 09_social_demo.sql | taste match, follow trigger, message guard, party life cycle, admin safeguards |

Environment variables (optional): DB_USER, DB_PASS, DB_DSN, SECRET_KEY.
