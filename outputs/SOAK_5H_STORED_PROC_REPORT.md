# Báo Cáo Soak Test 5 Giờ — Bản Nâng Cấp Hoàn Chỉnh (Đáp ứng 100% Review A/B/C/D)
**Bộ script được test (đồng bộ `sha256sum` trên `rac18n1:/home/oracle/monitor_script/`):**
- `mon.sh` (`34e94047...`) — `umask 077`, `flock`, `timeout 10/30` (chỉ `SIGTERM`, 0 `SIGKILL`), `sqlplus -s -L`, tham số hóa `WAIT_SEC=15 / LONG_TX_MIN=5 / CURSOR_LIMIT=30`, ghi `OK / WARN_PARTIAL / FAIL / PROBE_FAIL`, xoay vòng `monitor.log > 5MB`, tự xóa log quá 7 ngày.
- `probe.sql` (`acca44bd...`) — `state='WAITING'` + `wait_time_micro` + phát hiện `LONG_TX >= 5 phút`.
- `diag.sql` (`c249cafb...`) — `WHENEVER SQLERROR CONTINUE` + `=== DIAG_COMPLETE ===`, đủ 7 cột session mới (`last_call_et, logon_time, sql_exec_start, program, process, action, client_identifier`), tên object Non-CDB (`sys.obj$`) & CDB (`cdb_objects`), ghép `LOCKED_ROWID`, `[5]` ưu tiên `OBJ=Y + COMMAND_TYPE + LAST_ACTIVE DESC` (full 1000 ký tự), `[7] WAIT CHAINS` ở cuối.

## 1. Thông tin Môi trường & Baseline trước khi chạy (`2026-12-14 10:05:58 +0700`)
- **Lab test:** Oracle 18c SE2 RAC 2-node (`rac18n1` / `ORCL181`, `rac18n2` / `ORCL182`), kiến trúc **CDB/PDB** (`PDB1`, `con_id=3`, bảng `MOCK_LOCK`), `control_management_pack_access = NONE`
- **Host:** Disk `/` trống `42 GB` | RAM available `5413 MB`
- **rac18n1:** Disk `/u01` trống `23 GB` | Load `0.19/0.28/0.31` | CPU Idle `93%` | RAM used `2408 MB` / avail `929 MB`
- **rac18n2:** Load `0.24/0.35/0.39` | CPU Idle `89%` | RAM avail `1060 MB`
- **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
- **Baseline `adump`:** `4343` files (`61 MB`) | **Baseline `logs/`:** `748 KB` | **Baseline `monitor.log`:** OK=`72`, WARN=`0`, FAIL=`0`, PROBE_FAIL=`0`

## 2. Thiết kế 5 Kịch bản Stored Procedure Tăng Dần (1 giờ / kịch bản, 12 đợt lock / giờ)
| Giờ | Stored Procedure (`MOCK_LOCK.*`) | Mức độ & Mô tả tải |
|---|---|---|
| **H1** | `SP_LOCK_H1_TX_ROW` | **Nhẹ:** TX row lock 1 bảng cross-node (1 blocker vs 1 waiter, có `MODULE/ACTION/CLIENT_IDENTIFIER` + `ROWID`) |
| **H2** | `SP_LOCK_H2_MULTI_TBL` | **Trung bình:** Lock 2 bảng (`accounts` + `orders`) + chạy thêm `SELECT` che khuất DML để test `[5] OBJ=Y` |
| **H3** | `SP_LOCK_H3_TM_COMPAT` | **Khá:** TM Table Enqueue — 2 holder tương thích `LMODE=3` trên 2 node chặn `LOCK TABLE EXCLUSIVE REQUEST=6` |
| **H4** | `SP_LOCK_H4_MULTI_UL` | **Nặng:** Multi-Blocker đồng thời — Chain 1 TX (1 blocker vs 3 waiters) + Chain 2 `UL` (`DBMS_LOCK`) cross-node |
| **H5** | `SP_LOCK_H5_STORM_DL` | **Đỉnh (Storm + Deadlock):** Chuỗi 3 tầng `A -> B -> C` cross-node + 4 storm waiters + xen kẽ GES Deadlock thật (`ORA-00060`) mỗi đợt thứ 3 |

---

## 3. Nhật ký Chi tiết Từng Giờ (H1 → H5)

### Giờ 1 — H1: SP_LOCK_H1_TX_ROW (TX Row Lock 1-1)
- **Khung giờ:** `2026-12-14 10:05:58 +0700` → `2026-12-14 11:05:58 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+12 OK`, `+13 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261214_110547.log perm=600 size=7888B sql_errors=0 diag_complete=1 sample_rowid=AAAR7kAAMAAAACDAB5`
- **Tải CPU / RAM / Disk OS cuối giờ 1:**
  - **rac18n1:** Load `0.60/0.53/0.54` | CPU Idle `89%` | RAM used `2420 MB` / avail `915 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.53/0.67/0.59` | CPU Idle `88%` | RAM avail `1038 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `4520 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `4657` files (`63 MB`, **tăng `+314` files / `+2 MB` trong giờ 1**) | `logs/` = `972 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 1 — Tổng `DISK_READS = 24`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 ck9tbuhaw95h7          1       22.8       16.6          0            59 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 dccmut528gysh        240       14.6        7.2          0            48 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 1324du19w2njq         23      226.7      201.5          0         41549 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 guy2xs2kc6vw5          1        124      105.3          0           415 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 fudjv11h1smv4          3         60         43          0           376 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 c1yhyyxy5z784          4      289.3      261.6          0         44251 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         99         19       14.3          0           556 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 5ynqk9wc016h8          3       47.4       36.9          0           981 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 0wauhx75580v6          1      202.8      176.9          0         19141 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 d64sbakvbzqu8         27        126      113.9          0         19881 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         32       41.8       28.5          0          1243 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 0nrm1xq7mmh29          1        142        115          0          1355 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 1ng72dtykuj4g          3         83       60.4          0           182 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 0fb0r3rw6jr7z          4      516.1      436.8          0         54810 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 1s922ap6dt7k5         15      236.3      180.6         24         19302 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gu8bjd8a967nw          8      588.3      487.5          0         43919 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 4v9rc6r2wz9b2          1      479.3      409.8          0         36765 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 3v1advqs2bhyc          1      140.9      117.8          0          1687 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 gwtpacjsx1du5         32       96.7       72.5          0          1701 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         99         .3         .3          0             8 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
20 rows selected.
```

### Giờ 2 — H2: SP_LOCK_H2_MULTI_TBL (Multi-Table + Hidden DML)
- **Khung giờ:** `2026-12-14 11:06:02 +0700` → `2026-12-14 12:06:02 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+12 OK`, `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261214_120532.log perm=600 size=8274B sql_errors=0 diag_complete=1 sample_rowid=AAAR7kAAMAAAACDAB8`
- **Tải CPU / RAM / Disk OS cuối giờ 2:**
  - **rac18n1:** Load `0.28/0.37/0.40` | CPU Idle `81%` | RAM used `2409 MB` / avail `936 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.35/0.38/0.42` | CPU Idle `85%` | RAM avail `1035 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `6016 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `4711` files (`63 MB`, **tăng `+54` files / `+0 MB` trong giờ 2**) | `logs/` = `1088 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 2 — Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        108       15.3        7.4          0             2 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 dccmut528gysh        263       14.8        7.3          0            48 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         12      217.4      186.8          2         30713 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 c1yhyyxy5z784          6      275.6      245.3          0         41322 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         12       28.1       21.1          0           511 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 dfbv16ky34dzn        101       19.1       14.3          0           557 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         12      168.8      154.5          0         25697 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 d64sbakvbzqu8         29      132.7        120          0         21006 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         12       57.8       39.6          0          1022 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4ckc1qap45qvm         34       42.1       28.7          0          1249 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 0fb0r3rw6jr7z          6      533.1      455.1          0         60569 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 4knhs3tuqbsgt         12      448.7      387.1          0         49799 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         12      109.7       81.3          0            28 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 gwtpacjsx1du5         34       97.8       73.4          0          1707 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur        101         .3         .3          0             8 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
         1 50445yrvx73ur         12         .6         .4          0             2 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
16 rows selected.
```
