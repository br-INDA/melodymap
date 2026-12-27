-- =====================================================================
-- Music Recommendation System - Step 2: PL/SQL (procedures, function,
-- cursor, triggers) + performance demo
-- Run as user MUSIC:  @02_plsql.sql
-- =====================================================================
SET DEFINE OFF;
SET SERVEROUTPUT ON;
SET LINESIZE 200;
SET PAGESIZE 100;

-- ---------------------------------------------------------------------
-- 1. PROCEDURE (uses an explicit CURSOR):
--    Recomputes similarity between ONE artist and every other artist.
--    genre_similarity      = Jaccard index of the two genre sets
--    popularity closeness  = 1 - |popA - popB| / 100
--    similarity_score      = 0.7 * genre_similarity + 0.3 * closeness
--    recommendation_weight = score scaled by target artist's popularity
--    Both directions (A->B and B->A) are stored so lookups by
--    artist_id_1 use a single index.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_refresh_artist (p_artist_id IN NUMBER) IS
  v_pop        NUMBER;
  v_cnt_a      NUMBER;
  v_gsim       NUMBER;
  v_closeness  NUMBER;
  v_score      NUMBER;
  v_weight     NUMBER;

  CURSOR c_other IS
    SELECT o.artist_id,
           o.popularity,
           (SELECT COUNT(*) FROM artist_genre g WHERE g.artist_id = o.artist_id) AS cnt_b,
           (SELECT COUNT(*)
              FROM artist_genre x JOIN artist_genre y ON x.genre_id = y.genre_id
             WHERE x.artist_id = p_artist_id AND y.artist_id = o.artist_id)      AS common
      FROM artist o
     WHERE o.artist_id <> p_artist_id;
BEGIN
  BEGIN
    SELECT popularity INTO v_pop FROM artist WHERE artist_id = p_artist_id;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN;   -- artist is being deleted, nothing to do
  END;

  SELECT COUNT(*) INTO v_cnt_a FROM artist_genre WHERE artist_id = p_artist_id;

  DELETE FROM artist_relationship
   WHERE artist_id_1 = p_artist_id OR artist_id_2 = p_artist_id;

  FOR r IN c_other LOOP
    IF r.common > 0 THEN
      v_gsim      := r.common / (v_cnt_a + r.cnt_b - r.common);
      v_closeness := 1 - ABS(v_pop - r.popularity) / 100;
      v_score     := ROUND(0.7 * v_gsim + 0.3 * v_closeness, 3);
      v_weight    := ROUND(v_score * (0.5 + r.popularity / 200), 3);

      INSERT INTO artist_relationship
        (artist_id_1, artist_id_2, genre_similarity, recommendation_weight, similarity_score)
      VALUES (p_artist_id, r.artist_id, ROUND(v_gsim, 3), v_weight, v_score);

      INSERT INTO artist_relationship
        (artist_id_1, artist_id_2, genre_similarity, recommendation_weight, similarity_score)
      VALUES (r.artist_id, p_artist_id, ROUND(v_gsim, 3), v_weight, v_score);
    END IF;
  END LOOP;
END sp_refresh_artist;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 2. PROCEDURE: rebuild the whole artist graph
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_compute_all_relationships IS
  v_count NUMBER;
BEGIN
  DELETE FROM artist_relationship;
  FOR a IN (SELECT artist_id FROM artist ORDER BY artist_id) LOOP
    sp_refresh_artist(a.artist_id);
  END LOOP;

  SELECT COUNT(*) INTO v_count FROM artist_relationship;
  DBMS_OUTPUT.PUT_LINE('Relationships stored: ' || v_count);
  COMMIT;
END sp_compute_all_relationships;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 3. FUNCTION: top-N recommendations for an artist (used by Flask)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_recommend (
  p_artist_id IN NUMBER,
  p_limit     IN NUMBER DEFAULT 10
) RETURN SYS_REFCURSOR IS
  rc SYS_REFCURSOR;
BEGIN
  OPEN rc FOR
    SELECT a.artist_id,
           a.artist_name,
           a.popularity,
           r.genre_similarity,
           r.recommendation_weight,
           r.similarity_score,
           (SELECT LISTAGG(g.genre_name, ', ') WITHIN GROUP (ORDER BY g.genre_name)
              FROM artist_genre ag JOIN genre g ON g.genre_id = ag.genre_id
             WHERE ag.artist_id = a.artist_id) AS genres
      FROM artist_relationship r
      JOIN artist a ON a.artist_id = r.artist_id_2
     WHERE r.artist_id_1 = p_artist_id
     ORDER BY r.similarity_score DESC, r.recommendation_weight DESC
     FETCH FIRST p_limit ROWS ONLY;
  RETURN rc;
END fn_recommend;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 4. FUNCTION: similarity between two specific artists (scalar)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_similarity (
  p_a IN NUMBER,
  p_b IN NUMBER
) RETURN NUMBER IS
  v_score NUMBER;
BEGIN
  SELECT similarity_score INTO v_score
    FROM artist_relationship
   WHERE artist_id_1 = p_a AND artist_id_2 = p_b;
  RETURN v_score;
EXCEPTION
  WHEN NO_DATA_FOUND THEN RETURN 0;
END fn_similarity;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 5. TRIGGER (compound): whenever an artist's genres change, the
--    relationship graph for that artist is refreshed automatically.
--    Compound trigger avoids the "mutating table" error.
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_artist_genre_refresh
FOR INSERT OR DELETE ON artist_genre
COMPOUND TRIGGER
  TYPE t_ids IS TABLE OF NUMBER INDEX BY PLS_INTEGER;
  g_ids t_ids;

  AFTER EACH ROW IS
  BEGIN
    g_ids(NVL(:NEW.artist_id, :OLD.artist_id)) := 1;   -- key = artist_id (dedupes)
  END AFTER EACH ROW;

  AFTER STATEMENT IS
    i PLS_INTEGER;
  BEGIN
    i := g_ids.FIRST;
    WHILE i IS NOT NULL LOOP
      sp_refresh_artist(i);
      i := g_ids.NEXT(i);
    END LOOP;
  END AFTER STATEMENT;
END trg_artist_genre_refresh;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 6. TRIGGER: normalise emails (integrity + clean login lookups)
-- ---------------------------------------------------------------------
CREATE OR REPLACE TRIGGER trg_users_email_norm
BEFORE INSERT OR UPDATE OF email ON users
FOR EACH ROW
BEGIN
  :NEW.email := LOWER(TRIM(:NEW.email));
END trg_users_email_norm;
/
SHOW ERRORS

-- ---------------------------------------------------------------------
-- 7. Build the graph now
-- ---------------------------------------------------------------------
EXEC sp_compute_all_relationships;

-- ---------------------------------------------------------------------
-- 8. Test: top 5 recommendations for Coldplay
-- ---------------------------------------------------------------------
COLUMN artist_name FORMAT A22
COLUMN genres      FORMAT A34
VAR rc REFCURSOR
DECLARE
  v_id NUMBER;
BEGIN
  SELECT artist_id INTO v_id FROM artist WHERE artist_name = 'Coldplay';
  :rc := fn_recommend(v_id, 5);
END;
/
PRINT rc

-- ---------------------------------------------------------------------
-- 9. Performance demo (CO5): gather stats + EXPLAIN PLAN
-- ---------------------------------------------------------------------
BEGIN
  DBMS_STATS.GATHER_SCHEMA_STATS(USER);
END;
/

EXPLAIN PLAN FOR
  SELECT a.artist_name, r.similarity_score
    FROM artist_relationship r JOIN artist a ON a.artist_id = r.artist_id_2
   WHERE r.artist_id_1 = 8
   ORDER BY r.similarity_score DESC;
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY);
