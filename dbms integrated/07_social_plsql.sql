-- =====================================================================
-- Tunemap - Step 7: PL/SQL for social features and admin controls
-- Run AFTER 06_social_schema.sql, as user MUSIC:   @07_social_plsql.sql
-- Contains: 3 helper functions, 2 matching functions, 9 procedures, 2 triggers
-- Error codes used with RAISE_APPLICATION_ERROR: -20020 .. -20062
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON

-- ---------------------------------------------------------------------
-- Helper: seconds elapsed since a timestamp
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_secs_since (p_ts IN TIMESTAMP WITH TIME ZONE)
RETURN NUMBER IS
  d INTERVAL DAY TO SECOND;
BEGIN
  IF p_ts IS NULL THEN
    RETURN 0;
  END IF;
  d := SYSTIMESTAMP - p_ts;
  RETURN EXTRACT(DAY FROM d) * 86400 + EXTRACT(HOUR FROM d) * 3600
       + EXTRACT(MINUTE FROM d) * 60 + EXTRACT(SECOND FROM d);
END fn_secs_since;
/

-- ---------------------------------------------------------------------
-- Helper: the song at a 0-based position of a playlist
-- (same ordering the app uses: added_at, then song_id)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_playlist_song_at (p_playlist IN NUMBER, p_idx IN NUMBER)
RETURN NUMBER IS
  v_song NUMBER;
BEGIN
  SELECT song_id INTO v_song
    FROM (SELECT ps.song_id,
                 ROW_NUMBER() OVER (ORDER BY ps.added_at, ps.song_id) AS rn
            FROM playlist_song ps
           WHERE ps.playlist_id = p_playlist)
   WHERE rn = p_idx + 1;
  RETURN v_song;
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN NULL;
END fn_playlist_song_at;
/

-- ---------------------------------------------------------------------
-- Helper: seconds already played of a party's current track
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_party_elapsed (p_party IN NUMBER)
RETURN NUMBER IS
  r listening_party%ROWTYPE;
BEGIN
  SELECT * INTO r FROM listening_party WHERE party_id = p_party;
  IF r.is_playing = 1 THEN
    RETURN ROUND(r.paused_elapsed + fn_secs_since(r.track_started_at), 1);
  END IF;
  RETURN r.paused_elapsed;
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RETURN 0;
END fn_party_elapsed;
/

-- ---------------------------------------------------------------------
-- Taste match between two users, 0 to 0.9 (capped at 90%)
-- 60% overlap of ARTISTS in their playlists + 40% overlap of GENRES
-- (Jaccard similarity: |A intersect B| / |A union B|)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_taste_match (p_user_a IN NUMBER, p_user_b IN NUMBER)
RETURN NUMBER IS
  v_ai NUMBER; v_au NUMBER;   -- artists: intersection / union
  v_gi NUMBER; v_gu NUMBER;   -- genres:  intersection / union
  v_art NUMBER := 0;
  v_gen NUMBER := 0;
BEGIN
  SELECT COUNT(*) INTO v_ai FROM (
    SELECT al.artist_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s  ON s.song_id  = ps.song_id
                      JOIN album al ON al.album_id = s.album_id
     WHERE p.user_id = p_user_a
    INTERSECT
    SELECT al.artist_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s  ON s.song_id  = ps.song_id
                      JOIN album al ON al.album_id = s.album_id
     WHERE p.user_id = p_user_b);

  SELECT COUNT(*) INTO v_au FROM (
    SELECT al.artist_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s  ON s.song_id  = ps.song_id
                      JOIN album al ON al.album_id = s.album_id
     WHERE p.user_id = p_user_a
    UNION
    SELECT al.artist_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s  ON s.song_id  = ps.song_id
                      JOIN album al ON al.album_id = s.album_id
     WHERE p.user_id = p_user_b);

  SELECT COUNT(*) INTO v_gi FROM (
    SELECT s.genre_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s ON s.song_id = ps.song_id
     WHERE p.user_id = p_user_a
    INTERSECT
    SELECT s.genre_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s ON s.song_id = ps.song_id
     WHERE p.user_id = p_user_b);

  SELECT COUNT(*) INTO v_gu FROM (
    SELECT s.genre_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s ON s.song_id = ps.song_id
     WHERE p.user_id = p_user_a
    UNION
    SELECT s.genre_id
      FROM playlist p JOIN playlist_song ps ON ps.playlist_id = p.playlist_id
                      JOIN song s ON s.song_id = ps.song_id
     WHERE p.user_id = p_user_b);

  IF v_au > 0 THEN v_art := v_ai / v_au; END IF;
  IF v_gu > 0 THEN v_gen := v_gi / v_gu; END IF;
  RETURN LEAST(ROUND(0.6 * v_art + 0.4 * v_gen, 3), 0.9);   -- capped at 90%: even identical taste is never shown as 100%
END fn_taste_match;
/

-- ---------------------------------------------------------------------
-- People you may like: users you do not follow yet, best taste match first
-- Returns a SYS_REFCURSOR (same pattern as fn_recommend)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_suggest_friends (p_user IN NUMBER, p_limit IN NUMBER DEFAULT 8)
RETURN SYS_REFCURSOR IS
  rc SYS_REFCURSOR;
BEGIN
  OPEN rc FOR
    SELECT * FROM (
      SELECT u.user_id, u.username, u.bio,
             fn_taste_match(p_user, u.user_id) AS match_score,
             NVL(fc.followers, 0) AS followers
        FROM users u
        LEFT JOIN (SELECT followee_id, COUNT(*) AS followers
                     FROM user_follow GROUP BY followee_id) fc
               ON fc.followee_id = u.user_id
       WHERE u.user_id <> p_user
         AND u.is_active = 1
         AND u.user_role = 'USER'
         AND NOT EXISTS (SELECT 1 FROM user_follow f
                          WHERE f.follower_id = p_user AND f.followee_id = u.user_id)
       ORDER BY match_score DESC, followers DESC, u.username)
     WHERE ROWNUM <= p_limit;
  RETURN rc;
END fn_suggest_friends;
/

-- ---------------------------------------------------------------------
-- Follow / unfollow in one call. o_following = 1 after following, 0 after unfollowing
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_follow_toggle (
  p_follower  IN  NUMBER,
  p_followee  IN  NUMBER,
  o_following OUT NUMBER
) IS
  v_ok NUMBER;
BEGIN
  IF p_follower = p_followee THEN
    RAISE_APPLICATION_ERROR(-20050, 'You cannot follow yourself');
  END IF;
  SELECT COUNT(*) INTO v_ok FROM users WHERE user_id = p_followee AND is_active = 1;
  IF v_ok = 0 THEN
    RAISE_APPLICATION_ERROR(-20051, 'User not found');
  END IF;

  DELETE FROM user_follow WHERE follower_id = p_follower AND followee_id = p_followee;
  IF SQL%ROWCOUNT > 0 THEN
    o_following := 0;
  ELSE
    INSERT INTO user_follow (follower_id, followee_id) VALUES (p_follower, p_followee);
    o_following := 1;
  END IF;
END sp_follow_toggle;
/

-- ---------------------------------------------------------------------
-- Listening parties
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_create_party (
  p_user      IN  NUMBER,
  p_name      IN  VARCHAR2,
  p_playlist  IN  NUMBER,
  o_party_id  OUT NUMBER,
  o_code      OUT VARCHAR2
) IS
  v_owner NUMBER;
  v_cnt   NUMBER;
  v_name  VARCHAR2(80) := SUBSTR(TRIM(p_name), 1, 80);
BEGIN
  IF v_name IS NULL THEN
    RAISE_APPLICATION_ERROR(-20033, 'Give the party a name');
  END IF;
  BEGIN
    SELECT user_id INTO v_owner FROM playlist WHERE playlist_id = p_playlist;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20030, 'Playlist not found');
  END;
  IF v_owner <> p_user THEN
    RAISE_APPLICATION_ERROR(-20031, 'You can only host a party with your own playlist');
  END IF;
  SELECT COUNT(*) INTO v_cnt FROM playlist_song WHERE playlist_id = p_playlist;
  IF v_cnt = 0 THEN
    RAISE_APPLICATION_ERROR(-20032, 'Add songs to the playlist before starting a party');
  END IF;

  o_code := DBMS_RANDOM.STRING('U', 6);
  INSERT INTO listening_party (party_name, host_id, playlist_id, invite_code)
  VALUES (v_name, p_user, p_playlist, o_code)
  RETURNING party_id INTO o_party_id;

  INSERT INTO party_member (party_id, user_id) VALUES (o_party_id, p_user);
  INSERT INTO activity_feed (user_id, action_type, ref_text, ref_id)
  VALUES (p_user, 'PARTY', v_name, o_party_id);
END sp_create_party;
/

CREATE OR REPLACE PROCEDURE sp_join_party (p_party IN NUMBER, p_user IN NUMBER) IS
  v_status VARCHAR2(5);
  v_cnt    NUMBER;
BEGIN
  BEGIN
    SELECT status INTO v_status FROM listening_party WHERE party_id = p_party;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20034, 'Party not found');
  END;
  IF v_status <> 'LIVE' THEN
    RAISE_APPLICATION_ERROR(-20035, 'This party has ended');
  END IF;

  SELECT COUNT(*) INTO v_cnt FROM party_member WHERE party_id = p_party AND user_id = p_user;
  IF v_cnt > 0 THEN
    RETURN;                                   -- already inside
  END IF;
  SELECT COUNT(*) INTO v_cnt FROM party_member WHERE party_id = p_party;
  IF v_cnt >= 20 THEN
    RAISE_APPLICATION_ERROR(-20036, 'This party is full (20 listeners max)');
  END IF;
  INSERT INTO party_member (party_id, user_id) VALUES (p_party, p_user);
END sp_join_party;
/

-- Host-only playback control. FOR UPDATE locks the party row so two
-- clicks can never interleave.
CREATE OR REPLACE PROCEDURE sp_party_control (
  p_party   IN NUMBER,
  p_user    IN NUMBER,
  p_action  IN VARCHAR2
) IS
  r      listening_party%ROWTYPE;
  v_cnt  NUMBER;
BEGIN
  BEGIN
    SELECT * INTO r FROM listening_party WHERE party_id = p_party FOR UPDATE;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20034, 'Party not found');
  END;
  IF r.host_id <> p_user THEN
    RAISE_APPLICATION_ERROR(-20037, 'Only the host can control playback');
  END IF;
  IF r.status <> 'LIVE' THEN
    RAISE_APPLICATION_ERROR(-20035, 'This party has ended');
  END IF;
  SELECT COUNT(*) INTO v_cnt FROM playlist_song WHERE playlist_id = r.playlist_id;

  CASE UPPER(p_action)
    WHEN 'PLAY' THEN
      IF r.is_playing = 0 THEN
        UPDATE listening_party
           SET is_playing = 1, track_started_at = SYSTIMESTAMP
         WHERE party_id = p_party;
      END IF;
    WHEN 'PAUSE' THEN
      IF r.is_playing = 1 THEN
        UPDATE listening_party
           SET is_playing = 0,
               paused_elapsed = r.paused_elapsed + fn_secs_since(r.track_started_at)
         WHERE party_id = p_party;
      END IF;
    WHEN 'NEXT' THEN
      IF r.current_idx + 1 < v_cnt THEN
        UPDATE listening_party
           SET current_idx = r.current_idx + 1, paused_elapsed = 0,
               track_started_at = SYSTIMESTAMP
         WHERE party_id = p_party;
      ELSE
        RAISE_APPLICATION_ERROR(-20038, 'Already on the last track');
      END IF;
    WHEN 'PREV' THEN
      UPDATE listening_party
         SET current_idx = GREATEST(r.current_idx - 1, 0), paused_elapsed = 0,
             track_started_at = SYSTIMESTAMP
       WHERE party_id = p_party;
    ELSE
      RAISE_APPLICATION_ERROR(-20039, 'Unknown playback action');
  END CASE;
END sp_party_control;
/

-- Called when someone polls a playing party: moves to the next track once the
-- current one has finished, and stops at the end of the playlist.
CREATE OR REPLACE PROCEDURE sp_party_tick (p_party IN NUMBER) IS
  r      listening_party%ROWTYPE;
  v_sid  NUMBER;
  v_dur  NUMBER;
  v_cnt  NUMBER;
BEGIN
  SELECT * INTO r FROM listening_party WHERE party_id = p_party FOR UPDATE;
  IF r.status <> 'LIVE' OR r.is_playing = 0 THEN
    RETURN;
  END IF;
  v_sid := fn_playlist_song_at(r.playlist_id, r.current_idx);
  IF v_sid IS NULL THEN
    UPDATE listening_party SET is_playing = 0, current_idx = 0, paused_elapsed = 0
     WHERE party_id = p_party;
    RETURN;
  END IF;
  SELECT duration INTO v_dur FROM song WHERE song_id = v_sid;

  IF r.paused_elapsed + fn_secs_since(r.track_started_at) >= v_dur THEN
    SELECT COUNT(*) INTO v_cnt FROM playlist_song WHERE playlist_id = r.playlist_id;
    IF r.current_idx + 1 < v_cnt THEN
      UPDATE listening_party
         SET current_idx = r.current_idx + 1, paused_elapsed = 0,
             track_started_at = SYSTIMESTAMP
       WHERE party_id = p_party;
    ELSE
      UPDATE listening_party
         SET is_playing = 0, current_idx = 0, paused_elapsed = 0
       WHERE party_id = p_party;
    END IF;
  END IF;
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    NULL;
END sp_party_tick;
/

-- Host (or an admin) ends a party
CREATE OR REPLACE PROCEDURE sp_end_party (
  p_party     IN NUMBER,
  p_user      IN NUMBER,
  p_is_admin  IN NUMBER DEFAULT 0
) IS
  v_host NUMBER;
BEGIN
  BEGIN
    SELECT host_id INTO v_host FROM listening_party WHERE party_id = p_party;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20034, 'Party not found');
  END;
  IF v_host <> p_user AND p_is_admin <> 1 THEN
    RAISE_APPLICATION_ERROR(-20040, 'Only the host or an admin can end this party');
  END IF;
  UPDATE listening_party
     SET status = 'ENDED', is_playing = 0, ended_at = SYSTIMESTAMP
   WHERE party_id = p_party AND status = 'LIVE';
END sp_end_party;
/

-- ---------------------------------------------------------------------
-- ADMIN: audit helper + user controls + stale-party cleanup (explicit cursor)
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_audit (
  p_admin   IN NUMBER,
  p_action  IN VARCHAR2,
  p_type    IN VARCHAR2 DEFAULT NULL,
  p_id      IN NUMBER   DEFAULT NULL,
  p_details IN VARCHAR2 DEFAULT NULL
) IS
BEGIN
  INSERT INTO audit_log (admin_id, action, target_type, target_id, details)
  VALUES (p_admin, p_action, p_type, p_id, SUBSTR(p_details, 1, 300));
END sp_audit;
/

CREATE OR REPLACE PROCEDURE sp_admin_set_status (
  p_admin   IN NUMBER,
  p_user    IN NUMBER,
  p_active  IN NUMBER
) IS
  v_name users.username%TYPE;
BEGIN
  IF p_admin = p_user THEN
    RAISE_APPLICATION_ERROR(-20060, 'You cannot suspend your own account');
  END IF;
  BEGIN
    SELECT username INTO v_name FROM users WHERE user_id = p_user;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20061, 'User not found');
  END;
  UPDATE users SET is_active = p_active WHERE user_id = p_user;
  IF p_active = 0 THEN
    UPDATE listening_party
       SET status = 'ENDED', is_playing = 0, ended_at = SYSTIMESTAMP
     WHERE host_id = p_user AND status = 'LIVE';
  END IF;
  sp_audit(p_admin, CASE WHEN p_active = 1 THEN 'ACTIVATE_USER' ELSE 'SUSPEND_USER' END,
           'USER', p_user, v_name);
END sp_admin_set_status;
/

CREATE OR REPLACE PROCEDURE sp_admin_set_role (
  p_admin  IN NUMBER,
  p_user   IN NUMBER,
  p_role   IN VARCHAR2
) IS
  v_name   users.username%TYPE;
  v_admins NUMBER;
BEGIN
  IF p_role NOT IN ('USER', 'ADMIN') THEN
    RAISE_APPLICATION_ERROR(-20063, 'Role must be USER or ADMIN');
  END IF;
  BEGIN
    SELECT username INTO v_name FROM users WHERE user_id = p_user;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20061, 'User not found');
  END;
  IF p_role = 'USER' THEN
    SELECT COUNT(*) INTO v_admins FROM users
     WHERE user_role = 'ADMIN' AND is_active = 1 AND user_id <> p_user;
    IF v_admins = 0 THEN
      RAISE_APPLICATION_ERROR(-20062, 'Cannot remove the last active admin');
    END IF;
  END IF;
  UPDATE users SET user_role = p_role WHERE user_id = p_user;
  sp_audit(p_admin, 'SET_ROLE', 'USER', p_user, v_name || ' -> ' || p_role);
END sp_admin_set_role;
/

CREATE OR REPLACE PROCEDURE sp_admin_delete_user (p_admin IN NUMBER, p_user IN NUMBER) IS
  v_name users.username%TYPE;
BEGIN
  IF p_admin = p_user THEN
    RAISE_APPLICATION_ERROR(-20060, 'You cannot delete your own account');
  END IF;
  BEGIN
    SELECT username INTO v_name FROM users WHERE user_id = p_user;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      RAISE_APPLICATION_ERROR(-20061, 'User not found');
  END;
  DELETE FROM users WHERE user_id = p_user;      -- cascades to follows, messages, playlists, parties
  sp_audit(p_admin, 'DELETE_USER', 'USER', p_user, v_name);
END sp_admin_delete_user;
/

-- Ends every LIVE party older than p_hours. Uses an explicit FOR UPDATE cursor
-- and UPDATE ... WHERE CURRENT OF.
CREATE OR REPLACE PROCEDURE sp_cleanup_stale_parties (
  p_admin  IN  NUMBER,
  p_hours  IN  NUMBER,
  o_ended  OUT NUMBER
) IS
  CURSOR c_stale IS
    SELECT party_id, party_name
      FROM listening_party
     WHERE status = 'LIVE'
       AND created_at < SYSTIMESTAMP - NUMTODSINTERVAL(p_hours, 'HOUR')
       FOR UPDATE;
BEGIN
  o_ended := 0;
  FOR r IN c_stale LOOP
    UPDATE listening_party
       SET status = 'ENDED', is_playing = 0, ended_at = SYSTIMESTAMP
     WHERE CURRENT OF c_stale;
    o_ended := o_ended + 1;
  END LOOP;
  sp_audit(p_admin, 'CLEANUP_PARTIES', 'PARTY', NULL,
           o_ended || ' parties older than ' || p_hours || 'h ended');
END sp_cleanup_stale_parties;
/

-- ---------------------------------------------------------------------
-- TRIGGERS
-- ---------------------------------------------------------------------
-- 1) Log every new follow to the activity feed
CREATE OR REPLACE TRIGGER trg_follow_activity
AFTER INSERT ON user_follow
FOR EACH ROW
DECLARE
  v_name users.username%TYPE;
BEGIN
  SELECT username INTO v_name FROM users WHERE user_id = :NEW.followee_id;
  INSERT INTO activity_feed (user_id, action_type, ref_text, ref_id)
  VALUES (:NEW.follower_id, 'FOLLOW', v_name, :NEW.followee_id);
END trg_follow_activity;
/

-- 2) Log a playlist when it is created public or becomes public
CREATE OR REPLACE TRIGGER trg_playlist_activity
AFTER INSERT OR UPDATE OF is_public ON playlist
FOR EACH ROW
BEGIN
  IF :NEW.is_public = 1 AND (INSERTING OR :OLD.is_public = 0) THEN
    INSERT INTO activity_feed (user_id, action_type, ref_text, ref_id)
    VALUES (:NEW.user_id, 'PLAYLIST', :NEW.playlist_name, :NEW.playlist_id);
  END IF;
END trg_playlist_activity;
/

-- 3) Message guard: no messages to suspended users, trim the text, no empty messages
CREATE OR REPLACE TRIGGER trg_message_guard
BEFORE INSERT ON message
FOR EACH ROW
DECLARE
  v_active NUMBER;
BEGIN
  SELECT is_active INTO v_active FROM users WHERE user_id = :NEW.receiver_id;
  IF v_active = 0 THEN
    RAISE_APPLICATION_ERROR(-20020, 'This user is suspended and cannot receive messages');
  END IF;
  :NEW.body := TRIM(:NEW.body);
  IF :NEW.body IS NULL THEN
    RAISE_APPLICATION_ERROR(-20021, 'Message cannot be empty');
  END IF;
EXCEPTION
  WHEN NO_DATA_FOUND THEN
    RAISE_APPLICATION_ERROR(-20022, 'Recipient not found');
END trg_message_guard;
/

-- ---------------------------------------------------------------------
-- Compile check: every object below should show VALID and no errors
-- ---------------------------------------------------------------------
COLUMN object_name FORMAT A30
SELECT object_name, object_type, status
  FROM user_objects
 WHERE object_name IN ('FN_SECS_SINCE','FN_PLAYLIST_SONG_AT','FN_PARTY_ELAPSED','FN_TASTE_MATCH',
       'FN_SUGGEST_FRIENDS','SP_FOLLOW_TOGGLE','SP_CREATE_PARTY','SP_JOIN_PARTY','SP_PARTY_CONTROL',
       'SP_PARTY_TICK','SP_END_PARTY','SP_AUDIT','SP_ADMIN_SET_STATUS','SP_ADMIN_SET_ROLE',
       'SP_ADMIN_DELETE_USER','SP_CLEANUP_STALE_PARTIES','TRG_FOLLOW_ACTIVITY',
       'TRG_PLAYLIST_ACTIVITY','TRG_MESSAGE_GUARD')
 ORDER BY object_type, object_name;

PROMPT Any compile errors are listed below (no rows = clean):
SELECT name, line, text FROM user_errors ORDER BY name, sequence;
