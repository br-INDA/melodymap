-- =====================================================================
-- Music Recommendation System - Step 5: cursor, function, trigger demos
-- Run:  sqlplus music/music123@//localhost:1521/ORCLPDB @05_cursor_trigger_demo.sql
-- Everything that changes data is rolled back at the end.
-- (The compound trigger on artist_genre is demonstrated in
--  03_demo_queries.sql, test 5, and in 04_acid_demo.sql, part C.)
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON
SET LINESIZE 200 PAGESIZE 50
SET AUTOCOMMIT OFF

-- =====================================================================
-- 1. EXPLICIT CURSOR with a parameter: OPEN, FETCH, CLOSE
--    and the cursor attributes %ISOPEN, %ROWCOUNT, %NOTFOUND
-- =====================================================================
PROMPT
PROMPT === 1. EXPLICIT CURSOR: top 5 matches for Coldplay ===
DECLARE
  CURSOR c_top (p_artist_id NUMBER) IS
    SELECT a.artist_name, r.similarity_score
      FROM artist_relationship r
      JOIN artist a ON a.artist_id = r.artist_id_2
     WHERE r.artist_id_1 = p_artist_id
     ORDER BY r.similarity_score DESC;

  v_id    artist.artist_id%TYPE;
  v_name  artist.artist_name%TYPE;
  v_score artist_relationship.similarity_score%TYPE;
BEGIN
  SELECT artist_id INTO v_id FROM artist WHERE artist_name = 'Coldplay';

  IF c_top%ISOPEN THEN
    DBMS_OUTPUT.PUT_LINE('Cursor is open');
  ELSE
    DBMS_OUTPUT.PUT_LINE('Cursor is closed (before OPEN)');
  END IF;

  OPEN c_top(v_id);
  LOOP
    FETCH c_top INTO v_name, v_score;
    EXIT WHEN c_top%NOTFOUND OR c_top%ROWCOUNT > 5;
    DBMS_OUTPUT.PUT_LINE(c_top%ROWCOUNT || '. ' || RPAD(v_name, 22) || TO_CHAR(v_score, '0.000'));
  END LOOP;
  DBMS_OUTPUT.PUT_LINE('Rows fetched so far (%ROWCOUNT): ' || c_top%ROWCOUNT);
  CLOSE c_top;

  IF NOT c_top%ISOPEN THEN
    DBMS_OUTPUT.PUT_LINE('Cursor is closed (after CLOSE)');
  END IF;
END;
/

-- =====================================================================
-- 2. REF CURSOR: consume the SYS_REFCURSOR returned by fn_recommend
--    (this is the same function the Flask backend calls)
-- =====================================================================
PROMPT
PROMPT === 2. REF CURSOR: fn_recommend read row by row in PL/SQL (Drake, top 5) ===
DECLARE
  rc       SYS_REFCURSOR;
  v_id     NUMBER;
  v_aid    NUMBER;
  v_name   VARCHAR2(100);
  v_pop    NUMBER;
  v_gsim   NUMBER;
  v_weight NUMBER;
  v_score  NUMBER;
  v_genres VARCHAR2(200);
BEGIN
  SELECT artist_id INTO v_id FROM artist WHERE artist_name = 'Drake';
  rc := fn_recommend(v_id, 5);
  LOOP
    FETCH rc INTO v_aid, v_name, v_pop, v_gsim, v_weight, v_score, v_genres;
    EXIT WHEN rc%NOTFOUND;
    DBMS_OUTPUT.PUT_LINE(RPAD(v_name, 20) || TO_CHAR(v_score, '0.000') || '  ' || v_genres);
  END LOOP;
  CLOSE rc;
END;
/

-- =====================================================================
-- 3. SCALAR FUNCTION: fn_similarity (returns 0 when artists share no genre)
-- =====================================================================
PROMPT
PROMPT === 3. FUNCTION fn_similarity: related pair vs unrelated pair ===
COLUMN pair FORMAT A34
SELECT 'Coldplay vs Imagine Dragons' AS pair,
       fn_similarity((SELECT artist_id FROM artist WHERE artist_name = 'Coldplay'),
                     (SELECT artist_id FROM artist WHERE artist_name = 'Imagine Dragons')) AS score
  FROM dual
UNION ALL
SELECT 'Coldplay vs Diana Krall (no shared genre)',
       fn_similarity((SELECT artist_id FROM artist WHERE artist_name = 'Coldplay'),
                     (SELECT artist_id FROM artist WHERE artist_name = 'Diana Krall'))
  FROM dual;

-- =====================================================================
-- 4. TRIGGER trg_users_email_norm (BEFORE INSERT OR UPDATE OF email)
-- =====================================================================
PROMPT
PROMPT === 4a. Email trigger on INSERT: messy input is stored lowercased and trimmed ===
INSERT INTO users (username, email, password_hash)
VALUES ('trgtest', '   TeSt.User@Music.COM  ', 'x');
SELECT username, '[' || email || ']' AS stored_email FROM users WHERE username = 'trgtest';

PROMPT
PROMPT === 4b. Email trigger on UPDATE ===
UPDATE users SET email = '  NEW.Mail@MUSIC.com ' WHERE username = 'trgtest';
SELECT username, '[' || email || ']' AS stored_email FROM users WHERE username = 'trgtest';

PROMPT
PROMPT === 4c. Because of the trigger, a different-case duplicate email is rejected (must FAIL) ===
INSERT INTO users (username, email, password_hash)
VALUES ('trgdup', 'ADMIN@MUSIC.COM', 'x');

ROLLBACK;
PROMPT
PROMPT Test rows rolled back. Demo complete.
