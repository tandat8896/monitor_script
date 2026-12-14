WHENEVER SQLERROR EXIT SQL.SQLCODE
WHENEVER OSERROR EXIT FAILURE
SET DEFINE OFF HEAD OFF FEED OFF PAGES 0
SELECT /* LOCKMON_0 */ COUNT(*)
FROM gv$session
WHERE state = 'WAITING'
  AND wait_time_micro >= 15000000
  AND (blocking_session IS NOT NULL
    OR event LIKE 'enq:%'
    OR event LIKE 'library cache%'
    OR event LIKE 'row cache%'
    OR event LIKE 'cursor: pin%');
EXIT;
