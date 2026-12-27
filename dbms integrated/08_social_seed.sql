-- =====================================================================
-- Tunemap - Step 8: demo community (20 sample users)
-- Run AFTER 07 and 10, as user MUSIC:   @08_social_seed.sql
-- All demo accounts use the password  demo123  (maya@demo.com, sana@demo.com ...)
-- Taste matches between them range from about 5% up to the 90% cap.
-- Safe to re-run: removes the @demo.com users first (cascades to their data).
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON

DELETE FROM users WHERE email LIKE '%@demo.com';
DELETE FROM announcement WHERE message LIKE 'Welcome to Tunemap%';
COMMIT;

DECLARE
  c_hash CONSTANT VARCHAR2(255) :=
    'scrypt:32768:8:1$pI1g4eZZ90aFgyJg$f93645751c6100db0fda25cc573bfdfdb3e0f1589d10ef6e9d10106efab1484bfae6c8882accc0269b09fe931a3dbe6358facf1c5cdb48a0de9cf1a96896e32e';

  PROCEDURE mk_user (p_name VARCHAR2, p_bio VARCHAR2) IS
  BEGIN
    INSERT INTO users (username, email, password_hash, bio)
    VALUES (p_name, LOWER(p_name) || '@demo.com', c_hash, p_bio);
  END;

  PROCEDURE mk_playlist (p_user VARCHAR2, p_name VARCHAR2, p_artists sys.odcivarchar2list) IS
    v_uid NUMBER; v_pl NUMBER;
  BEGIN
    SELECT user_id INTO v_uid FROM users WHERE username = p_user;
    INSERT INTO playlist (playlist_name, user_id, is_public)
    VALUES (p_name, v_uid, 1) RETURNING playlist_id INTO v_pl;
    INSERT INTO playlist_song (playlist_id, song_id)
    SELECT v_pl, s.song_id
      FROM song s
      JOIN album al ON al.album_id = s.album_id
      JOIN artist ar ON ar.artist_id = al.artist_id
     WHERE ar.artist_name IN (SELECT column_value FROM TABLE(p_artists));
  END;

  PROCEDURE follow (p_a VARCHAR2, p_b VARCHAR2) IS
  BEGIN
    INSERT INTO user_follow (follower_id, followee_id)
    SELECT x.user_id, y.user_id FROM users x, users y
     WHERE x.username = p_a AND y.username = p_b;
  END;

  PROCEDURE msg (p_from VARCHAR2, p_to VARCHAR2, p_body VARCHAR2) IS
  BEGIN
    INSERT INTO message (sender_id, receiver_id, body)
    SELECT x.user_id, y.user_id, p_body FROM users x, users y
     WHERE x.username = p_from AND y.username = p_to;
  END;

  v_host NUMBER; v_pl NUMBER; v_party NUMBER; v_code VARCHAR2(8); v_u NUMBER;
BEGIN
  -- people
  mk_user('maya', 'Pop and indie. Always hunting for a good chorus.');
  mk_user('ananya', 'Pop girlie. Dance in the kitchen, cry in the car.');
  mk_user('isha', 'Dreamy indie-pop for rainy days.');
  mk_user('tara', 'Pop with a side of R&B.');
  mk_user('sana', 'Stadium rock on repeat.');
  mk_user('vikram', 'Guitars, drums, and loud speakers.');
  mk_user('karan', 'Indie rock nights, vinyl weekends.');
  mk_user('dev', 'Rock with a country heart.');
  mk_user('leo', 'Hip-hop heads only.');
  mk_user('rahul', 'Lyrics first, beat second.');
  mk_user('nikhil', 'Hip-hop meets R&B after midnight.');
  mk_user('arjun', 'Bollywood classics and film scores.');
  mk_user('priya', 'Filmi songs for every mood.');
  mk_user('meera', 'Bollywood plus a little pop.');
  mk_user('simran', 'Desi beats and club nights.');
  mk_user('kavya', 'Late-night jazz and mellow vocals.');
  mk_user('neha', 'Coffee, rain, and soft jazz.');
  mk_user('zoya', 'Festival season all year.');
  mk_user('aditya', 'Synths, bass drops, and indie dreams.');
  mk_user('rohan', 'Country roads and singalongs.');

  -- public playlists
  mk_playlist('maya', 'Sing-along pop', sys.odcivarchar2list('Taylor Swift','Dua Lipa','Ed Sheeran','Coldplay','Ariana Grande','Billie Eilish'));
  mk_playlist('ananya', 'Main character energy', sys.odcivarchar2list('Taylor Swift','Dua Lipa','Ed Sheeran','Coldplay','Ariana Grande','Billie Eilish'));
  mk_playlist('isha', 'Rainy day indie', sys.odcivarchar2list('Billie Eilish','Lorde','Taylor Swift','Ed Sheeran','Dua Lipa','SZA','Coldplay'));
  mk_playlist('tara', 'Smooth and shiny', sys.odcivarchar2list('Ariana Grande','Bruno Mars','The Weeknd','SZA','Dua Lipa','Taylor Swift','Ed Sheeran'));
  mk_playlist('sana', 'Stadium rock', sys.odcivarchar2list('Coldplay','Imagine Dragons','Arctic Monkeys','Linkin Park','Foo Fighters'));
  mk_playlist('vikram', 'Loud and proud', sys.odcivarchar2list('Linkin Park','Foo Fighters','Imagine Dragons','Arctic Monkeys','Coldplay','Tame Impala'));
  mk_playlist('karan', 'Garage to arena', sys.odcivarchar2list('Arctic Monkeys','Tame Impala','Coldplay','Imagine Dragons','Lorde','Foo Fighters'));
  mk_playlist('dev', 'Backroad rock', sys.odcivarchar2list('Foo Fighters','Luke Combs','Morgan Wallen','Imagine Dragons','Coldplay'));
  mk_playlist('leo', 'Bars and bass', sys.odcivarchar2list('Drake','Kendrick Lamar','Travis Scott','The Weeknd','J. Cole'));
  mk_playlist('rahul', 'Cipher', sys.odcivarchar2list('Drake','Kendrick Lamar','Travis Scott','J. Cole','The Weeknd','Eminem'));
  mk_playlist('nikhil', 'After hours', sys.odcivarchar2list('Drake','Frank Ocean','SZA','The Weeknd','Kendrick Lamar','Travis Scott'));
  mk_playlist('arjun', 'Bollywood essentials', sys.odcivarchar2list('Arijit Singh','A. R. Rahman','Pritam','Shreya Ghoshal'));
  mk_playlist('priya', 'Filmi favourites', sys.odcivarchar2list('Arijit Singh','Shreya Ghoshal','Pritam','Anirudh Ravichander','A. R. Rahman','Ed Sheeran'));
  mk_playlist('meera', 'Desi meets global', sys.odcivarchar2list('Arijit Singh','Pritam','Ed Sheeran','Dua Lipa','Shreya Ghoshal','Taylor Swift'));
  mk_playlist('simran', 'Desi dance floor', sys.odcivarchar2list('Anirudh Ravichander','A. R. Rahman','Arijit Singh','Calvin Harris','Marshmello'));
  mk_playlist('kavya', 'Midnight jazz', sys.odcivarchar2list('Norah Jones','Diana Krall','Lorde','Frank Ocean'));
  mk_playlist('neha', 'Cafe corner', sys.odcivarchar2list('Norah Jones','Diana Krall','Ed Sheeran','Bruno Mars','Lorde'));
  mk_playlist('zoya', 'Festival mode', sys.odcivarchar2list('Calvin Harris','Daft Punk','Martin Garrix','Marshmello','Dua Lipa','The Weeknd'));
  mk_playlist('aditya', 'Synth dreams', sys.odcivarchar2list('Daft Punk','Tame Impala','Martin Garrix','Calvin Harris','The Weeknd','Marshmello'));
  mk_playlist('rohan', 'Country roads', sys.odcivarchar2list('Morgan Wallen','Luke Combs','Taylor Swift','Ed Sheeran','Bruno Mars'));

  -- who follows whom (each person follows their two closest matches plus one more)
  follow('maya', 'ananya');
  follow('maya', 'isha');
  follow('maya', 'meera');
  follow('ananya', 'maya');
  follow('ananya', 'isha');
  follow('ananya', 'meera');
  follow('isha', 'ananya');
  follow('isha', 'maya');
  follow('isha', 'sana');
  follow('tara', 'ananya');
  follow('tara', 'maya');
  follow('tara', 'meera');
  follow('sana', 'vikram');
  follow('sana', 'karan');
  follow('sana', 'rohan');
  follow('vikram', 'karan');
  follow('vikram', 'sana');
  follow('vikram', 'aditya');
  follow('karan', 'vikram');
  follow('karan', 'sana');
  follow('karan', 'neha');
  follow('dev', 'sana');
  follow('dev', 'karan');
  follow('dev', 'simran');
  follow('leo', 'rahul');
  follow('leo', 'nikhil');
  follow('leo', 'tara');
  follow('rahul', 'leo');
  follow('rahul', 'nikhil');
  follow('rahul', 'maya');
  follow('nikhil', 'leo');
  follow('nikhil', 'rahul');
  follow('nikhil', 'karan');
  follow('arjun', 'priya');
  follow('arjun', 'simran');
  follow('arjun', 'dev');
  follow('priya', 'meera');
  follow('priya', 'arjun');
  follow('priya', 'nikhil');
  follow('meera', 'priya');
  follow('meera', 'tara');
  follow('meera', 'rohan');
  follow('simran', 'priya');
  follow('simran', 'arjun');
  follow('simran', 'rahul');
  follow('kavya', 'neha');
  follow('kavya', 'nikhil');
  follow('kavya', 'ananya');
  follow('neha', 'kavya');
  follow('neha', 'rohan');
  follow('neha', 'priya');
  follow('zoya', 'aditya');
  follow('zoya', 'leo');
  follow('zoya', 'maya');
  follow('aditya', 'zoya');
  follow('aditya', 'karan');
  follow('aditya', 'simran');
  follow('rohan', 'tara');
  follow('rohan', 'ananya');
  follow('rohan', 'dev');

  -- a few unread messages for maya, so the Messages badge has something to show
  msg('ananya', 'maya', 'We have the exact same taste. Your playlist is perfect!');
  msg('isha',   'maya', 'Do you have more Billie Eilish recommendations?');
  msg('sana',   'maya', 'Joining my Stadium rock night party later?');

  -- one live listening party in the lobby, hosted by sana
  SELECT u.user_id, p.playlist_id INTO v_host, v_pl
    FROM users u JOIN playlist p ON p.user_id = u.user_id WHERE u.username = 'sana';
  sp_create_party(v_host, 'Stadium rock night', v_pl, v_party, v_code);
  FOR r IN (SELECT user_id FROM users WHERE username IN ('vikram', 'karan')) LOOP
    sp_join_party(v_party, r.user_id);
  END LOOP;

  INSERT INTO announcement (message)
  VALUES ('Welcome to Tunemap! Follow people with similar taste, share playlists and start a listening party.');
  COMMIT;
END;
/

PROMPT Demo users (followers, public playlists):
SELECT u.username, u.email,
       (SELECT COUNT(*) FROM user_follow f WHERE f.followee_id = u.user_id) AS followers,
       (SELECT COUNT(*) FROM playlist p WHERE p.user_id = u.user_id) AS playlists
  FROM users u WHERE u.email LIKE '%@demo.com' ORDER BY u.username;

PROMPT Strongest and weakest taste matches among the demo users:
SELECT * FROM (
  SELECT a.username AS user_a, b.username AS user_b,
         fn_taste_match(a.user_id, b.user_id) AS taste_match
    FROM users a JOIN users b ON a.user_id < b.user_id
   WHERE a.email LIKE '%@demo.com' AND b.email LIKE '%@demo.com'
   ORDER BY taste_match DESC) WHERE ROWNUM <= 5
UNION ALL
SELECT * FROM (
  SELECT a.username, b.username, fn_taste_match(a.user_id, b.user_id)
    FROM users a JOIN users b ON a.user_id < b.user_id
   WHERE a.email LIKE '%@demo.com' AND b.email LIKE '%@demo.com'
   ORDER BY 3 ASC) WHERE ROWNUM <= 3;
