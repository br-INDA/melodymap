-- =====================================================================
-- Music Recommendation System - Step 4: demo queries (CO1 evidence)
-- Run:  sqlplus music/music123@//localhost:1521/ORCLPDB @03_demo_queries.sql
-- Everything that changes data is rolled back at the end.
-- =====================================================================
SET LINESIZE 200 PAGESIZE 50 DEFINE OFF
COLUMN artist_name FORMAT A22
COLUMN genre_name  FORMAT A14
COLUMN album_name  FORMAT A28
COLUMN song_name   FORMAT A28

PROMPT
PROMPT === 1. JOIN (3 tables): songs by Coldplay ===
SELECT ar.artist_name, al.album_name, s.song_name, s.duration
  FROM artist ar
  JOIN album al ON al.artist_id = ar.artist_id
  JOIN song  s  ON s.album_id   = al.album_id
 WHERE ar.artist_name = 'Coldplay';

PROMPT
PROMPT === 2. GROUP BY / HAVING: genres with 3+ artists ===
SELECT g.genre_name, COUNT(*) AS artists, ROUND(AVG(a.popularity), 1) AS avg_popularity
  FROM genre g
  JOIN artist_genre ag ON ag.genre_id = g.genre_id
  JOIN artist a        ON a.artist_id = ag.artist_id
 GROUP BY g.genre_name
HAVING COUNT(*) >= 3
 ORDER BY artists DESC;

PROMPT
PROMPT === 3. SUBQUERY: artists more popular than the average ===
SELECT artist_name, popularity
  FROM artist
 WHERE popularity > (SELECT AVG(popularity) FROM artist)
 ORDER BY popularity DESC;

PROMPT
PROMPT === 4a. SET OPERATION (INTERSECT): artists in both Pop and Rock ===
SELECT artist_name FROM artist WHERE artist_id IN (
  SELECT ag.artist_id FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id WHERE g.genre_name = 'Pop'
  INTERSECT
  SELECT ag.artist_id FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id WHERE g.genre_name = 'Rock');

PROMPT
PROMPT === 4b. SET OPERATION (MINUS): Rock artists that are not Pop ===
SELECT artist_name FROM artist WHERE artist_id IN (
  SELECT ag.artist_id FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id WHERE g.genre_name = 'Rock'
  MINUS
  SELECT ag.artist_id FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id WHERE g.genre_name = 'Pop');

PROMPT
PROMPT === 5. TRIGGER DEMO: adding a genre rebuilds Norah Jones's matches automatically ===
SELECT COUNT(*) AS matches_before
  FROM artist_relationship
 WHERE artist_id_1 = (SELECT artist_id FROM artist WHERE artist_name = 'Norah Jones');

INSERT INTO artist_genre (artist_id, genre_id)
SELECT a.artist_id, g.genre_id FROM artist a, genre g
 WHERE a.artist_name = 'Norah Jones' AND g.genre_name = 'Rock';

SELECT COUNT(*) AS matches_after
  FROM artist_relationship
 WHERE artist_id_1 = (SELECT artist_id FROM artist WHERE artist_name = 'Norah Jones');

ROLLBACK;

PROMPT
PROMPT === 6. INTEGRITY CONSTRAINTS: each of these should FAIL ===
PROMPT Test: popularity 150 (CHECK)
INSERT INTO artist (artist_name, popularity) VALUES ('Bad Artist', 150);
PROMPT Test: duplicate email (UNIQUE)
INSERT INTO users (username, email, password_hash) VALUES ('x', 'admin@music.com', 'h');
PROMPT Test: artist related to itself (CHECK)
INSERT INTO artist_relationship (artist_id_1, artist_id_2) VALUES (1, 1);
PROMPT Test: song with a missing album (FOREIGN KEY)
INSERT INTO song (song_name, duration, album_id, genre_id) VALUES ('Ghost', 200, 999999, 1);
ROLLBACK;

PROMPT
PROMPT === 7. PL/SQL FUNCTION: top 5 matches for Drake ===
COLUMN genres FORMAT A32
VAR rc REFCURSOR
DECLARE v NUMBER;
BEGIN
  SELECT artist_id INTO v FROM artist WHERE artist_name = 'Drake';
  :rc := fn_recommend(v, 5);
END;
/
PRINT rc
