# Báo Cáo Kiểm Chứng Tải Cao (2 Triệu Dòng + Đủ 7 Kịch Bản) — Bộ `non-cdb/` (`LONG_TX_MIN=2`) trên RAC 2-Node Non-CDB + ASM + SCAN

**Môi trường kiểm thử thực tế (mô phỏng 1-1 Production CATOS):**
- **Cluster:** Oracle Database 18c SE2 **RAC 2-Node Non-CDB** (`NCDB181` trên `rac18n1` + `NCDB182` trên `rac18n2`, `CDB = NO`, `CON_ID = 0`, `control_management_pack_access = NONE`, ASM `+DATA`/`+FRA`, SCAN `rac18-scan.rac18.local`).
- **Cấu hình bản cuối (khớp 3/3 `sha256sum` với `non-cdb/` HEAD):**
  - **Strict Wallet-Only (`/@MOCK_LOCK_TEST_3` qua SCAN)**, user chỉ đọc 10 quyền `SELECT` (`IS_DBA = FALSE`, `0` `cdb_objects`, `0` `SYS.*$`, **fail-closed 0 fallback `SYSDBA`**).
  - **`WAIT_SEC = 15s`**, **`LONG_TX_MIN = 2` phút**, **`LONG_TX_COOLDOWN_SEC = 180s`** (bắt gọn giao dịch treo 2–3 phút trên CATOS), `TICKS` tự tính động theo `POLL_SEC`.
- **Workload nặng:** Nạp **2,000,000 dòng** (`1,000,000` dòng `APP_DEMO.ACCOUNTS` + `1,000,000` dòng `APP_DEMO.ORDERS`) + **4 luồng OLTP nền chạy liên tục** trên cả 2 node + chạy đủ **6 chặng / 7 kịch bản Production** xuyên 2 node (100% user thường `app_demo`, 0 `SYSDBA`), sau đó tự động `TRUNCATE DROP STORAGE` dọn sạch dữ liệu test.
```text
1af99e35467b17fd3a0463ff1a5247277131ee0ed307c61d13e77de1af872061  /home/oracle/monitor_script/mon.sh
6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343  /home/oracle/monitor_script/probe.sql
090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6  /home/oracle/monitor_script/diag.sql
```

## 1. Baseline trước khi chạy (`2026-12-16 20:26:26 +0700`, sau khi nạp 2,000,000 dòng)
- **Host:** Disk `/` trống `36 GB` | RAM available `7770 MB`
- **rac18n1 (`NCDB181`):** Disk `/u01` trống `23 GB` | Load `0.93/0.55/0.45` | CPU Idle `94%` | RAM used `2418 MB` / avail `1244 MB`
- **rac18n2 (`NCDB182`):** Load `0.10/0.29/0.31` | CPU Idle `90%` | RAM avail `1393 MB`
- **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
- **Baseline `adump` (N1+N2):** `106` files | **Baseline `logs/`:** `588 KB`
- **Baseline `monitor.log`:** OK=`42`, WARN=`0`, FAIL=`0`, PROBE_FAIL=`0`, WALLET_FAIL=`1`

## 2. Ma trận 6 Chặng — Đủ 7 Kịch Bản Production (2M Dòng + 4 Luồng OLTP Nền)
| Chặng | Kịch bản tải xuyên 2 node (`NCDB181` ↔ `NCDB182`) | Mục tiêu kiểm chứng |
|---|---|---|
| **S1** | Cross-Node Multi-Blocker (`N1 <-> N2`, 1M-row `ACCOUNTS` + `ORDERS`, Hidden DML) | Bắt lock chéo 2 node, `LOCKED_ROWID`, cô lập `OBJ=Y` theo từng blocker |
| **S2** | **Standalone `LONG_TX` 2.5 phút (`155s`, 0 waiter trên `NCDB182`)** | **Chứng minh ngưỡng `LONG_TX_MIN=2`: không bắn sớm trước 2p, bắn `OK reason=LONG_TX` tại >= 2p & giữ cooldown `180s`** |
| **S3** | **Quiet-Lock 90 giây (0 lock, 0 long-tx, CÓ 4 luồng OLTP nặng chạy liên tục 2 node)** | Chứng minh **`0` cảnh báo giả** dưới tải OLTP nặng + **`0` file `adump` từ monitor** |
| **S4** | Cross-Node `TM Enqueue` (Mode 3 trên `NCDB181` + `NCDB182` vs Mode 6 `LOCK TABLE`) | Bắt `TM` xuyên node, đảm bảo `LOCKED_ROWID = NULL` (không dựng ROWID rác) |
| **S5** | 3 `DBMS_SCHEDULER` Batch Jobs tranh chấp trên `ACCOUNTS` (1M dòng) | Bắt root blocker & waiter dạng Oracle background job (`J00x`) |
| **S6** | **Cross-Node Peak Storm 3 tầng (`N1 → N2 → 4 Waiters`) + GES Deadlock `ORA-00060`** | Truy vết chuỗi `FBI/FBS` đa tầng + đối chiếu GES deadlock trong `alert.log` |

---

## 3. Nhật ký Chi tiết Từng Chặng (S1 → S6)

### Chặng S1 — S1: Cross-Node Multi-Blocker (N1<->N2, 2M-row Tables, Hidden DML, ROWID)
- **Khung giờ:** `2026-12-16 20:26:26 +0700` → `2026-12-16 20:27:17 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+1 OK` (`1 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_191802.log perm=600 size=17725B sql_errors=0 complete=1 rowid=AAASEUAAHAAAACTAEY`
- **Tải CPU / RAM / ASM cuối chặng S1:**
  - **rac18n1 (`NCDB181`):** Load `0.67/0.57/0.46` | CPU Idle `84%` | RAM used `2438 MB` / avail `1231 MB` | `mon.sh` RSS `2704 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.47/0.35/0.33` | CPU Idle `92%` | RAM avail `1389 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `608 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct          4       19.3        7.5          0            75 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          1      709.8      418.3          2          1463 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          1      188.8      127.7          0           624 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          1       62.3       46.1          0           266 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          1       86.7       62.2          0           140 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          1       59.5       46.3          0           214 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          1        3.7        2.9          0           122 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Chặng S2 — S2: Standalone LONG_TX 2.5p (155s, 0 Waiters, NCDB182 -> Nguong 2p + Cooldown 180s)
- **Khung giờ:** `2026-12-16 20:27:21 +0700` → `2026-12-16 20:29:59 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+1 OK` (`0 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_192046.log perm=600 size=9797B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối chặng S2:**
  - **rac18n1 (`NCDB181`):** Load `1.08/0.80/0.57` | CPU Idle `87%` | RAM used `2446 MB` / avail `1217 MB` | `mon.sh` RSS `2716 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.30/0.35/0.33` | CPU Idle `82%` | RAM avail `1379 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `624 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct         16       13.3        4.7          0            19 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          2      850.2      466.5          2           732 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          2      192.5      129.2          0           328 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          2       40.4         28          0           140 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          2       55.7       38.6          0            72 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 8tg7mnx2gfuvn          1      940.1      443.4          0           361 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          2       46.2       33.2          0           108 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          2        1.9        1.5          0            61 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
9 rows selected.
```

### Chặng S3 — S3: Quiet-Lock 90s (0 Lock, 0 LONG_TX + 4 Luong OLTP Nang Tren 2M Dong)
- **Khung giờ:** `2026-12-16 20:30:04 +0700` → `2026-12-16 20:31:34 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+0 OK` (`0 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_192046.log perm=600 size=9797B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối chặng S3:**
  - **rac18n1 (`NCDB181`):** Load `0.97/0.86/0.62` | CPU Idle `95%` | RAM used `2409 MB` / avail `1255 MB` | `mon.sh` RSS `2632 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.30/0.34/0.32` | CPU Idle `84%` | RAM avail `1391 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `624 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct         22       11.9        4.4          0            14 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          2      850.2      466.5          2           732 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          2      192.5      129.2          0           328 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          2       40.4         28          0           140 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          2       55.7       38.6          0            72 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 8tg7mnx2gfuvn          1      940.1      443.4          0           361 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          2       46.2       33.2          0           108 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          2        1.9        1.5          0            61 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
9 rows selected.
```

### Chặng S4 — S4: Cross-Node TM Enqueue (Mode 3 N1+N2 vs Mode 6 -> LOCKED_ROWID=NULL)
- **Khung giờ:** `2026-12-16 20:31:37 +0700` → `2026-12-16 20:32:28 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+1 OK` (`1 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_192346.log perm=600 size=10519B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / ASM cuối chặng S4:**
  - **rac18n1 (`NCDB181`):** Load `0.78/0.80/0.61` | CPU Idle `89%` | RAM used `2405 MB` / avail `1259 MB` | `mon.sh` RSS `2712 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.64/0.42/0.35` | CPU Idle `89%` | RAM avail `1391 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `636 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct         26         11        4.1          0            12 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          3     1003.1      497.9          2           488 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          3      193.9      130.7          0           229 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          3       34.1       23.5          0            98 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          3       49.4       33.4          0            50 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 8tg7mnx2gfuvn          2      734.7      373.3          0           279 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          3       50.3       31.9          0            73 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          3        1.3          1          0            41 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
9 rows selected.
```

### Chặng S5 — S5: 3 DBMS_SCHEDULER Batch Jobs Tranh Chap Tren ACCOUNTS (1M Dong)
- **Khung giờ:** `2026-12-16 20:32:32 +0700` → `2026-12-16 20:33:19 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+1 OK` (`1 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_192446.log perm=600 size=7268B sql_errors=0 complete=1 rowid=AAASESAAHAAAACDAHQ`
- **Tải CPU / RAM / ASM cuối chặng S5:**
  - **rac18n1 (`NCDB181`):** Load `1.82/1.05/0.70` | CPU Idle `90%` | RAM used `2418 MB` / avail `1245 MB` | `mon.sh` RSS `2676 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.71/0.46/0.37` | CPU Idle `87%` | RAM avail `1378 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `644 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct         30       10.6        4.1          0            10 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          4     1010.4      504.9          2           372 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          4      193.8      129.7          0           172 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          4       30.6         21          0            77 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          4       40.5       26.9          0            38 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 8tg7mnx2gfuvn          3      623.3      300.8          0           211 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          4       48.2       29.1          0            55 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          4          1         .8          0            31 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
9 rows selected.
```

### Chặng S6 — S6: Cross-Node Peak Storm 3 Tang (N1->N2->4 Waiters) + GES Deadlock ORA-00060
- **Khung giờ:** `2026-12-16 20:33:23 +0700` → `2026-12-16 20:34:16 +0700`
- **Kết quả `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`):** `+2 OK` (`2 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_192549.log perm=600 size=5089B sql_errors=0 complete=1 rowid=AAASESAAHAAAACDACr`
- **Tải CPU / RAM / ASM cuối chặng S6:**
  - **rac18n1 (`NCDB181`):** Load `1.62/1.10/0.74` | CPU Idle `89%` | RAM used `2411 MB` / avail `1245 MB` | `mon.sh` RSS `2676 KB` | `/u01` trống `23 GB`
  - **rac18n2 (`NCDB182`):** Load `0.37/0.42/0.36` | CPU Idle `80%` | RAM avail `1372 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB` | **Host:** `/` trống `36 GB`
  - **Audit `adump` (N1+N2) & Logs:** `adump` = `106` files (**tăng `+0`**) | `logs/` = `664 KB`
- **GES Deadlock `ORA-00060` ghi nhận trong `alert_NCDB181/182.log` (tích lũy):** `4` sự kiện
- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 2`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         2 gng92qv2n5uct         34       10.1          4          0             9 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         2 7jtshnpwmn7x5          6      984.3      484.8          2           257 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         2 dfbv16ky34dzn          6        186      121.2          0           120 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         2 1v8w0xvwrxtnh          6         25       16.8          0            54 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         2 g69gqghd6kbc5          6       35.9         24          0            26 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         2 8tg7mnx2gfuvn          1      504.8      331.5          0           812 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 8tg7mnx2gfuvn          5      508.7      257.8          0           159 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         2 fysascnmj08na          6       42.2       24.6          0            37 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         2 50445yrvx73ur          6         .7         .5          0            20 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
9 rows selected.
```

---

## 4. Bảng Tổng Kết 6 Chặng — Đủ 7 Kịch Bản Production (`LONG_TX_MIN=2`, 2M Dòng)
| Chặng | Kịch bản | Bắt log (`crontab`) | `WARN` | `PFAIL` | `WFAIL` | `probe` Avg / CPU | `diag` DB CPU | `DISK_READS` | `adump` (N1+N2) | `rac18n1` Load / Idle | `rac18n1` RAM Avail |
|---|---|---|---:|---:|---:|---:|---:|---:|---|---|---|
| **S1** | S1: Cross-Node Multi-Blocker (N1<->N2, 2M-row Tables, Hidden DML, ROWID) | 1 OK (1L/0T) / 0F | 0 | 0 | 0 | 19.3 ms / 7.5 ms | 1035.1 ms | **2** | +0 | 0.67/0.57/0.46 (idle 84%) | 1231 MB |
| **S2** | S2: Standalone LONG_TX 2.5p (155s, 0 Waiters, NCDB182 -> Nguong 2p + Cooldown 180s) | 1 OK (0L/1T) / 0F | 0 | 0 | 0 | 13.3 ms / 4.7 ms | 1084.6 ms | **2** | +0 | 1.08/0.80/0.57 (idle 87%) | 1217 MB |
| **S3** | S3: Quiet-Lock 90s (0 Lock, 0 LONG_TX + 4 Luong OLTP Nang Tren 2M Dong) | 0 OK (0L/0T) / 0F | 0 | 0 | 0 | 11.9 ms / 4.4 ms | 1084.6 ms | **2** | +0 | 0.97/0.86/0.62 (idle 95%) | 1255 MB |
| **S4** | S4: Cross-Node TM Enqueue (Mode 3 N1+N2 vs Mode 6 -> LOCKED_ROWID=NULL) | 1 OK (1L/0T) / 0F | 0 | 0 | 0 | 11 ms / 4.1 ms | 1077.8 ms | **2** | +0 | 0.78/0.80/0.61 (idle 89%) | 1259 MB |
| **S5** | S5: 3 DBMS_SCHEDULER Batch Jobs Tranh Chap Tren ACCOUNTS (1M Dong) | 1 OK (1L/0T) / 0F | 0 | 0 | 0 | 10.6 ms / 4.1 ms | 1020.8 ms | **2** | +0 | 1.82/1.05/0.70 (idle 90%) | 1245 MB |
| **S6** | S6: Cross-Node Peak Storm 3 Tang (N1->N2->4 Waiters) + GES Deadlock ORA-00060 | 2 OK (2L/0T) / 0F | 0 | 0 | 0 | 10.1 ms / 4 ms | 942 ms | **2** | +0 | 1.62/1.10/0.74 (idle 89%) | 1245 MB |

---

## 5. Trích Đoạn Bằng Chứng Thực Tế Bắt Từ `crontab` (Bản `LONG_TX_MIN=2`)

### 5.1. Mẫu Log `LOCK` Chặng S1 (Cross-Node Multi-Blocker + `LOCKED_ROWID` + `OBJ=Y`)
- File: `lock_20261216_191802.log`
```text

SYSTIMESTAMP                                                                INSTANCE_NAME    HOST_NAME                                                        IS_
--------------------------------------------------------------------------- ---------------- ---------------------------------------------------------------- ---
16-DEC-26 07.18.12.995868 PM +07:00                                         NCDB182          rac18n2.rac18.local                                              NO

Elapsed: 00:00:00.03
[1] SESSIONS

INST_ID        SID    SERIAL#         BI         BS        FBI        FBS USERNAME       STATUS   LAST_CALL_ET LOGON_T        SQL_STAR OSUSER     PROCESS    MACHINE            PROGRAM                MODULE               ACTION           CLIENT_IDENTIFIE       WSEC EVENT                          SQL_ID        PREV_SQL_ID          RWO
------- ---------- ---------- ---------- ---------- ---------- ---------- -------------- -------- ------------ -------------- -------- ---------- ---------- ------------------ ---------------------- -------------------- ---------------- ---------------- ---------- ------------------------------ ------------- ------------- ----------
LOCKED_OBJ                       LOCKED_ROWID
-------------------------------- ------------------
      1         53      13395                                             APP_DEMO       ACTIVE             24 12-16 19:17:38 19:17:37 oracle     24490      rac18n1.rac18.loca sqlplus@rac18n1.rac18. CATOS_ORDER_API      PAY_ACCOUNT      CUST_81                  24 PL/SQL lock timer              126n2wnwgk8tb 0mr7azgm9psws      73964


      1        288      20665          2        283          2        283 APP_DEMO       ACTIVE             22 12-16 19:17:40 19:17:39 oracle     24563      rac18n1.rac18.loca sqlplus@rac18n1.rac18. CATOS_INV_JOB        UPD_281          REQ_281                  22 enq: TX - row lock contention  9zvqstxqunjpu 3a16m8gwqrz8y      73966
APP_DEMO.ORDERS                  AAASEUAAHAAAACTAEY

      2        277       6653          1         53          1         53 APP_DEMO       ACTIVE             22 12-16 19:17:50 19:17:50 oracle     24591      rac18n1.rac18.loca sqlplus@rac18n1.rac18. CATOS_PAY_WEB        DEBIT_81         REQ_81                   22 enq: TX - row lock contention  f3yjafaaq16f3 4tvc2vhu69b38      73964
APP_DEMO.ACCOUNTS                AAASESAAHAAAACDABQ

      2        283      58796                                             APP_DEMO       ACTIVE             24 12-16 19:17:48 19:17:48 oracle     24484      rac18n1.rac18.loca sqlplus@rac18n1.rac18. CATOS_BILL_API       SETTLE_ORDER     ORD_281                  24 PL/SQL lock timer              f3qjwx4cczmzj 0mr7azgm9psws      73966



Elapsed: 00:00:00.82
[2] LOCKS

INST_ID        SID      BLOCK TY        ID1        ID2      LMODE    REQUEST      CTIME
------- ---------- ---------- -- ---------- ---------- ---------- ---------- ----------
      2        283          2 TX     851968         46          6          0         25
      2        277          0 TX     262147        735          0          6         23
      1         53          2 TX     262147        735          6          0         25
      1        288          0 TX     851968         46          0          6         23

Elapsed: 00:00:00.21
[3] LOCKED OBJECTS

INST_ID        SID ORACLE_USERNAM LOCKED_MODE  OBJECT_ID LOCKED_OBJ
------- ---------- -------------- ----------- ---------- --------------------------------
      1         53 APP_DEMO                 3      73964 APP_DEMO.ACCOUNTS
      1        288 APP_DEMO                 3      73966 APP_DEMO.ORDERS
      2        277 APP_DEMO                 3      73964 APP_DEMO.ACCOUNTS
      2        283 APP_DEMO                 3      73966 APP_DEMO.ORDERS

Elapsed: 00:00:00.07
[4] TRANSACTIONS (LOCK + LONG_TX >= 2 MIN)

INST_ID        SID USERNAME       STATUS   LAST_CALL_ET     TX_MIN START_TIME            USED_UBLK  USED_UREC TX_FLAG  MACHINE            MODULE               SQL_ID        PREV_SQL_ID
------- ---------- -------------- -------- ------------ ---------- -------------------- ---------- ---------- -------- ------------------ -------------------- ------------- -------------
      1         53 APP_DEMO       ACTIVE             26         .6 12/16/26 19:17:37             1          1 LOCK     rac18n1.rac18.loca CATOS_ORDER_API      126n2wnwgk8tb 0mr7azgm9psws
      2        283 APP_DEMO       ACTIVE             25         .4 12/16/26 19:17:48             1          1 LOCK     rac18n1.rac18.loca CATOS_BILL_API       f3qjwx4cczmzj 0mr7azgm9psws

Elapsed: 00:00:00.09
[5] BLOCKER OPEN CURSORS (TOP 30 PER BLOCKER, PER-BLOCKER OBJECT-MATCH + DML + RECENCY)

INST_ID        SID SQL_ID        CURSOR_TYPE              CMD_TYPE OBJ LAST_ACTIVE    SQL_TEXT
------- ---------- ------------- ---------------------- ---------- --- -------------- ------------------------------------------------------------------------------------------------------------------------
      1         53 4b9dktbmcvg1p PL/SQL CURSOR CACHED            6 Y   12-16 19:17:37 UPDATE /*+ NO_PARALLEL */ APP_DEMO.ACCOUNTS SET BALANCE = BALANCE + 1 WHERE ACCT_ID = :B1
      1         53 126n2wnwgk8tb OPEN                           47 N   12-16 19:17:37 BEGIN app_demo.sp_h1_acct_hidden(81, 38); END;
      1         53 5qgz1p0cut7mx SESSION CURSOR CACHED          47 N   12-16 19:17:37 BEGIN DBMS_OUTPUT.DISABLE; END;
      1         53 g4y6nw3tts7cc SESSION CURSOR CACHED          47 N   12-16 19:17:37 BEGIN DBMS_APPLICATION_INFO.SET_MODULE(:1,NULL); END;
      1         53 0k8522rmdzg4k SESSION CURSOR CACHED           3 N   12-16 19:17:37 select privilege# from sysauth$ where (grantee#=:1 or grantee#=1) and privilege#>0
      1         53 0mr7azgm9psws PL/SQL CURSOR CACHED            3 N   12-16 19:17:37 SELECT COUNT(*) FROM DUAL
      1         53 2s9mmb6g8kbqb SESSION CURSOR CACHED           3 N   12-16 19:17:37 SELECT DECODE('A','A','1','2') FROM SYS.DUAL
      1         53 5x2x7y2umr3y7 SESSION CURSOR CACHED           3 N   12-16 19:17:37 select decode(upper(failover_method), NULL, 0 , 'BASIC', 1, 'PRECONNECT', 2 , 'PREPARSE', 4 , 0), decode(upper(failover_
                                                                                      type), NULL, 1,  'NONE', 1, 'SESSION', 2, 'SELECT',  4, 'TRANSACTION',  8, 'AUTO' , 8,  1 ), failover_retries, failover_
                                                                                      delay, flags, nvl(replay_initiation_timeout, 900), decode(upper(session_state_consistency), 'STATIC', 16, 0), failover_r
                                                                                      estore from sys.service$ where name = :1

      1         53 6u5zqzz2nm55c SESSION CURSOR CACHED           3 N   12-16 19:17:37 SELECT DECODE(USER, 'XS$NULL',  XS_SYS_CONTEXT('XS$SESSION','USERNAME'), USER) FROM SYS.DUAL
      1         53 7hys3h7ysgf9m SESSION CURSOR CACHED           3 N   12-16 19:17:37 SELECT ATTRIBUTE,SCOPE,NUMERIC_VALUE,CHAR_VALUE,DATE_VALUE FROM SYSTEM.PRODUCT_PRIVS WHERE (UPPER('SQL*Plus') LIKE UPPER
                                                                                      (PRODUCT)) AND (USER LIKE USERID)

      1         53 865qwpcdyggkk SESSION CURSOR CACHED           3 N   12-16 19:17:37 select spare6 from user$ where user#=:1
      1         53 9s5cdq3h4nfbj SESSION CURSOR CACHED           3 N   12-16 19:17:37 select dummy from dual where  user = 'SYS' or user = 'SYSTEM'
      1         53 cw6vxf0kbz3v1 SESSION CURSOR CACHED           3 N   12-16 19:17:37 SELECT CHAR_VALUE FROM SYSTEM.PRODUCT_PRIVS WHERE   (UPPER('SQL*Plus') LIKE UPPER(PRODUCT)) AND   ((USER LIKE USERID) OR
                                                                                       (USERID = 'PUBLIC')) AND   (UPPER(ATTRIBUTE) = 'ROLES')

      1         53 f0h5rpzmhju11 SESSION CURSOR CACHED           3 N   12-16 19:17:37 select SYS_CONTEXT('USERENV', 'SERVER_HOST'), SYS_CONTEXT('USERENV', 'DB_UNIQUE_NAME'), SYS_CONTEXT('USERENV', 'INSTANCE
                                                                                      _NAME'), SYS_CONTEXT('USERENV', 'INSTANCE'), STARTUP_TIME, SYS_CONTEXT('USERENV', 'DB_DOMAIN'), SYS_CONTEXT('USERENV', '
                                                                                      SERVICE_NAME')  from v$instance

      2        283 9fx01v12skmj6 PL/SQL CURSOR CACHED            6 Y   12-16 19:17:48 UPDATE /*+ NO_PARALLEL */ APP_DEMO.ORDERS SET AMOUNT = AMOUNT + 10 WHERE ORDER_ID = :B1
      2        283 5qgz1p0cut7mx SESSION CURSOR CACHED          47 N   12-16 19:17:48 BEGIN DBMS_OUTPUT.DISABLE; END;
      2        283 f3qjwx4cczmzj OPEN                           47 N   12-16 19:17:48 BEGIN app_demo.sp_h1_ord_hidden(281, 38); END;
      2        283 g4y6nw3tts7cc SESSION CURSOR CACHED          47 N   12-16 19:17:48 BEGIN DBMS_APPLICATION_INFO.SET_MODULE(:1,NULL); END;
      2        283 03guhbfpak0w7 SESSION CURSOR CACHED           3 N   12-16 19:17:48 select /*+ index(idl_ub1$ i_idl_ub11) */ piece#,length,piece from idl_ub1$ where obj#=:1 and part=:2 and version=:3 orde
                                                                                      r by piece#

      2        283 0k8522rmdzg4k SESSION CURSOR CACHED           3 N   12-16 19:17:48 select privilege# from sysauth$ where (grantee#=:1 or grantee#=1) and privilege#>0
      2        283 0mr7azgm9psws PL/SQL CURSOR CACHED            3 N   12-16 19:17:48 SELECT COUNT(*) FROM DUAL
      2        283 2s9mmb6g8kbqb SESSION CURSOR CACHED           3 N   12-16 19:17:48 SELECT DECODE('A','A','1','2') FROM SYS.DUAL
      2        283 3un99a0zwp4vd SESSION CURSOR CACHED           3 N   12-16 19:17:48 select owner#,name,namespace,remoteowner,linkname,p_timestamp,p_obj#, nvl(property,0),subname,type#,flags,d_attrs from d
                                                                                      ependency$ d, obj$ o where d_obj#=:1 and p_obj#=obj#(+) order by order#
```

### 5.2. Mẫu Log `LONG_TX` Chặng S2 (Giao dịch treo 2.5 phút trên `NCDB182`, 0 waiter — vượt ngưỡng `LONG_TX_MIN=2`)
- File: `lock_20261216_192046.log`
```text

SYSTIMESTAMP                                                                INSTANCE_NAME    HOST_NAME                                                        IS_
--------------------------------------------------------------------------- ---------------- ---------------------------------------------------------------- ---
16-DEC-26 07.20.57.510462 PM +07:00                                         NCDB182          rac18n2.rac18.local                                              NO

Elapsed: 00:00:00.00
[1] SESSIONS

INST_ID        SID    SERIAL#         BI         BS        FBI        FBS USERNAME       STATUS   LAST_CALL_ET LOGON_T        SQL_STAR OSUSER     PROCESS    MACHINE            PROGRAM                MODULE               ACTION           CLIENT_IDENTIFIE       WSEC EVENT                          SQL_ID        PREV_SQL_ID          RWO
------- ---------- ---------- ---------- ---------- ---------- ---------- -------------- -------- ------------ -------------- -------- ---------- ---------- ------------------ ---------------------- -------------------- ---------------- ---------------- ---------- ------------------------------ ------------- ------------- ----------
LOCKED_OBJ                       LOCKED_ROWID
-------------------------------- ------------------
      2        277      59334                                             APP_DEMO       ACTIVE            131 12-16 19:18:47 19:18:47 oracle     28384      rac18n1.rac18.loca sqlplus@rac18n1.rac18. CATOS_ORDER_API      PAY_ACCOUNT      CUST_555                131 PL/SQL lock timer              2jgmngx7c6nv7 0mr7azgm9psws      73965



Elapsed: 00:00:01.20
[2] LOCKS

no rows selected

Elapsed: 00:00:00.23
[3] LOCKED OBJECTS

INST_ID        SID ORACLE_USERNAM LOCKED_MODE  OBJECT_ID LOCKED_OBJ
------- ---------- -------------- ----------- ---------- --------------------------------
      2        277 APP_DEMO                 3      73964 APP_DEMO.ACCOUNTS

Elapsed: 00:00:00.02
[4] TRANSACTIONS (LOCK + LONG_TX >= 2 MIN)

INST_ID        SID USERNAME       STATUS   LAST_CALL_ET     TX_MIN START_TIME            USED_UBLK  USED_UREC TX_FLAG  MACHINE            MODULE               SQL_ID        PREV_SQL_ID
------- ---------- -------------- -------- ------------ ---------- -------------------- ---------- ---------- -------- ------------------ -------------------- ------------- -------------
      2        277 APP_DEMO       ACTIVE            131        2.2 12/16/26 19:18:47             1          1 LONG_TX  rac18n1.rac18.loca CATOS_ORDER_API      2jgmngx7c6nv7 0mr7azgm9psws

Elapsed: 00:00:00.03
[5] BLOCKER OPEN CURSORS (TOP 30 PER BLOCKER, PER-BLOCKER OBJECT-MATCH + DML + RECENCY)

INST_ID        SID SQL_ID        CURSOR_TYPE              CMD_TYPE OBJ LAST_ACTIVE    SQL_TEXT
------- ---------- ------------- ---------------------- ---------- --- -------------- ------------------------------------------------------------------------------------------------------------------------
      2        277 4b9dktbmcvg1p PL/SQL CURSOR CACHED            6 Y   12-16 19:18:47 UPDATE /*+ NO_PARALLEL */ APP_DEMO.ACCOUNTS SET BALANCE = BALANCE + 1 WHERE ACCT_ID = :B1
      2        277 2jgmngx7c6nv7 OPEN                           47 N   12-16 19:18:47 BEGIN app_demo.sp_h1_acct_hidden(555, 155); END;
      2        277 5qgz1p0cut7mx SESSION CURSOR CACHED          47 N   12-16 19:18:47 BEGIN DBMS_OUTPUT.DISABLE; END;
      2        277 g4y6nw3tts7cc SESSION CURSOR CACHED          47 N   12-16 19:18:47 BEGIN DBMS_APPLICATION_INFO.SET_MODULE(:1,NULL); END;
      2        277 03guhbfpak0w7 SESSION CURSOR CACHED           3 N   12-16 19:18:47 select /*+ index(idl_ub1$ i_idl_ub11) */ piece#,length,piece from idl_ub1$ where obj#=:1 and part=:2 and version=:3 orde
                                                                                      r by piece#

      2        277 0k8522rmdzg4k SESSION CURSOR CACHED           3 N   12-16 19:18:47 select privilege# from sysauth$ where (grantee#=:1 or grantee#=1) and privilege#>0
      2        277 0mr7azgm9psws PL/SQL CURSOR CACHED            3 N   12-16 19:18:47 SELECT COUNT(*) FROM DUAL
      2        277 2s9mmb6g8kbqb SESSION CURSOR CACHED           3 N   12-16 19:18:47 SELECT DECODE('A','A','1','2') FROM SYS.DUAL
      2        277 3un99a0zwp4vd SESSION CURSOR CACHED           3 N   12-16 19:18:47 select owner#,name,namespace,remoteowner,linkname,p_timestamp,p_obj#, nvl(property,0),subname,type#,flags,d_attrs from d
                                                                                      ependency$ d, obj$ o where d_obj#=:1 and p_obj#=obj#(+) order by order#

      2        277 5x2x7y2umr3y7 SESSION CURSOR CACHED           3 N   12-16 19:18:47 select decode(upper(failover_method), NULL, 0 , 'BASIC', 1, 'PRECONNECT', 2 , 'PREPARSE', 4 , 0), decode(upper(failover_
                                                                                      type), NULL, 1,  'NONE', 1, 'SESSION', 2, 'SELECT',  4, 'TRANSACTION',  8, 'AUTO' , 8,  1 ), failover_retries, failover_
                                                                                      delay, flags, nvl(replay_initiation_timeout, 900), decode(upper(session_state_consistency), 'STATIC', 16, 0), failover_r
                                                                                      estore from sys.service$ where name = :1

      2        277 6u5zqzz2nm55c SESSION CURSOR CACHED           3 N   12-16 19:18:47 SELECT DECODE(USER, 'XS$NULL',  XS_SYS_CONTEXT('XS$SESSION','USERNAME'), USER) FROM SYS.DUAL
      2        277 7hys3h7ysgf9m SESSION CURSOR CACHED           3 N   12-16 19:18:47 SELECT ATTRIBUTE,SCOPE,NUMERIC_VALUE,CHAR_VALUE,DATE_VALUE FROM SYSTEM.PRODUCT_PRIVS WHERE (UPPER('SQL*Plus') LIKE UPPER
                                                                                      (PRODUCT)) AND (USER LIKE USERID)

      2        277 865qwpcdyggkk SESSION CURSOR CACHED           3 N   12-16 19:18:47 select spare6 from user$ where user#=:1
      2        277 8swypbbr0m372 SESSION CURSOR CACHED           3 N   12-16 19:18:47 select order#,columns,types from access$ where d_obj#=:1
      2        277 9s5cdq3h4nfbj SESSION CURSOR CACHED           3 N   12-16 19:18:47 select dummy from dual where  user = 'SYS' or user = 'SYSTEM'
      2        277 9tt2m0mpc2qqp SESSION CURSOR CACHED           3 N   12-16 19:18:47 select /*+ index(idl_char$ i_idl_char1) */ piece#,length,piece from idl_char$ where obj#=:1 and part=:2 and version=:3 o
                                                                                      rder by piece#

      2        277 a3jpjzh7mtwwp SESSION CURSOR CACHED           3 N   12-16 19:18:47 select /*+ index(idl_ub2$ i_idl_ub21) */ piece#,length,piece from idl_ub2$ where obj#=:1 and part=:2 and version=:3 orde
                                                                                      r by piece#

      2        277 b1wc53ddd6h3p SESSION CURSOR CACHED           3 N   12-16 19:18:47 select audit$,options from procedure$ where obj#=:1
      2        277 cw6vxf0kbz3v1 SESSION CURSOR CACHED           3 N   12-16 19:18:47 SELECT CHAR_VALUE FROM SYSTEM.PRODUCT_PRIVS WHERE   (UPPER('SQL*Plus') LIKE UPPER(PRODUCT)) AND   ((USER LIKE USERID) OR
                                                                                       (USERID = 'PUBLIC')) AND   (UPPER(ATTRIBUTE) = 'ROLES')

      2        277 f0h5rpzmhju11 SESSION CURSOR CACHED           3 N   12-16 19:18:47 select SYS_CONTEXT('USERENV', 'SERVER_HOST'), SYS_CONTEXT('USERENV', 'DB_UNIQUE_NAME'), SYS_CONTEXT('USERENV', 'INSTANCE
                                                                                      _NAME'), SYS_CONTEXT('USERENV', 'INSTANCE'), STARTUP_TIME, SYS_CONTEXT('USERENV', 'DB_DOMAIN'), SYS_CONTEXT('USERENV', '
                                                                                      SERVICE_NAME')  from v$instance

      2        277 fh5ufah919kun SESSION CURSOR CACHED           3 N   12-16 19:18:47 select /*+ index(idl_sb4$ i_idl_sb41) */ piece#,length,piece from idl_sb4$ where obj#=:1 and part=:2 and version=:3 orde
```

---

## 6. Biểu Đồ Tích Lũy & Kết Luận Nghiệm Thu
```mermaid
xychart-beta
    title "RAC 2-Node Non-CDB Heavy Verification (2M rows, LONG_TX_MIN=2): Capture OK & adump"
    x-axis ["Base", "S1(X-Node)", "S2(LTX 2.5m)", "S3(Quiet)", "S4(TM)", "S5(Jobs)", "S6(Storm)"]
    y-axis "So luong" 0 --> 12
    line "adump (+, N1+N2)" [0, 0, 0, 0, 0, 0, 0]
    bar "Capture OK (+)" [0, 1, 2, 2, 3, 4, 6]
```

- **Thời gian thực hiện:** `2026-12-16 20:26:26 +0700` → `2026-12-16 20:34:27 +0700` (**`8m1s`**, hoàn tất trọn vẹn **6/6 chặng — 7/7 kịch bản Production**).
- **Tổng lượt bắt log qua `crontab` (Strict Wallet SCAN `/@MOCK_LOCK_TEST_3`, 0 SYSDBA):** **`+6 OK`** (`5 LOCK`, `1 LONG_TX >= 2p`) | **`+0 WARN_PARTIAL`** | **`+0 FAIL`** | **`+0 PROBE_FAIL`** | **`+0 WALLET_FAIL`**
- **Kiểm chứng `adump` xuyên 2 node:** Số file `.aud` phát sinh từ **user monitor / `sqlplus` = `0` files** (N1=`0`, N2=`0`).
- **Chặng yên tĩnh S3 (90s, 0 lock, CÓ 4 luồng OLTP nặng trên 2 triệu dòng):** Capture `0 OK (0L/0T) / 0F` → **`0` cảnh báo giả**.
- **Dọn dữ liệu sau kiểm thử:** Đã tự động `TRUNCATE ... DROP STORAGE` toàn bộ 2,000,000 dòng tải test (khôi phục gọn 1,000 dòng sạch), dừng 4 luồng OLTP nền, comment `#` tắt `crontab`; ASM `+DATA` `20476 MB` / `+FRA` `10236 MB`, số lock tồn đọng = **`0`**.
