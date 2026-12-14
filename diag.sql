WHENEVER SQLERROR EXIT SQL.SQLCODE
WHENEVER OSERROR EXIT FAILURE
SET DEFINE OFF LINES 300 PAGES 100 TRIMSPOOL ON TAB OFF TIMING ON
COL username FORMAT A15 TRUNC
COL oracle_username FORMAT A15 TRUNC
COL osuser FORMAT A12 TRUNC
COL machine FORMAT A20 TRUNC
COL module FORMAT A22 TRUNC
COL event FORMAT A32 TRUNC
COL wait_event_text FORMAT A32 TRUNC
COL cyc FORMAT A6
COL osid FORMAT A10
COL sql_text FORMAT A80
SELECT SYSTIMESTAMP, instance_name, host_name FROM v$instance;

PROMPT [1] SESSIONS
SELECT /* LOCKMON_1 */ inst_id, con_id, sid, serial#, blocking_instance bi, blocking_session bs,
       final_blocking_instance fbi, final_blocking_session fbs,
       username, status, osuser, machine, module, seconds_in_wait wsec, event, sql_id, prev_sql_id,
       row_wait_obj# rwo, row_wait_file# rwf, row_wait_block# rwb, row_wait_row# rwr
FROM gv$session
WHERE state = 'WAITING'
  AND (blocking_session IS NOT NULL
    OR event LIKE 'enq:%'
    OR event LIKE 'library cache%'
    OR event LIKE 'row cache%'
    OR event LIKE 'cursor: pin%')
UNION
SELECT inst_id, con_id, sid, serial#, blocking_instance bi, blocking_session bs,
       final_blocking_instance fbi, final_blocking_session fbs,
       username, status, osuser, machine, module, seconds_in_wait wsec, event, sql_id, prev_sql_id,
       row_wait_obj# rwo, row_wait_file# rwf, row_wait_block# rwb, row_wait_row# rwr
FROM gv$session
WHERE (inst_id, sid) IN (SELECT blocking_instance, blocking_session FROM gv$session WHERE blocking_session IS NOT NULL)
UNION
SELECT inst_id, con_id, sid, serial#, blocking_instance bi, blocking_session bs,
       final_blocking_instance fbi, final_blocking_session fbs,
       username, status, osuser, machine, module, seconds_in_wait wsec, event, sql_id, prev_sql_id,
       row_wait_obj# rwo, row_wait_file# rwf, row_wait_block# rwb, row_wait_row# rwr
FROM gv$session
WHERE (inst_id, sid) IN (SELECT final_blocking_instance, final_blocking_session FROM gv$session WHERE final_blocking_session IS NOT NULL);

PROMPT [2] LOCKS
SELECT /* LOCKMON_2 */ inst_id, sid, block, type, id1, id2, lmode, request, ctime
FROM gv$lock
WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0);

PROMPT [3] LOCKED OBJECTS
SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.session_id sid, l.oracle_username, l.locked_mode, l.object_id
FROM gv$locked_object l
WHERE (l.inst_id, l.session_id) IN (SELECT inst_id, sid FROM gv$lock WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0));

PROMPT [4] TRANSACTIONS
SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.username, s.status, t.start_time, t.used_ublk, s.sql_id, s.prev_sql_id
FROM gv$transaction t, gv$session s
WHERE t.inst_id = s.inst_id
  AND t.addr = s.taddr
  AND (s.inst_id, s.sid) IN (SELECT inst_id, sid FROM gv$lock WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0));

PROMPT [5] BLOCKER OPEN CURSORS
SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql_text
FROM (
  SELECT inst_id, sid, sql_id, sql_text,
         ROW_NUMBER() OVER (PARTITION BY inst_id, sid ORDER BY prio, sql_id) rn
  FROM (
    SELECT DISTINCT inst_id, sid, sql_id, sql_text,
           CASE WHEN UPPER(LTRIM(sql_text)) LIKE 'UPDATE%'
                  OR UPPER(LTRIM(sql_text)) LIKE 'DELETE%'
                  OR UPPER(LTRIM(sql_text)) LIKE 'INSERT%'
                  OR UPPER(LTRIM(sql_text)) LIKE 'MERGE%' THEN 1 ELSE 2 END prio
    FROM gv$open_cursor
    WHERE (inst_id, sid) IN (SELECT final_blocking_instance, final_blocking_session FROM gv$session WHERE final_blocking_session IS NOT NULL)
      AND cursor_type IN ('OPEN', 'SESSION CURSOR CACHED', 'PL/SQL CURSOR CACHED')
  )
)
WHERE rn < 31;

PROMPT [6] SQL TEXT
SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_id, q.sql_text
FROM (
  SELECT inst_id, sid, sql_id FROM gv$session WHERE blocking_session IS NOT NULL AND sql_id IS NOT NULL
  UNION
  SELECT inst_id, sid, prev_sql_id FROM gv$session WHERE blocking_session IS NOT NULL AND prev_sql_id IS NOT NULL
  UNION
  SELECT inst_id, sid, sql_id FROM gv$session
  WHERE sql_id IS NOT NULL AND (inst_id, sid) IN (SELECT blocking_instance, blocking_session FROM gv$session WHERE blocking_session IS NOT NULL)
  UNION
  SELECT inst_id, sid, prev_sql_id FROM gv$session
  WHERE prev_sql_id IS NOT NULL AND (inst_id, sid) IN (SELECT blocking_instance, blocking_session FROM gv$session WHERE blocking_session IS NOT NULL)
  UNION
  SELECT inst_id, sid, sql_id FROM gv$open_cursor
  WHERE (inst_id, sid) IN (SELECT final_blocking_instance, final_blocking_session FROM gv$session WHERE final_blocking_session IS NOT NULL)
    AND (UPPER(LTRIM(sql_text)) LIKE 'UPDATE%'
      OR UPPER(LTRIM(sql_text)) LIKE 'DELETE%'
      OR UPPER(LTRIM(sql_text)) LIKE 'INSERT%'
      OR UPPER(LTRIM(sql_text)) LIKE 'MERGE%')
) s, gv$sql q
WHERE s.inst_id = q.inst_id
  AND s.sql_id = q.sql_id
GROUP BY s.inst_id, s.sid, q.sql_id, q.sql_text;

PROMPT [7] WAIT CHAINS
SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle cyc, instance, sid, osid,
       blocker_instance bi, blocker_sid bs, num_waiters, in_wait_secs, wait_event_text
FROM v$wait_chains
WHERE num_waiters > 0 OR blocker_sid IS NOT NULL;

EXIT;
