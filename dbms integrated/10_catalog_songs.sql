-- =====================================================================
-- Tunemap - Step 10: real songs with YouTube links
-- Run AFTER 01 and 02, as user MUSIC:   @10_catalog_songs.sql
-- * adds the song.youtube_url column (skipped if it already exists)
-- * replaces the placeholder tracks ("Artist - Track 1") with real songs:
--   102 songs by 34 artists across 10 genres. Songs are updated in place, so
--   existing playlists keep working. Durations are approximate.
-- * youtube_url holds a YouTube search link for each song. Admins can paste a
--   direct video link for any song from the artist page ("Set link").
-- Safe to re-run.
-- =====================================================================
SET DEFINE OFF
SET SERVEROUTPUT ON

BEGIN
  EXECUTE IMMEDIATE 'ALTER TABLE song ADD (youtube_url VARCHAR2(300))';
EXCEPTION WHEN OTHERS THEN NULL;   -- column already there
END;
/

DECLARE
  PROCEDURE put_song (p_artist VARCHAR2, p_pos NUMBER, p_title VARCHAR2,
                      p_dur NUMBER, p_genre VARCHAR2, p_url VARCHAR2) IS
    v_aid NUMBER; v_gid NUMBER; v_sid NUMBER; v_album NUMBER;
  BEGIN
    SELECT artist_id INTO v_aid FROM artist WHERE artist_name = p_artist;
    SELECT genre_id  INTO v_gid FROM genre  WHERE genre_name  = p_genre;
    BEGIN
      -- the artist's p_pos-th song (oldest first) becomes this real song
      SELECT song_id INTO v_sid
        FROM (SELECT s.song_id, ROW_NUMBER() OVER (ORDER BY s.song_id) AS rn
                FROM song s JOIN album al ON al.album_id = s.album_id
               WHERE al.artist_id = v_aid)
       WHERE rn = p_pos;
      UPDATE song
         SET song_name = p_title, duration = p_dur, genre_id = v_gid, youtube_url = p_url
       WHERE song_id = v_sid;
    EXCEPTION
      WHEN NO_DATA_FOUND THEN              -- artist had fewer songs: add one
        SELECT MIN(album_id) INTO v_album FROM album WHERE artist_id = v_aid;
        IF v_album IS NULL THEN
          INSERT INTO album (album_name, release_date, artist_id)
          VALUES (p_artist || ' - Greatest Hits', SYSDATE, v_aid)
          RETURNING album_id INTO v_album;
        END IF;
        INSERT INTO song (song_name, duration, album_id, genre_id, youtube_url)
        VALUES (p_title, p_dur, v_album, v_gid, p_url);
    END;
  END put_song;
BEGIN
  -- Taylor Swift
  put_song('Taylor Swift', 1, 'Shake It Off', 219, 'Pop', 'https://www.youtube.com/results?search_query=Shake+It+Off+Taylor+Swift');
  put_song('Taylor Swift', 2, 'Blank Space', 231, 'Pop', 'https://www.youtube.com/results?search_query=Blank+Space+Taylor+Swift');
  put_song('Taylor Swift', 3, 'Love Story', 235, 'Country', 'https://www.youtube.com/results?search_query=Love+Story+Taylor+Swift');
  -- Ed Sheeran
  put_song('Ed Sheeran', 1, 'Shape of You', 234, 'Pop', 'https://www.youtube.com/results?search_query=Shape+of+You+Ed+Sheeran');
  put_song('Ed Sheeran', 2, 'Perfect', 263, 'Pop', 'https://www.youtube.com/results?search_query=Perfect+Ed+Sheeran');
  put_song('Ed Sheeran', 3, 'Thinking Out Loud', 281, 'Indie', 'https://www.youtube.com/results?search_query=Thinking+Out+Loud+Ed+Sheeran');
  -- Dua Lipa
  put_song('Dua Lipa', 1, 'Levitating', 203, 'Pop', 'https://www.youtube.com/results?search_query=Levitating+Dua+Lipa');
  put_song('Dua Lipa', 2, 'Don''t Start Now', 183, 'Electronic', 'https://www.youtube.com/results?search_query=Don%27t+Start+Now+Dua+Lipa');
  put_song('Dua Lipa', 3, 'New Rules', 209, 'Pop', 'https://www.youtube.com/results?search_query=New+Rules+Dua+Lipa');
  -- Ariana Grande
  put_song('Ariana Grande', 1, '7 rings', 179, 'R&B', 'https://www.youtube.com/results?search_query=7+rings+Ariana+Grande');
  put_song('Ariana Grande', 2, 'thank u, next', 207, 'Pop', 'https://www.youtube.com/results?search_query=thank+u%2C+next+Ariana+Grande');
  put_song('Ariana Grande', 3, 'positions', 172, 'R&B', 'https://www.youtube.com/results?search_query=positions+Ariana+Grande');
  -- The Weeknd
  put_song('The Weeknd', 1, 'Blinding Lights', 200, 'Electronic', 'https://www.youtube.com/results?search_query=Blinding+Lights+The+Weeknd');
  put_song('The Weeknd', 2, 'Starboy', 230, 'R&B', 'https://www.youtube.com/results?search_query=Starboy+The+Weeknd');
  put_song('The Weeknd', 3, 'Can''t Feel My Face', 213, 'Pop', 'https://www.youtube.com/results?search_query=Can%27t+Feel+My+Face+The+Weeknd');
  -- Billie Eilish
  put_song('Billie Eilish', 1, 'bad guy', 194, 'Pop', 'https://www.youtube.com/results?search_query=bad+guy+Billie+Eilish');
  put_song('Billie Eilish', 2, 'Ocean Eyes', 200, 'Indie', 'https://www.youtube.com/results?search_query=Ocean+Eyes+Billie+Eilish');
  put_song('Billie Eilish', 3, 'Happier Than Ever', 298, 'Alternative', 'https://www.youtube.com/results?search_query=Happier+Than+Ever+Billie+Eilish');
  -- Bruno Mars
  put_song('Bruno Mars', 1, 'Uptown Funk', 270, 'Pop', 'https://www.youtube.com/results?search_query=Uptown+Funk+Bruno+Mars');
  put_song('Bruno Mars', 2, 'Just the Way You Are', 220, 'Pop', 'https://www.youtube.com/results?search_query=Just+the+Way+You+Are+Bruno+Mars');
  put_song('Bruno Mars', 3, 'Locked Out of Heaven', 233, 'R&B', 'https://www.youtube.com/results?search_query=Locked+Out+of+Heaven+Bruno+Mars');
  -- Coldplay
  put_song('Coldplay', 1, 'Yellow', 267, 'Rock', 'https://www.youtube.com/results?search_query=Yellow+Coldplay');
  put_song('Coldplay', 2, 'Viva la Vida', 242, 'Alternative', 'https://www.youtube.com/results?search_query=Viva+la+Vida+Coldplay');
  put_song('Coldplay', 3, 'A Sky Full of Stars', 268, 'Pop', 'https://www.youtube.com/results?search_query=A+Sky+Full+of+Stars+Coldplay');
  -- Imagine Dragons
  put_song('Imagine Dragons', 1, 'Believer', 204, 'Rock', 'https://www.youtube.com/results?search_query=Believer+Imagine+Dragons');
  put_song('Imagine Dragons', 2, 'Radioactive', 187, 'Alternative', 'https://www.youtube.com/results?search_query=Radioactive+Imagine+Dragons');
  put_song('Imagine Dragons', 3, 'Thunder', 187, 'Pop', 'https://www.youtube.com/results?search_query=Thunder+Imagine+Dragons');
  -- Arctic Monkeys
  put_song('Arctic Monkeys', 1, 'Do I Wanna Know?', 272, 'Rock', 'https://www.youtube.com/results?search_query=Do+I+Wanna+Know%3F+Arctic+Monkeys');
  put_song('Arctic Monkeys', 2, 'R U Mine?', 201, 'Rock', 'https://www.youtube.com/results?search_query=R+U+Mine%3F+Arctic+Monkeys');
  put_song('Arctic Monkeys', 3, '505', 253, 'Indie', 'https://www.youtube.com/results?search_query=505+Arctic+Monkeys');
  -- Linkin Park
  put_song('Linkin Park', 1, 'In the End', 216, 'Rock', 'https://www.youtube.com/results?search_query=In+the+End+Linkin+Park');
  put_song('Linkin Park', 2, 'Numb', 187, 'Alternative', 'https://www.youtube.com/results?search_query=Numb+Linkin+Park');
  put_song('Linkin Park', 3, 'Faint', 162, 'Rock', 'https://www.youtube.com/results?search_query=Faint+Linkin+Park');
  -- Foo Fighters
  put_song('Foo Fighters', 1, 'Everlong', 250, 'Rock', 'https://www.youtube.com/results?search_query=Everlong+Foo+Fighters');
  put_song('Foo Fighters', 2, 'The Pretender', 269, 'Rock', 'https://www.youtube.com/results?search_query=The+Pretender+Foo+Fighters');
  put_song('Foo Fighters', 3, 'Best of You', 255, 'Alternative', 'https://www.youtube.com/results?search_query=Best+of+You+Foo+Fighters');
  -- Drake
  put_song('Drake', 1, 'God''s Plan', 199, 'Hip-Hop', 'https://www.youtube.com/results?search_query=God%27s+Plan+Drake');
  put_song('Drake', 2, 'Hotline Bling', 267, 'R&B', 'https://www.youtube.com/results?search_query=Hotline+Bling+Drake');
  put_song('Drake', 3, 'One Dance', 174, 'R&B', 'https://www.youtube.com/results?search_query=One+Dance+Drake');
  -- Kendrick Lamar
  put_song('Kendrick Lamar', 1, 'HUMBLE.', 177, 'Hip-Hop', 'https://www.youtube.com/results?search_query=HUMBLE.+Kendrick+Lamar');
  put_song('Kendrick Lamar', 2, 'DNA.', 185, 'Hip-Hop', 'https://www.youtube.com/results?search_query=DNA.+Kendrick+Lamar');
  put_song('Kendrick Lamar', 3, 'Alright', 219, 'Hip-Hop', 'https://www.youtube.com/results?search_query=Alright+Kendrick+Lamar');
  -- Eminem
  put_song('Eminem', 1, 'Lose Yourself', 326, 'Hip-Hop', 'https://www.youtube.com/results?search_query=Lose+Yourself+Eminem');
  put_song('Eminem', 2, 'Without Me', 290, 'Hip-Hop', 'https://www.youtube.com/results?search_query=Without+Me+Eminem');
  put_song('Eminem', 3, 'The Real Slim Shady', 284, 'Hip-Hop', 'https://www.youtube.com/results?search_query=The+Real+Slim+Shady+Eminem');
  -- Travis Scott
  put_song('Travis Scott', 1, 'SICKO MODE', 312, 'Hip-Hop', 'https://www.youtube.com/results?search_query=SICKO+MODE+Travis+Scott');
  put_song('Travis Scott', 2, 'goosebumps', 243, 'Hip-Hop', 'https://www.youtube.com/results?search_query=goosebumps+Travis+Scott');
  put_song('Travis Scott', 3, 'HIGHEST IN THE ROOM', 175, 'Electronic', 'https://www.youtube.com/results?search_query=HIGHEST+IN+THE+ROOM+Travis+Scott');
  -- J. Cole
  put_song('J. Cole', 1, 'No Role Modelz', 293, 'Hip-Hop', 'https://www.youtube.com/results?search_query=No+Role+Modelz+J.+Cole');
  put_song('J. Cole', 2, 'Middle Child', 213, 'Hip-Hop', 'https://www.youtube.com/results?search_query=Middle+Child+J.+Cole');
  put_song('J. Cole', 3, 'Love Yourz', 211, 'Hip-Hop', 'https://www.youtube.com/results?search_query=Love+Yourz+J.+Cole');
  -- SZA
  put_song('SZA', 1, 'Kill Bill', 154, 'R&B', 'https://www.youtube.com/results?search_query=Kill+Bill+SZA');
  put_song('SZA', 2, 'Good Days', 279, 'Indie', 'https://www.youtube.com/results?search_query=Good+Days+SZA');
  put_song('SZA', 3, 'The Weekend', 272, 'R&B', 'https://www.youtube.com/results?search_query=The+Weekend+SZA');
  -- Frank Ocean
  put_song('Frank Ocean', 1, 'Thinkin Bout You', 200, 'R&B', 'https://www.youtube.com/results?search_query=Thinkin+Bout+You+Frank+Ocean');
  put_song('Frank Ocean', 2, 'Pink + White', 184, 'Indie', 'https://www.youtube.com/results?search_query=Pink+%2B+White+Frank+Ocean');
  put_song('Frank Ocean', 3, 'Nights', 307, 'R&B', 'https://www.youtube.com/results?search_query=Nights+Frank+Ocean');
  -- Calvin Harris
  put_song('Calvin Harris', 1, 'Summer', 223, 'Electronic', 'https://www.youtube.com/results?search_query=Summer+Calvin+Harris');
  put_song('Calvin Harris', 2, 'This Is What You Came For', 222, 'Pop', 'https://www.youtube.com/results?search_query=This+Is+What+You+Came+For+Calvin+Harris');
  put_song('Calvin Harris', 3, 'Feel So Close', 207, 'Electronic', 'https://www.youtube.com/results?search_query=Feel+So+Close+Calvin+Harris');
  -- Daft Punk
  put_song('Daft Punk', 1, 'Get Lucky', 369, 'Electronic', 'https://www.youtube.com/results?search_query=Get+Lucky+Daft+Punk');
  put_song('Daft Punk', 2, 'One More Time', 320, 'Electronic', 'https://www.youtube.com/results?search_query=One+More+Time+Daft+Punk');
  put_song('Daft Punk', 3, 'Around the World', 429, 'Electronic', 'https://www.youtube.com/results?search_query=Around+the+World+Daft+Punk');
  -- Martin Garrix
  put_song('Martin Garrix', 1, 'Animals', 303, 'Electronic', 'https://www.youtube.com/results?search_query=Animals+Martin+Garrix');
  put_song('Martin Garrix', 2, 'In the Name of Love', 195, 'Electronic', 'https://www.youtube.com/results?search_query=In+the+Name+of+Love+Martin+Garrix');
  put_song('Martin Garrix', 3, 'Scared to Be Lonely', 220, 'Electronic', 'https://www.youtube.com/results?search_query=Scared+to+Be+Lonely+Martin+Garrix');
  -- Marshmello
  put_song('Marshmello', 1, 'Happier', 214, 'Pop', 'https://www.youtube.com/results?search_query=Happier+Marshmello');
  put_song('Marshmello', 2, 'Alone', 200, 'Electronic', 'https://www.youtube.com/results?search_query=Alone+Marshmello');
  put_song('Marshmello', 3, 'Silence', 180, 'Electronic', 'https://www.youtube.com/results?search_query=Silence+Marshmello');
  -- Tame Impala
  put_song('Tame Impala', 1, 'The Less I Know the Better', 216, 'Indie', 'https://www.youtube.com/results?search_query=The+Less+I+Know+the+Better+Tame+Impala');
  put_song('Tame Impala', 2, 'Let It Happen', 467, 'Electronic', 'https://www.youtube.com/results?search_query=Let+It+Happen+Tame+Impala');
  put_song('Tame Impala', 3, 'Feels Like We Only Go Backwards', 193, 'Alternative', 'https://www.youtube.com/results?search_query=Feels+Like+We+Only+Go+Backwards+Tame+Impala');
  -- Lorde
  put_song('Lorde', 1, 'Royals', 190, 'Pop', 'https://www.youtube.com/results?search_query=Royals+Lorde');
  put_song('Lorde', 2, 'Green Light', 234, 'Indie', 'https://www.youtube.com/results?search_query=Green+Light+Lorde');
  put_song('Lorde', 3, 'Team', 193, 'Indie', 'https://www.youtube.com/results?search_query=Team+Lorde');
  -- Arijit Singh
  put_song('Arijit Singh', 1, 'Tum Hi Ho', 262, 'Bollywood', 'https://www.youtube.com/results?search_query=Tum+Hi+Ho+Arijit+Singh');
  put_song('Arijit Singh', 2, 'Kesariya', 268, 'Bollywood', 'https://www.youtube.com/results?search_query=Kesariya+Arijit+Singh');
  put_song('Arijit Singh', 3, 'Apna Bana Le', 261, 'Bollywood', 'https://www.youtube.com/results?search_query=Apna+Bana+Le+Arijit+Singh');
  -- A. R. Rahman
  put_song('A. R. Rahman', 1, 'Jai Ho', 320, 'Bollywood', 'https://www.youtube.com/results?search_query=Jai+Ho+A.+R.+Rahman');
  put_song('A. R. Rahman', 2, 'Chaiyya Chaiyya', 405, 'Bollywood', 'https://www.youtube.com/results?search_query=Chaiyya+Chaiyya+A.+R.+Rahman');
  put_song('A. R. Rahman', 3, 'Kun Faya Kun', 462, 'Bollywood', 'https://www.youtube.com/results?search_query=Kun+Faya+Kun+A.+R.+Rahman');
  -- Anirudh Ravichander
  put_song('Anirudh Ravichander', 1, 'Why This Kolaveri Di', 248, 'Bollywood', 'https://www.youtube.com/results?search_query=Why+This+Kolaveri+Di+Anirudh+Ravichander');
  put_song('Anirudh Ravichander', 2, 'Chaleya', 200, 'Bollywood', 'https://www.youtube.com/results?search_query=Chaleya+Anirudh+Ravichander');
  put_song('Anirudh Ravichander', 3, 'Arabic Kuthu', 230, 'Electronic', 'https://www.youtube.com/results?search_query=Arabic+Kuthu+Anirudh+Ravichander');
  -- Shreya Ghoshal
  put_song('Shreya Ghoshal', 1, 'Sun Raha Hai Na Tu', 280, 'Bollywood', 'https://www.youtube.com/results?search_query=Sun+Raha+Hai+Na+Tu+Shreya+Ghoshal');
  put_song('Shreya Ghoshal', 2, 'Teri Ore', 288, 'Bollywood', 'https://www.youtube.com/results?search_query=Teri+Ore+Shreya+Ghoshal');
  put_song('Shreya Ghoshal', 3, 'Deewani Mastani', 292, 'Bollywood', 'https://www.youtube.com/results?search_query=Deewani+Mastani+Shreya+Ghoshal');
  -- Pritam
  put_song('Pritam', 1, 'Kabira', 232, 'Bollywood', 'https://www.youtube.com/results?search_query=Kabira+Pritam');
  put_song('Pritam', 2, 'Tum Se Hi', 321, 'Bollywood', 'https://www.youtube.com/results?search_query=Tum+Se+Hi+Pritam');
  put_song('Pritam', 3, 'Besharam Rang', 246, 'Pop', 'https://www.youtube.com/results?search_query=Besharam+Rang+Pritam');
  -- Morgan Wallen
  put_song('Morgan Wallen', 1, 'Last Night', 163, 'Country', 'https://www.youtube.com/results?search_query=Last+Night+Morgan+Wallen');
  put_song('Morgan Wallen', 2, 'Wasted on You', 178, 'Country', 'https://www.youtube.com/results?search_query=Wasted+on+You+Morgan+Wallen');
  put_song('Morgan Wallen', 3, 'Whiskey Glasses', 235, 'Country', 'https://www.youtube.com/results?search_query=Whiskey+Glasses+Morgan+Wallen');
  -- Luke Combs
  put_song('Luke Combs', 1, 'Beautiful Crazy', 193, 'Country', 'https://www.youtube.com/results?search_query=Beautiful+Crazy+Luke+Combs');
  put_song('Luke Combs', 2, 'Hurricane', 213, 'Country', 'https://www.youtube.com/results?search_query=Hurricane+Luke+Combs');
  put_song('Luke Combs', 3, 'When It Rains It Pours', 215, 'Rock', 'https://www.youtube.com/results?search_query=When+It+Rains+It+Pours+Luke+Combs');
  -- Norah Jones
  put_song('Norah Jones', 1, 'Don''t Know Why', 186, 'Jazz', 'https://www.youtube.com/results?search_query=Don%27t+Know+Why+Norah+Jones');
  put_song('Norah Jones', 2, 'Come Away with Me', 198, 'Jazz', 'https://www.youtube.com/results?search_query=Come+Away+with+Me+Norah+Jones');
  put_song('Norah Jones', 3, 'Sunrise', 197, 'Pop', 'https://www.youtube.com/results?search_query=Sunrise+Norah+Jones');
  -- Diana Krall
  put_song('Diana Krall', 1, 'The Look of Love', 245, 'Jazz', 'https://www.youtube.com/results?search_query=The+Look+of+Love+Diana+Krall');
  put_song('Diana Krall', 2, 'Let''s Fall in Love', 195, 'Jazz', 'https://www.youtube.com/results?search_query=Let%27s+Fall+in+Love+Diana+Krall');
  put_song('Diana Krall', 3, 'Besame Mucho', 233, 'Jazz', 'https://www.youtube.com/results?search_query=Besame+Mucho+Diana+Krall');
  COMMIT;
END;
/

PROMPT Songs now in the catalogue:
SELECT COUNT(*) AS total_songs, COUNT(youtube_url) AS with_youtube_link FROM song;

PROMPT Songs per genre:
SELECT g.genre_name, COUNT(*) AS songs
  FROM song s JOIN genre g ON g.genre_id = s.genre_id
 GROUP BY g.genre_name ORDER BY songs DESC, g.genre_name;
