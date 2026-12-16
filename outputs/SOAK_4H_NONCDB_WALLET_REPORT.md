# Báo Cáo Soak Test 4 Giờ — Bộ Production `non-cdb/` trên Oracle 18c SE2 RAC 2-Node Non-CDB + ASM + SCAN
**Môi trường kiểm thử thực tế (mô phỏng 1-1 Production CATOS):**
- **Cluster:** Oracle Database 18c SE2 **RAC 2-Node Non-CDB** (`NCDB181` trên `rac18n1` + `NCDB182` trên `rac18n2`, `CDB = NO`, `CON_ID = 0`, `control_management_pack_access = NONE`, ASM `+DATA`/`+FRA`, SCAN `rac18-scan.rac18.local`).
- **Chế độ kết nối:** **Strict Wallet-Only (`/@MOCK_LOCK_TEST_3` qua SCAN)**, user chỉ đọc 10 quyền `SELECT` (`IS_DBA = FALSE`, `0` `cdb_objects`, `0` `SYS.*$`, **fail-closed không có fallback `SYSDBA`**).
- **Workload thực tế:** Tải nền OLTP (`CATOS_BG_OLTP`) ghi `UPDATE/COMMIT` liên tục xuyên suốt 4 giờ trên cả 2 node + 4 kịch bản sự cố lock tăng dần xuyên node (100% kết nối bằng user thường `app_demo`, 0 `SYSDBA`).
```text
3c8c92c6710fa56bbd44f71bfa57c637aface251b607baca7d8b9476a28b35e6  /home/oracle/monitor_script/mon.sh
6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343  /home/oracle/monitor_script/probe.sql
090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6  /home/oracle/monitor_script/diag.sql
```

## 1. Baseline trước khi chạy (`2026-12-16 11:33:35 +0700`)
- **Host:** Disk `/` trống `36 GB` | RAM available `9843 MB`
- **rac18n1 (`NCDB181`):** Disk `/u01` trống `23 GB` | Load `0.20/0.25/0.31` | CPU Idle `91%` | RAM used `2324 MB` / avail `1287 MB`
- **rac18n2 (`NCDB182`):** Load `0.20/0.32/0.33` | CPU Idle `91%` | RAM avail `1021 MB`
- **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
- **Baseline `adump` (N1+N2):** `100` files | **Baseline `logs/`:** `48 KB`
- **Baseline `monitor.log`:** OK=`2`, WARN=`0`, FAIL=`0`, PROBE_FAIL=`0`, WALLET_FAIL=`1`

## 2. Lịch trình 4 Giờ Kiểm Thử RAC 2-Node Non-CDB (kèm tải nền OLTP liên tục)
| Giờ | Kịch bản tải xuyên 2 node (`NCDB181` ↔ `NCDB182`) | Mục tiêu kiểm chứng |
|---|---|---|
| **H1** | Cross-Node Multi-Blocker (`N1 <-> N2`, `ACCOUNTS` + `ORDERS`, Hidden DML) + **1 ca `LONG_TX` 5.5p** | Bắt lock chéo 2 node, `LOCKED_ROWID`, `OBJ=Y` cô lập từng blocker + `reason=LONG_TX` |
| **H2** | **Quiet-Lock Hour (0 lock, 0 long-tx, CÓ tải nền OLTP thật trên cả 2 node)** | Chứng minh **`0` cảnh báo giả** dưới tải OLTP thật + **`0` file `adump` từ monitor** |
| **H3** | Cross-Node `TM Enqueue` (Mode 3 trên 2 node vs Mode 6) + **3 `DBMS_SCHEDULER` Batch Jobs** | Bắt `TM` xuyên node giữ `LOCKED_ROWID = NULL` + cạnh tranh batch job |
| **H4** | **Cross-Node Peak Storm** 3 tầng (`N1 -> N2 -> 4 Waiters`) + **GES Deadlock `ORA-00060`** + **1 `LONG_TX` 5.5p** | Độ bền đỉnh tải 2 node, `FBI/FBS`, `alert.log` GES deadlock & tổng kết 4 giờ |

---

## 3. Nhật ký Chi tiết Từng Giờ (H1 → H4)

### Giờ 1 — H1: Cross-Node OLTP Multi-Blocker (N1<->N2) + Hidden DML + 1 Real LONG_TX (5.5m)
- **Khung giờ:** `2026-12-16 11:33:36 +0700` → `2026-12-16 12:33:36 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_123246.log perm=600 size=6952B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối giờ 1:**
  - **rac18n1 (`NCDB181`):** Load `0.11/0.24/0.29` | CPU Idle `92%` | RAM used `2348 MB` / avail `1247 MB` | `mon.sh` RSS `2724 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.22/0.27/0.25` | CPU Idle `91%` | RAM avail `1010 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `100` files (**tăng `+0`**) | `logs/` = `204 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trên CẢ 2 NODE trong `GV$SQL` (Tổng `DISK_READS = 15`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 dccmut528gysh        268        7.8        3.7          1             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 brn490d8ud1wr         13       1002      441.9         14           110 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn         13      163.7      103.6          0            73 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 6shtbtvwzd2j0         13       21.5       12.1          0            41 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 64dcm4z8vmmn8         13       33.1       19.4          0            15 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 a4wt6u6cxy1u0         13      494.7      241.1          0           360 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 gwtpacjsx1du5         13       48.8       21.3          0            18 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur         13         .5         .3          0             9 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 2 — H2: Quiet-Lock Hour (0 Locks, 0 LONG_TX + Live Background OLTP on Both Nodes)
- **Khung giờ:** `2026-12-16 12:33:41 +0700` → `2026-12-16 13:33:41 +0700` | **Đợt test:** `0 (Quiet+OLTP)`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+0 OK` (`0 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_123246.log perm=600 size=6952B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối giờ 2:**
  - **rac18n1 (`NCDB181`):** Load `0.27/0.31/0.35` | CPU Idle `89%` | RAM used `2322 MB` / avail `1285 MB` | `mon.sh` RSS `2672 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.46/0.34/0.32` | CPU Idle `88%` | RAM avail `1002 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `100` files (**tăng `+0`**) | `logs/` = `204 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trên CẢ 2 NODE trong `GV$SQL` (Tổng `DISK_READS = 15`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 dccmut528gysh        508        7.6        3.7          1             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 brn490d8ud1wr         13       1002      441.9         14           110 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn         13      163.7      103.6          0            73 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 6shtbtvwzd2j0         13       21.5       12.1          0            41 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 64dcm4z8vmmn8         13       33.1       19.4          0            15 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 a4wt6u6cxy1u0         13      494.7      241.1          0           360 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 gwtpacjsx1du5         13       48.8       21.3          0            18 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur         13         .5         .3          0             9 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 3 — H3: Cross-Node TM Enqueue (Mode 3 vs 6) + 3 DBMS_SCHEDULER Batch Jobs
- **Khung giờ:** `2026-12-16 13:33:46 +0700` → `2026-12-16 14:33:46 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_142816.log perm=600 size=8156B sql_errors=0 complete=1 rowid=AAASDsAAHAAAACHAHL`
- **Tải CPU / RAM / ASM cuối giờ 3:**
  - **rac18n1 (`NCDB181`):** Load `0.22/0.29/0.33` | CPU Idle `88%` | RAM used `2335 MB` / avail `1275 MB` | `mon.sh` RSS `2688 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.02/0.16/0.22` | CPU Idle `97%` | RAM avail `1003 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `100` files (**tăng `+0`**) | `logs/` = `316 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trên CẢ 2 NODE trong `GV$SQL` (Tổng `DISK_READS = 15`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 dccmut528gysh        749        7.7        3.7          1             0 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 brn490d8ud1wr         23      897.7      427.1         14            67 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn         23      156.8       99.8          0            48 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 6shtbtvwzd2j0         23       19.5       11.2          0            29 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 64dcm4z8vmmn8         23       28.3       16.4          0            10 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 a4wt6u6cxy1u0         23      396.6      203.2          0           260 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 gwtpacjsx1du5         23       45.3       20.2          0            11 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur         23         .3         .2          0             5 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 4 — H4: Cross-Node Peak Storm (3-Level + 4 Waiters + GES Deadlock ORA-00060) + 1 LONG_TX (5.5m)
- **Khung giờ:** `2026-12-16 14:33:50 +0700` → `2026-12-16 15:33:50 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_153301.log perm=600 size=10185B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối giờ 4:**
  - **rac18n1 (`NCDB181`):** Load `0.40/0.47/0.49` | CPU Idle `92%` | RAM used `2338 MB` / avail `1311 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `2.93/1.31/0.62` | CPU Idle `96%` | RAM avail `1016 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `101` files (**tăng `+1`**) | `logs/` = `448 KB`
- **GES Deadlock `ORA-00060` ghi nhận trong `alert_NCDB181/182.log`:** `3` sự kiện
- **Hiệu năng 8 câu SQL bộ `non-cdb/` trên CẢ 2 NODE trong `GV$SQL` (Tổng `DISK_READS = 15`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 dccmut528gysh        989        7.7        3.6          1             0 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 brn490d8ud1wr         33      871.8      428.4         14            54 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn         33      157.8      101.5          0            43 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 6shtbtvwzd2j0         33         19       11.2          0            24 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 64dcm4z8vmmn8         33         28       16.9          0             9 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 a4wt6u6cxy1u0         33      375.5      199.1          0           235 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 gwtpacjsx1du5         33       41.8         20          0             8 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur         33         .3         .2          0             4 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

---

## 4. Bảng Tổng Kết Từng Giờ — RAC 2-Node Non-CDB (H1 → H4)
| Giờ | Kịch bản | Đợt test | Bắt log (`crontab`) | `WARN` | `PFAIL` | `WFAIL` | `probe` Avg / CPU | `diag` DB CPU | `DISK_READS` | `adump` (N1+N2) | `rac18n1` Load / Idle | `rac18n1` RAM Avail |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---|---|---|
| **H1** | H1: Cross-Node OLTP Multi-Blocker (N1<->N2) + Hidden DML + 1 Real LONG_TX (5.5m) | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 0 | 7.8 ms / 3.7 ms | 839.7 ms | **15** | +0 | 0.11/0.24/0.29 (idle 92%) | 1247 MB |
| **H2** | H2: Quiet-Lock Hour (0 Locks, 0 LONG_TX + Live Background OLTP on Both Nodes) | 0 (Quiet+OLTP) | 0 OK (0L/0T) / 0F | 0 | 0 | 0 | 7.6 ms / 3.7 ms | 839.7 ms | **15** | +0 | 0.27/0.31/0.35 (idle 89%) | 1285 MB |
| **H3** | H3: Cross-Node TM Enqueue (Mode 3 vs 6) + 3 DBMS_SCHEDULER Batch Jobs | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 0 | 7.7 ms / 3.7 ms | 778 ms | **15** | +0 | 0.22/0.29/0.33 (idle 88%) | 1275 MB |
| **H4** | H4: Cross-Node Peak Storm (3-Level + 4 Waiters + GES Deadlock ORA-00060) + 1 LONG_TX (5.5m) | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 0 | 7.7 ms / 3.6 ms | 777.3 ms | **15** | +1 | 0.40/0.47/0.49 (idle 92%) | 1311 MB |

---

## 5. Bảng Tích Lũy Cộng Dồn & Biểu Đồ Xu Hướng (H0 → H4)
| Mốc | Lượt `probe` tích lũy (N1+N2) | Bắt log `OK` cộng dồn | `adump` tổng (N1+N2) | `logs/` tổng | `probe` CPU/lần | `diag` CPU/lần | `DISK_READS` | `rac18n1` RAM Avail |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **H0** | 0 | +0 | +0 | 48 KB | — | — | **0** | 1287 MB |
| **H1** | 239 | +10 | +0 | 204 KB | 3.7 ms | 839.7 ms | **15** | 1247 MB |
| **H2** | 479 | +10 | +0 | 204 KB | 3.7 ms | 839.7 ms | **15** | 1285 MB |
| **H3** | 720 | +20 | +0 | 316 KB | 3.7 ms | 778 ms | **15** | 1275 MB |
| **H4** | 960 | +30 | +1 | 448 KB | 3.6 ms | 777.3 ms | **15** | 1311 MB |

### Biểu đồ 1: Lượt bắt log `OK` cộng dồn & `adump` qua 4 giờ (RAC 2-Node Non-CDB + SCAN Wallet)
```mermaid
xychart-beta
    title "RAC 2-Node Non-CDB 4h Soak: Capture OK & adump (H0 -> H4)"
    x-axis ["H0", "H1(N1<->N2)", "H2(Quiet+OLTP)", "H3(TM+Jobs)", "H4(Storm+GES)"]
    y-axis "So luong" 0 --> 60
    line "adump (+, N1+N2)" [0, 0, 0, 0, 1]
    bar "Capture OK (+)" [0, 10, 10, 20, 30]
```

### Biểu đồ 2: DB CPU trung bình `diag.sql` (ms) & `rac18n1` RAM Avail (MB)
```mermaid
xychart-beta
    title "RAC 2-Node Non-CDB 4h Soak: diag DB CPU (ms) & rac18n1 RAM Avail (MB)"
    x-axis ["H1(N1<->N2)", "H2(Quiet+OLTP)", "H3(TM+Jobs)", "H4(Storm+GES)"]
    y-axis "ms / MB" 0 --> 2500
    line "RAM Avail (MB)" [1247, 1285, 1275, 1311]
    bar "diag DB CPU (ms)" [839.7, 839.7, 778, 777.3]
```

---

## 6. Kết Luận Đánh Giá Bộ `non-cdb/` trên RAC 2-Node Non-CDB + ASM + SCAN (4 Giờ)
- **Thời gian thực hiện:** `2026-12-16 11:33:35 +0700` → `2026-12-16 15:34:00 +0700` (HOÀN TẤT ĐỦ 4/4 GIỜ)
- **Tổng lượt bắt log qua `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`, 0 SYSDBA):** **`+30 OK`** (`28 LOCK`, `2 LONG_TX`) | **`+0 WARN_PARTIAL`** | **`+0 FAIL`** | **`+0 PROBE_FAIL`** | **`+0 WALLET_FAIL`**
- **Kiểm chứng `adump` xuyên 2 node:** Tổng `adump` hệ thống tăng `+1` files; trong đó số file `.aud` phát sinh từ **user monitor / `sqlplus` = `0` files** (N1=`0`, N2=`0`)!
- **Giờ yên tĩnh H2 (60 phút, 0 lock, CÓ tải nền OLTP liên tục trên 2 node):** Capture `0 OK (0L/0T) / 0F` → **`0` cảnh báo giả**.
- **Tài nguyên cuối bài test:** ASM `+DATA` `20476 MB` / `+FRA` `10236 MB` | `rac18n1` RAM avail `1267 MB` | `rac18n2` RAM avail `1016 MB` | `logs/` = `448 KB`.
- **Trạng thái sau kiểm thử:** Đã tự động dừng tải nền OLTP và comment `#` tắt `crontab` trên `rac18n1`; số lock tồn đọng `gv$lock (request > 0)` = **`0`**.
