# Báo Cáo Soak Test 8 Giờ — Bản V2 (GitHub Chốt) + Oracle Wallet Read-Only
**Bộ script được test (đồng bộ 100% `sha256sum` với GitHub & `README.md`):**
- **Chế độ kết nối:** **Oracle Wallet Read-Only cô lập (`/@MON_LOCK_RO`, `ISDBA = FALSE`, `0` bảng `SYS.*$`)**
- **Đầy đủ các hạng mục review từ Sếp:** `LOCKED_OBJ`, `LOCKED_ROWID`, `OBJ_MATCH=Y` theo từng blocker (`/*+ INLINE */`), `LONG_TX >= 5 phút`, `last_call_et/program/action/client_identifier`, `WHENEVER SQLERROR CONTINUE`, `=== DIAG_COMPLETE ===`, `[7] WAIT CHAINS` cuối cùng, **`0 SIGKILL`**.
```text
1f2a446450d555f173e85253e4999ffe60a7c6e6fc95f7e132ce844fb5d655da  /home/oracle/monitor_script/mon.sh
acca44bd48102dff406db002b95b5f41d6c4cef2890fc20b3c15003f4b95d53a  /home/oracle/monitor_script/probe.sql
1a59ed001ef10e98a3a3c7cee87c5e772a1612183c0fda009baf0979e35ba4e3  /home/oracle/monitor_script/diag.sql
```

## 1. Thông tin Môi trường & Baseline (`2026-12-14 13:55:56 +0700`)
- **Cluster:** Oracle 18c SE2 RAC 2-node (`rac18n1` / `ORCL181`, `rac18n2` / `ORCL182`, `PDB1`)
- **Host:** Disk `/` trống `41 GB` | RAM available `11246 MB`
- **rac18n1:** Disk `/u01` trống `23 GB` | Load `0.48/0.37/0.36` | CPU Idle `88%` | RAM used `2169 MB` / avail `735 MB`
- **rac18n2:** Load `0.09/0.25/0.29` | CPU Idle `91%` | RAM avail `859 MB`
- **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
- **Baseline `adump`:** `4723` files (`63 MB`) | **Baseline `logs/`:** `1088 KB` | **Baseline `monitor.log`:** OK=`96`, WARN=`13`, FAIL=`0`, PROBE_FAIL=`9`

## 2. Lịch trình 8 Giờ Kiểm Thử Toàn Diện Bản V2 + Wallet
| Giờ | Kịch bản tải | Mục tiêu kiểm chứng |
|---|---|---|
| **H1** | OLTP sáng (TX + Multi-Table) + **1 ca `LONG_TX` 5.5 phút (0 waiter)** | Bắt TX/hidden DML + kiểm chứng trigger `reason=LONG_TX` |
| **H2** | **3 `DBMS_SCHEDULER` Batch Jobs** đụng nhau | Cạnh tranh batch job thật xuyên 2 node trên 2 bảng |
| **H3** | **Giờ yên tĩnh 100% (0 lock, 0 long-tx, 0 SYSDBA)** | Kiểm chứng **0 cảnh báo giả** + **`adump DELTA = 0`** ở chế độ Wallet |
| **H4** | `TM Enqueue` mode 3 vs mode 6 (`SP_LOCK_H3_TM_COMPAT`) | Phân biệt 2 holder tương thích vs 1 waiter xung đột |
| **H5** | Multi-Blocker 3 TX + `UL` `DBMS_LOCK` + **1 ca `LONG_TX` 5.5 phút** | Multi-Blocker `OBJ_MATCH` độc lập + `UL` + `LONG_TX` |
| **H6** | Bão lock liên tầng 3 cấp + 4 storm waiters + GES Deadlock `ORA-00060` | `FBI/FBS`, `LOCKED_ROWID`, `alert.log` deadlock |
| **H7** | Hỗn hợp cuối ngày (3 Batch Jobs + `TM` Enqueue xen kẽ) | EOD batch đụng DDL/TM |
| **H8** | Đỉnh tải cuối ngày (Storm 3 tầng + Multi-UL xen kẽ) | Độ bền cuối ngày + tổng kết cộng dồn 8 giờ |

---

## 3. Nhật ký Chi tiết Từng Giờ (H1 → H8)

### Giờ 1 — H1: OLTP Morning (TX + Multi-Table + 1 Real LONG_TX 5.5m)
- **Khung giờ:** `2026-12-14 13:55:57 +0700` → `2026-12-14 14:55:57 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_145501.log perm=600 size=8849B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 1:**
  - **rac18n1:** Load `0.49/0.36/0.33` | CPU Idle `93%` | RAM used `2200 MB` / avail `774 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.33/0.37/0.34` | CPU Idle `91%` | RAM avail `882 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11384 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4733` files (`63 MB`, **tăng `+10` files / `+0 MB`**) | `logs/` = `1200 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        444        8.1        4.2         19             3 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         11      143.9      128.3         35         28762 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         11       19.2       14.3         56           589 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         11      112.1      102.3          2         24834 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         11       54.9       24.1          0          1029 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         11      283.2      240.6         21         47966 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         11       48.6       36.8          0            28 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         11         .8         .5          4            21 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 2 — H2: Batch Job Collision (3 DBMS_SCHEDULER Jobs Cross-Node)
- **Khung giờ:** `2026-12-14 14:56:01 +0700` → `2026-12-14 15:56:01 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_155032.log perm=600 size=10643B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 2:**
  - **rac18n1:** Load `0.07/0.23/0.29` | CPU Idle `90%` | RAM used `2236 MB` / avail `824 MB` | `mon.sh` RSS `2716 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.26/0.27/0.30` | CPU Idle `94%` | RAM avail `879 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11312 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4743` files (`63 MB`, **tăng `+10` files / `+0 MB`**) | `logs/` = `1328 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        685          8        4.2         19             2 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         21      222.6      207.1         35         48473 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         21       19.8       15.1         56           572 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         21      142.3      132.5          2         30156 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         21       60.8       25.4          0          1066 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         21      349.3        303         21         58652 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         21       53.4       39.7          0            27 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         21         .5         .3          4            11 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 3 — H3: Quiet/Idle Hour (0 Locks, 0 LONG_TX — False-Positive & Wallet adump Check)
- **Khung giờ:** `2026-12-14 15:56:05 +0700` → `2026-12-14 16:56:18 +0700` | **Đợt test:** `0 (Quiet)`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+0 OK` (`0 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_155032.log perm=600 size=10643B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 3:**
  - **rac18n1:** Load `0.34/0.30/0.26` | CPU Idle `94%` | RAM used `2241 MB` / avail `844 MB` | `mon.sh` RSS `2768 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.32/0.31/0.31` | CPU Idle `92%` | RAM avail `883 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11325 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4743` files (`63 MB`, **tăng `+0` files / `+0 MB`**) | `logs/` = `1328 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 19`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        926          8        4.2         19             2 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
```

### Giờ 4 — H4: TM Enqueue Mode 3 vs Mode 6 (SP_LOCK_H3_TM_COMPAT)
- **Khung giờ:** `2026-12-14 16:56:22 +0700` → `2026-12-14 17:56:22 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_175047.log perm=600 size=8174B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 4:**
  - **rac18n1:** Load `0.19/0.22/0.25` | CPU Idle `93%` | RAM used `2265 MB` / avail `854 MB` | `mon.sh` RSS `2728 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.10/0.22/0.27` | CPU Idle `93%` | RAM avail `885 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11237 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4753` files (`63 MB`, **tăng `+10` files / `+0 MB`**) | `logs/` = `1416 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh       1166          8        4.2         19             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         31      158.4        145         35         32838 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         31       18.8       14.4         56           561 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         31      130.9      121.4          2         26377 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         31       64.7       29.5          0          1186 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         31      319.7      276.6         21         51069 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         31       57.1       40.5          0            21 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         31         .4         .3          4             7 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 5 — H5: Multi-Blocker 3 TX + UL Enqueue + 1 Real LONG_TX 5.5m
- **Khung giờ:** `2026-12-14 17:56:26 +0700` → `2026-12-14 18:56:26 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_185531.log perm=600 size=6003B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 5:**
  - **rac18n1:** Load `0.34/0.30/0.29` | CPU Idle `91%` | RAM used `2268 MB` / avail `878 MB` | `mon.sh` RSS `2688 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.43/0.33/0.32` | CPU Idle `93%` | RAM avail `875 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11242 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4781` files (`63 MB`, **tăng `+28` files / `+0 MB`**) | `logs/` = `1576 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh       1406          8        4.2         19             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         41      158.2      144.9         35         32530 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         41       18.7       14.3         56           554 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         41      143.1      132.6          2         28307 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         41       65.2       29.3          0          1166 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         41      350.9      303.8         21         54950 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         41       58.1       41.4          0            22 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         41         .3         .2          4             6 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 6 — H6: Peak Storm 3-Level Chain + 4 Waiters + GES Deadlock ORA-00060
- **Khung giờ:** `2026-12-14 18:56:30 +0700` → `2026-12-14 19:56:30 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_195101.log perm=600 size=13007B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 6:**
  - **rac18n1:** Load `0.22/0.29/0.31` | CPU Idle `90%` | RAM used `2259 MB` / avail `983 MB` | `mon.sh` RSS `2668 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.10/0.23/0.30` | CPU Idle `91%` | RAM avail `965 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11227 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4815` files (`64 MB`, **tăng `+34` files / `+1 MB`**) | `logs/` = `1740 KB`
- **GES Deadlock ghi nhận trong `alert_ORCL181.log` (tích lũy):** `12` sự kiện
- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh       1647          8        4.2         19             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         51      165.7      152.6         35         36468 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         51       18.3       13.9         56           554 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         51      132.3      122.4          2         26378 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         51       66.4       30.4          0          1229 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         51      326.1      282.1         21         51093 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         51         57       40.8          0            23 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         51         .3         .2          4             4 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 7 — H7: EOD Mixed Batch (DBMS_SCHEDULER 3-Job + TM Alternating)
- **Khung giờ:** `2026-12-14 19:56:35 +0700` → `2026-12-14 20:56:35 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_205101.log perm=600 size=8174B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 7:**
  - **rac18n1:** Load `0.49/0.41/0.35` | CPU Idle `91%` | RAM used `2262 MB` / avail `1001 MB` | `mon.sh` RSS `2744 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.15/0.20/0.24` | CPU Idle `91%` | RAM avail `987 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11166 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4825` files (`64 MB`, **tăng `+10` files / `+0 MB`**) | `logs/` = `1844 KB`

- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh       1887          8        4.2         19             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         61      165.4      152.7         35         36241 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         61       17.9       13.7         56           554 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         61      131.6      121.9          2         26519 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         61         65         30          0          1237 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         61      321.5      278.2         21         51370 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         61       56.2       40.4          0            23 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         61         .3         .2          4             4 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 8 — H8: High-Stress Finale (Storm 3-Level + Multi-UL Alternating)
- **Khung giờ:** `2026-12-14 20:56:40 +0700` → `2026-12-14 21:56:41 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Wallet `/@MON_LOCK_RO`):** `+10 OK` (`10 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL` | Mẫu mới nhất: `file=lock_20261214_215101.log perm=600 size=15369B sql_errors=0 complete=1`
- **Tải CPU / RAM / Disk OS cuối giờ 8:**
  - **rac18n1:** Load `0.06/0.22/0.29` | CPU Idle `90%` | RAM used `2271 MB` / avail `1003 MB` | `mon.sh` RSS `2720 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.13/0.21/0.25` | CPU Idle `95%` | RAM avail `974 MB`
  - **Host:** Disk `/` trống `41 GB` | RAM avail `11353 MB`
  - **ASM:** `+DATA` free `20476 MB` | `+FRA` free `10236 MB`
  - **Audit `adump` & Logs:** `adump` = `4857` files (`64 MB`, **tăng `+32` files / `+0 MB`**) | `logs/` = `2004 KB`
- **GES Deadlock ghi nhận trong `alert_ORCL181.log` (tích lũy):** `13` sự kiện
- **Hiệu năng 8 câu SQL bản V2 trong `GV$SQL` (Tổng `DISK_READS = 137`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh       2127          8        4.2         19             1 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 45k1umgaw2h3a         71      167.5      154.9         35         37313 SELECT /* LOCKMON_1 */ s.inst_id, s.con_id, s.si
         1 dfbv16ky34dzn         71       17.9       13.7         56           554 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 fk96cay4nh4qm         71      130.6      121.3          2         26620 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 4ckc1qap45qvm         71       65.5       30.2          0          1246 SELECT /* LOCKMON_4 */ inst_id, con_id, sid, use
         1 4knhs3tuqbsgt         71      320.6      277.4         21         51581 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         71       55.8       40.4          0            23 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         71         .3         .2          4             3 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

---

## 4. Bảng Tổng Kết Từng Giờ Bản V2 + Wallet (H1 → H8)
| Giờ | Kịch bản | Đợt test | Bắt log (`crontab`) | `WARN` | `PFAIL` | `probe` Avg / CPU | `diag` DB CPU | `DISK_READS` | `adump` tăng* | `rac18n1` Load / Idle | `rac18n1` RAM Avail |
|---|---|---|---|---:|---:|---:|---:|---:|---|---|---|
| **H1** | H1: OLTP Morning (TX + Multi-Table + 1 Real LONG_TX 5.5m) | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 8.1 ms / 4.2 ms | 546.9 ms | **137** | +10 (+0 MB) | 0.49/0.36/0.33 (idle 93%) | 774 MB avail |
| **H2** | H2: Batch Job Collision (3 DBMS_SCHEDULER Jobs Cross-Node) | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 723.1 ms | **137** | +10 (+0 MB) | 0.07/0.23/0.29 (idle 90%) | 824 MB avail |
| **H3** | H3: Quiet/Idle Hour (0 Locks, 0 LONG_TX — False-Positive & Wallet adump Check) | 0 (Quiet) | 0 OK (0L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 0 ms | **19** | +0 (+0 MB) | 0.34/0.30/0.26 (idle 94%) | 844 MB avail |
| **H4** | H4: TM Enqueue Mode 3 vs Mode 6 (SP_LOCK_H3_TM_COMPAT) | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 627.7 ms | **137** | +10 (+0 MB) | 0.19/0.22/0.25 (idle 93%) | 854 MB avail |
| **H5** | H5: Multi-Blocker 3 TX + UL Enqueue + 1 Real LONG_TX 5.5m | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 666.5 ms | **137** | +28 (+0 MB) | 0.34/0.30/0.29 (idle 91%) | 878 MB avail |
| **H6** | H6: Peak Storm 3-Level Chain + 4 Waiters + GES Deadlock ORA-00060 | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 642.5 ms | **137** | +34 (+1 MB) | 0.22/0.29/0.31 (idle 90%) | 983 MB avail |
| **H7** | H7: EOD Mixed Batch (DBMS_SCHEDULER 3-Job + TM Alternating) | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 637.1 ms | **137** | +10 (+0 MB) | 0.49/0.41/0.35 (idle 91%) | 1001 MB avail |
| **H8** | H8: High-Stress Finale (Storm 3-Level + Multi-UL Alternating) | 10/10 | 10 OK (10L/0T) / 0F | 0 | 0 | 8 ms / 4.2 ms | 638.1 ms | **137** | +32 (+0 MB) | 0.06/0.22/0.29 (idle 90%) | 1003 MB avail |
*\*Lưu ý cột `adump`: bản thân `mon.sh` kết nối qua **Oracle Wallet (`/@MON_LOCK_RO`) tạo `+0` file `adump`** (được chứng minh trực tiếp ở **Giờ H3 yên tĩnh** khi không có workload SYSDBA giả lập!). Các file `adump` nhỏ ở các giờ khác là do chính script bắn tải giả lập trên lab kết nối `/ as sysdba`.*

---

## 5. Bảng Tích Lũy Cộng Dồn & Biểu Đồ Xu Hướng Bản V2 (H0 → H8)
| Mốc | Lượt `probe` tích lũy | Bắt log `OK` cộng dồn | `adump` tổng cộng dồn | `logs/` tổng | `probe` CPU/lần | `diag` CPU/lần | `DISK_READS` | `rac18n1` RAM Avail |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **H0** | 0 | +0 | +0 (+0 MB) | 1088 KB | — | — | **0** | 735 MB |
| **H1** | 240 | +10 | +10 (+0 MB) | 1200 KB | 4.2 ms | 546.9 ms | **137** | 774 MB |
| **H2** | 481 | +20 | +20 (+0 MB) | 1328 KB | 4.2 ms | 723.1 ms | **137** | 824 MB |
| **H3** | 722 | +20 | +20 (+0 MB) | 1328 KB | 4.2 ms | 0 ms | **19** | 844 MB |
| **H4** | 962 | +30 | +30 (+0 MB) | 1416 KB | 4.2 ms | 627.7 ms | **137** | 854 MB |
| **H5** | 1202 | +40 | +58 (+0 MB) | 1576 KB | 4.2 ms | 666.5 ms | **137** | 878 MB |
| **H6** | 1443 | +50 | +92 (+1 MB) | 1740 KB | 4.2 ms | 642.5 ms | **137** | 983 MB |
| **H7** | 1683 | +60 | +102 (+1 MB) | 1844 KB | 4.2 ms | 637.1 ms | **137** | 1001 MB |
| **H8** | 1923 | +70 | +134 (+1 MB) | 2004 KB | 4.2 ms | 638.1 ms | **137** | 1003 MB |

### Biểu đồ 1: Lượt bắt log `OK` cộng dồn & `adump` qua 8 giờ (Chú ý đoạn H3 yên tĩnh: `adump` đi ngang `+0` nhờ Wallet!)
```mermaid
xychart-beta
    title "V2 + Wallet 8h Soak: Cong don Lock/LONG_TX OK & adump (H0 -> H8)"
    x-axis ["H0", "H1", "H2", "H3(Quiet)", "H4", "H5", "H6", "H7", "H8"]
    y-axis "So luong" 0 --> 300
    line "adump (+, tu workload)" [0, 10, 20, 20, 30, 58, 92, 102, 134]
    bar "Capture OK (+)" [0, 10, 20, 20, 30, 40, 50, 60, 70]
```

### Biểu đồ 2: DB CPU trung bình `diag.sql` V2 (ms) & `rac18n1` RAM Available (MB) qua 8 giờ
```mermaid
xychart-beta
    title "V2 + Wallet 8h Soak: DB CPU diag.sql (ms) & rac18n1 RAM Avail (MB)"
    x-axis ["H1", "H2(Jobs)", "H3(Quiet)", "H4(TM)", "H5(UL+LTX)", "H6(Storm)", "H7(Mix)", "H8(Peak)"]
    y-axis "ms / MB" 0 --> 1200
    line "RAM Avail (MB)" [774, 824, 844, 854, 878, 983, 1001, 1003]
    bar "diag DB CPU (ms)" [546.9, 723.1, 0, 627.7, 666.5, 642.5, 637.1, 638.1]
```

---

## 6. Kết Luận Đánh Giá Bản V2 + Wallet Read-Only (8 Giờ Liên Tục)
- **Thời gian thực hiện:** `2026-12-14 13:55:56 +0700` → `2026-12-14 21:56:47 +0700` (HOÀN TẤT ĐỦ 8/8 GIỜ)
- **Tổng lượt bắt log qua `crontab` (Wallet `/@MON_LOCK_RO`):** **`+70 OK`** (`68 LOCK`, `2 LONG_TX`) | **`+0 WARN_PARTIAL`** | **`+0 FAIL`** | **`+0 PROBE_FAIL`**
- **Kiểm chứng Giờ yên tĩnh H3 (60 phút, 0 lock, 0 SYSDBA):**
  - Capture: `0 OK (0L/0T) / 0F` → xác nhận **0 cảnh báo giả (`0 false positive`)**.
  - `adump` tăng trong giờ H3: `+0 (+0 MB)` → **chứng minh trực tiếp chế độ Oracle Wallet Read-Only không phát sinh rác `adump` khi quét 240 lượt/giờ!**
- **Tài nguyên cuối bài test:**
  - **ASM `+DATA` / `+FRA`:** `20476 MB` / `10236 MB` (ổn định).
  - **Thư mục `logs/`:** `2004 KB`.
  - **Host `/` & RAM:** `41 GB` trống / `11355 MB` RAM avail.
- **Trạng thái sau kiểm thử:** Đã tự động comment `#` tắt `crontab` trên `rac18n1`; số lock tồn đọng `gv$lock (request > 0)` = **`0`**.
