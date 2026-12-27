-- =====================================================================
-- Tunemap - Step 9: demo of the social / party / admin PL/SQL
-- Needs 06, 07 and 08 to have been run.
-- Run:  sqlplus music/music123@//localhost:1521/ORCLPDB @09_social_demo.sql
-- Every block ends with ROLLBACK, so the demo data stays untouched.
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON
SET LINESIZE 200 PAGESIZE 50
SET AUTOCOMMIT OFF

PROMPT
PROMPT === 1. fn_taste_match: pairs of demo users, best match first ===
SELECT a.username AS user_a, b.username AS user_b,
       fn_taste_match(a.user_id, b.user_id) AS taste_match
  FROM users a JOIN users b ON a.user_id < b.user_id
 WHERE a.email LIKE '%@demo.com' AND b.email LIKE '%@demo.com'
 ORDER BY taste_match DESC, a.username, b.username
 FETCH FIRST 6 ROWS ONLY;

PROMPT
PROMPT === 2. fn_suggest_friends (REF CURSOR): people maya does not follow yet ===
DECLARE
  rc      SYS_REFCURSOR;
  v_me    NUMBER;
  v_uid   NUMBER;
  v_name  VARCHAR2(50);
  v_bio   VARCHAR2(200);
  v_match NUMBER;
  v_fol   NUMBER;
BEGIN
  SELECT user_id INTO v_me FROM users WHERE username = 'maya';
  rc := fn_suggest_friends(v_me, 5);
  LOOP
    FETCH rc INTO v_uid, v_name, v_bio, v_match, v_fol;
    EXIT WHEN rc%NOTFOUND;
    DBMS_OUTPUT.PUT_LINE(RPAD(v_name, 10) || 'match ' || TO_CHAR(v_match, '0.000') || '  followers ' || v_fol);
  END LOOP;
  CLOSE rc;
END;
/

PROMPT
PROMPT === 3. sp_follow_toggle + trigger trg_follow_activity ===
DECLARE
  v_maya NUMBER; v_leo NUMBER; v_state NUMBER; v_before NUMBER; v_after NUMBER;
BEGIN
  SELECT user_id INTO v_maya FROM users WHERE username = 'maya';
  SELECT user_id INTO v_leo  FROM users WHERE username = 'leo';
  SELECT COUNT(*) INTO v_before FROM activity_feed WHERE user_id = v_maya AND action_type = 'FOLLOW';

  sp_follow_toggle(v_maya, v_leo, v_state);
  DBMS_OUTPUT.PUT_LINE('1st call: following = ' || v_state);
  SELECT COUNT(*) INTO v_after FROM activity_feed WHERE user_id = v_maya AND action_type = 'FOLLOW';
  DBMS_OUTPUT.PUT_LINE('Feed rows for maya: ' || v_before || ' -> ' || v_after || ' (written by the trigger)');

  sp_follow_toggle(v_maya, v_leo, v_state);
  DBMS_OUTPUT.PUT_LINE('2nd call: following = ' || v_state || ' (toggled back)');

  BEGIN
    sp_follow_toggle(v_maya, v_maya, v_state);
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Self-follow blocked: ' || SQLERRM);
  END;
  ROLLBACK;
END;
/

PROMPT
PROMPT === 4. trigger trg_message_guard: trims text, blocks suspended recipients ===
DECLARE
  v_maya NUMBER; v_kavya NUMBER; v_body VARCHAR2(600);
BEGIN
  SELECT user_id INTO v_maya  FROM users WHERE username = 'maya';
  SELECT user_id INTO v_kavya FROM users WHERE username = 'kavya';

  INSERT INTO message (sender_id, receiver_id, body) VALUES (v_maya, v_kavya, '    hello from the demo    ');
  SELECT '[' || body || ']' INTO v_body FROM message
   WHERE sender_id = v_maya AND receiver_id = v_kavya ORDER BY message_id DESC FETCH FIRST 1 ROW ONLY;
  DBMS_OUTPUT.PUT_LINE('Stored text (trimmed by trigger): ' || v_body);

  BEGIN
    INSERT INTO message (sender_id, receiver_id, body) VALUES (v_maya, v_kavya, '     ');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Empty message blocked: ' || SQLERRM);
  END;

  UPDATE users SET is_active = 0 WHERE user_id = v_kavya;
  BEGIN
    INSERT INTO message (sender_id, receiver_id, body) VALUES (v_maya, v_kavya, 'are you there?');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Suspended recipient blocked: ' || SQLERRM);
  END;
  ROLLBACK;
END;
/

PROMPT
PROMPT === 5. Listening party life cycle (host-only control, shared state) ===
DECLARE
  v_host NUMBER; v_pl NUMBER; v_other NUMBER; v_party NUMBER; v_code VARCHAR2(8);
  v_n NUMBER; v_idx NUMBER; v_play NUMBER; v_status VARCHAR2(5);
BEGIN
  SELECT u.user_id, p.playlist_id INTO v_host, v_pl
    FROM users u JOIN playlist p ON p.user_id = u.user_id
   WHERE u.username = 'maya' FETCH FIRST 1 ROW ONLY;
  SELECT user_id INTO v_other FROM users WHERE username = 'sana';

  sp_create_party(v_host, 'Demo party', v_pl, v_party, v_code);
  DBMS_OUTPUT.PUT_LINE('Created party ' || v_party || ', invite code ' || v_code);

  sp_join_party(v_party, v_other);
  SELECT COUNT(*) INTO v_n FROM party_member WHERE party_id = v_party;
  DBMS_OUTPUT.PUT_LINE('Listeners now: ' || v_n);

  sp_party_control(v_party, v_host, 'PLAY');
  BEGIN
    sp_party_control(v_party, v_other, 'PAUSE');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Non-host control blocked: ' || SQLERRM);
  END;

  sp_party_control(v_party, v_host, 'NEXT');
  SELECT current_idx, is_playing INTO v_idx, v_play FROM listening_party WHERE party_id = v_party;
  DBMS_OUTPUT.PUT_LINE('Track index ' || v_idx || ', playing = ' || v_play
                       || ', seconds into track = ' || fn_party_elapsed(v_party));

  sp_end_party(v_party, v_host, 0);
  SELECT status INTO v_status FROM listening_party WHERE party_id = v_party;
  DBMS_OUTPUT.PUT_LINE('After sp_end_party, status = ' || v_status);
  BEGIN
    sp_join_party(v_party, v_other);
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Joining an ended party blocked: ' || SQLERRM);
  END;
  ROLLBACK;
END;
/

PROMPT
PROMPT === 6. Admin safeguards and the audit trail ===
DECLARE
  v_admin NUMBER; v_leo NUMBER; v_active NUMBER;
BEGIN
  SELECT user_id INTO v_admin FROM users WHERE user_role = 'ADMIN' ORDER BY user_id FETCH FIRST 1 ROW ONLY;
  SELECT user_id INTO v_leo   FROM users WHERE username = 'leo';

  BEGIN
    sp_admin_set_status(v_admin, v_admin, 0);
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Self-suspend blocked: ' || SQLERRM);
  END;
  BEGIN
    sp_admin_set_role(v_admin, v_admin, 'USER');
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('Demoting the last admin blocked: ' || SQLERRM);
  END;

  sp_admin_set_status(v_admin, v_leo, 0);
  SELECT is_active INTO v_active FROM users WHERE user_id = v_leo;
  DBMS_OUTPUT.PUT_LINE('leo is_active after suspension = ' || v_active);

  DBMS_OUTPUT.PUT_LINE('Latest audit rows:');
  FOR r IN (SELECT action, target_type, details FROM audit_log ORDER BY log_id DESC FETCH FIRST 3 ROWS ONLY) LOOP
    DBMS_OUTPUT.PUT_LINE('  ' || RPAD(r.action, 16) || RPAD(NVL(r.target_type, '-'), 8) || r.details);
  END LOOP;
  ROLLBACK;
END;
/

PROMPT
PROMPT === 7. sp_cleanup_stale_parties (explicit FOR UPDATE cursor, WHERE CURRENT OF) ===
DECLARE
  v_admin NUMBER; v_host NUMBER; v_pl NUMBER; v_party NUMBER; v_code VARCHAR2(8); v_ended NUMBER;
BEGIN
  SELECT user_id INTO v_admin FROM users WHERE user_role = 'ADMIN' ORDER BY user_id FETCH FIRST 1 ROW ONLY;
  SELECT u.user_id, p.playlist_id INTO v_host, v_pl
    FROM users u JOIN playlist p ON p.user_id = u.user_id
   WHERE u.username = 'maya' FETCH FIRST 1 ROW ONLY;

  sp_create_party(v_host, 'Forgotten party', v_pl, v_party, v_code);
  UPDATE listening_party SET created_at = SYSTIMESTAMP - INTERVAL '10' HOUR WHERE party_id = v_party;

  sp_cleanup_stale_parties(v_admin, 6, v_ended);
  DBMS_OUTPUT.PUT_LINE('Parties older than 6 hours that were ended: ' || v_ended);
  ROLLBACK;
END;
/

PROMPT
PROMPT Demo complete. Nothing was saved (every block rolled back).
