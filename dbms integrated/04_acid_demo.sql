-- =====================================================================
-- Music Recommendation System - Step 4: ACID properties demo
-- Run:  sqlplus music/music123@//localhost:1521/ORCLPDB @04_acid_demo.sql
-- Parts A, C and D run in ONE session. Part I (Isolation) needs TWO
-- SQL*Plus windows and is written as steps to type by hand.
-- All test data is cleaned up at the end.
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON
SET LINESIZE 200 PAGESIZE 50
SET AUTOCOMMIT OFF

-- Make sure earlier runs left nothing behind
DELETE FROM artist WHERE artist_name LIKE 'ACID %';
COMMIT;

-- =====================================================================
-- A - ATOMICITY: a transaction is all-or-nothing
-- Two inserts in one transaction. The 2nd breaks a CHECK constraint
-- (popularity 150), so the 1st must be undone as well.
-- =====================================================================
PROMPT
PROMPT === A. ATOMICITY: failed transaction leaves no partial data ===
PROMPT Before: artists named 'ACID %' (expect 0)
SELECT COUNT(*) AS acid_artists FROM artist WHERE artist_name LIKE 'ACID %';

BEGIN
  INSERT INTO artist (artist_name, popularity) VALUES ('ACID Good', 60);
  INSERT INTO artist (artist_name, popularity) VALUES ('ACID Bad', 150);  -- fails CK
  COMMIT;
EXCEPTION
  WHEN OTHERS THEN
    ROLLBACK;
    DBMS_OUTPUT.PUT_LINE('Error caught, transaction rolled back: ' || SQLERRM);
END;
/

PROMPT After: still 0, because 'ACID Good' was rolled back with the failed insert
SELECT COUNT(*) AS acid_artists FROM artist WHERE artist_name LIKE 'ACID %';

PROMPT
PROMPT ** Atomicity with a SAVEPOINT (partial rollback) **
INSERT INTO artist (artist_name, popularity) VALUES ('ACID Keep', 70);
SAVEPOINT after_keep;`
INSERT INTO artist (artist_name, popularity) VALUES ('ACID Undo', 40);
PROMPT Both rows visible inside the transaction (expect 2)
SELECT COUNT(*) AS acid_artists FROM artist WHERE artist_name LIKE 'ACID %';
ROLLBACK TO after_keep;
PROMPT After ROLLBACK TO SAVEPOINT only 'ACID Keep' remains (expect 1)
SELECT artist_name FROM artist WHERE artist_name LIKE 'ACID %';
ROLLBACK;
PROMPT After full ROLLBACK nothing remains (expect 0)
SELECT COUNT(*) AS acid_artists FROM artist WHERE artist_name LIKE 'ACID %';

-- =====================================================================
-- C - CONSISTENCY: the database moves from one valid state to another
-- Constraints reject invalid data; cascades and the trigger keep
-- related tables in step.
-- =====================================================================
PROMPT
PROMPT === C. CONSISTENCY: constraints block invalid data ===
PROMPT Each of these must FAIL (CHECK, UNIQUE, FOREIGN KEY):
INSERT INTO artist (artist_name, popularity) VALUES ('ACID Invalid', 150);
INSERT INTO genre (genre_name) VALUES ('Pop');
INSERT INTO song (song_name, duration, album_id, genre_id) VALUES ('ACID Ghost', 200, 999999, 1);
ROLLBACK;

PROMPT
PROMPT ** Consistency across tables: create an artist with genres, then delete it **
INSERT INTO artist (artist_name, popularity) VALUES ('ACID Cascade', 55);
INSERT INTO artist_genre (artist_id, genre_id)
SELECT a.artist_id, g.genre_id FROM artist a, genre g
 WHERE a.artist_name = 'ACID Cascade' AND g.genre_name IN ('Pop', 'Rock');
COMMIT;

PROMPT Trigger built relationship rows automatically (expect > 0)
SELECT COUNT(*) AS relationships FROM artist_relationship
 WHERE artist_id_1 = (SELECT artist_id FROM artist WHERE artist_name = 'ACID Cascade');

DELETE FROM artist WHERE artist_name = 'ACID Cascade';
COMMIT;

PROMPT After delete there must be NO orphan rows (all counts 0)
SELECT (SELECT COUNT(*) FROM artist_genre        WHERE artist_id   NOT IN (SELECT artist_id FROM artist)) AS orphan_artist_genre,
       (SELECT COUNT(*) FROM album               WHERE artist_id   NOT IN (SELECT artist_id FROM artist)) AS orphan_albums,
       (SELECT COUNT(*) FROM artist_relationship WHERE artist_id_1 NOT IN (SELECT artist_id FROM artist)
                                                    OR artist_id_2 NOT IN (SELECT artist_id FROM artist)) AS orphan_relationships
  FROM dual;

-- =====================================================================
-- D - DURABILITY: committed data survives a disconnect
-- =====================================================================
PROMPT
PROMPT === D. DURABILITY: committed data survives a new session ===
INSERT INTO artist (artist_name, popularity) VALUES ('ACID Durable', 55);
COMMIT;
PROMPT Committed. Disconnecting and reconnecting as a brand-new session...
CONNECT music/music123@//localhost:1521/ORCLPDB
SET SERVEROUTPUT ON
SET AUTOCOMMIT OFF
PROMPT The committed row is still there (expect 1 row)
SELECT artist_name, popularity FROM artist WHERE artist_name = 'ACID Durable';

-- Cleanup
DELETE FROM artist WHERE artist_name LIKE 'ACID %';
COMMIT;

PROMPT
PROMPT === Parts A, C, D done. Part I (Isolation) needs two windows: see below ===

-- =====================================================================
-- I - ISOLATION  (type by hand, using TWO SQL*Plus windows)
-- Oracle default = READ COMMITTED: you never see another session's
-- uncommitted changes, and writers do not block readers.
--
-- WINDOW 1                                   WINDOW 2
-- ---------------------------------------    -------------------------------------------
-- sqlplus music/music123@//localhost:1521/ORCLPDB   (same login in a 2nd window)
--
-- 1) UPDATE artist SET popularity = 1
--     WHERE artist_name = 'Coldplay';
--    (do NOT commit)
--                                             2) SELECT popularity FROM artist
--                                                 WHERE artist_name = 'Coldplay';
--                                                -> still 90. Uncommitted change is invisible.
--
--                                             3) UPDATE artist SET popularity = 5
--                                                 WHERE artist_name = 'Coldplay';
--                                                -> HANGS: row is locked by Window 1.
--
-- 4) ROLLBACK;
--    (lock released)
--                                             -> the UPDATE in Window 2 now completes.
--                                             5) ROLLBACK;   (restore Coldplay to 90)
--
-- Optional 2nd round: repeat step 1, then COMMIT in Window 1. Window 2's
-- SELECT now shows 1 (committed changes become visible). Reset afterwards with:
--     UPDATE artist SET popularity = 90 WHERE artist_name = 'Coldplay'; COMMIT;
-- =====================================================================
