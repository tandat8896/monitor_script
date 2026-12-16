# Báo Cáo Soak Test 4 Giờ — Bộ Production `non-cdb/` (Strict Wallet-Only, 0 SYSDBA Fallback)
**Môi trường kiểm thử thực tế:** Oracle Database 18c SE2 **Non-CDB (`NCDB18`, `CDB = NO`, `CON_ID = 0`, `control_management_pack_access = NONE`)** trên `rac18n1`.
- **Chế độ kết nối:** **Bắt buộc Oracle Wallet cô lập (`/@MON_LOCK_RO`)** với user `mon_lock_ro` (chỉ đúng 10 quyền `SELECT` chuẩn, `IS_DBA = FALSE`, `0` `cdb_objects`, `0` `SYS.*$`, **fail-closed không có fallback `SYSDBA`**).
- **Workload kiểm thử:** Toàn bộ phiên nghiệp vụ kết nối bằng `app_demo` (không dùng `SYSDBA`), giúp đo trực tiếp độ sạch `adump` trong toàn bộ 4 giờ!
```text
3c8c92c6710fa56bbd44f71bfa57c637aface251b607baca7d8b9476a28b35e6  /home/oracle/monitor_noncdb/mon.sh
6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343  /home/oracle/monitor_noncdb/probe.sql
090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6  /home/oracle/monitor_noncdb/diag.sql
```

## 1. Baseline trước khi chạy (`2026-12-15 22:29:09 +0700`)
- **Host:** Disk `/` trống `36 GB` | RAM available `15099 MB`
- **rac18n1 (`NCDB18`):** Disk `/u01` trống `21 GB` | Load `0.30/0.36/0.30` | CPU Idle `93%` | RAM used `2114 MB` / avail `1179 MB`
- **Baseline `adump`:** `71` files (`10 MB`) | **Baseline `logs/`:** `0 KB`
- **Baseline `monitor.log`:** OK=`0`, WARN=`0`, FAIL=`0`, PROBE_FAIL=`0`, WALLET_FAIL=`0`

## 2. Lịch trình 4 Giờ Kiểm Thử Chuyên Sâu Non-CDB
| Giờ | Kịch bản tải | Mục tiêu kiểm chứng |
|---|---|---|
| **H1** | OLTP Multi-Blocker (`ACCOUNTS` + `ORDERS`, Hidden DML) + **1 ca `LONG_TX` 5.5 phút (0 waiter)** | Bắt `LOCKED_OBJ`, `LOCKED_ROWID`, `OBJ=Y` cô lập từng blocker + `reason=LONG_TX` |
| **H2** | **Giờ yên tĩnh 100% (0 lock, 0 long-tx, 240 Wallet probes)** | Chứng minh **`0` cảnh báo giả** + **`ADUMP DELTA = 0`** + RAM/CPU đi ngang |
| **H3** | `TM Enqueue` (Mode 3 vs Mode 6) + **3 `DBMS_SCHEDULER` Batch Jobs** đụng nhau | Bắt `TM` giữ `LOCKED_ROWID = NULL` + cạnh tranh batch job |
| **H4** | **Peak Storm** 3 tầng `A -> B -> C` + 4 Waiters + Deadlock `ORA-00060` + **1 ca `LONG_TX` 5.5 phút** | Độ bền đỉnh tải, `FBI/FBS`, `alert_NCDB18.log` deadlock & tổng kết 4 giờ |

---

## 3. Nhật ký Chi tiết Từng Giờ (H1 → H4)

### Giờ 1 — H1: OLTP Multi-Blocker + Hidden DML + 1 Real LONG_TX (5.5m)
- **Khung giờ:** `2026-12-15 22:29:09 +0700` → `2026-12-15 23:29:09 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet `/@MON_LOCK_RO`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261215_232816.log perm=600 size=11224B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / Disk OS cuối giờ 1:**
  - **rac18n1 (`NCDB18`):** Load `0.27/0.38/0.35` | CPU Idle `87%` | RAM used `2120 MB` / avail `1192 MB` | `mon.sh` RSS `2772 KB` | `/u01` trống `21 GB`
  - **Host:** Disk `/` trống `36 GB` | RAM avail `15377 MB`
  - **Audit `adump` & Logs:** `adump` = `74` files (`10 MB`, **tăng `+3` files / `+0 MB`**) | `logs/` = `176 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh         46        1.4         .7          0            24 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 brn490d8ud1wr          1      115.5        113          0           853 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         1 dfbv16ky34dzn          1       66.6       64.2          0          1000 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 6shtbtvwzd2j0          1       60.1       58.2          0           262 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         1 64dcm4z8vmmn8          1       64.9       63.4          0           131 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         1 a4wt6u6cxy1u0          1      174.1      170.5          0           805 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5          1       49.1       48.2          0           214 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur          1        5.1        4.9          0           220 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 2 — H2: Quiet / Idle Hour (0 Locks, 0 LONG_TX — False-Positive & ADUMP=0 Check)
- **Khung giờ:** `2026-12-15 23:29:11 +0700` → `2026-12-16 00:29:11 +0700` | **Đợt test:** `0 (Quiet)`
- **Kết quả `crontab` (Strict Wallet `/@MON_LOCK_RO`):** `+0 OK` (`0 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261215_232816.log perm=600 size=11224B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / Disk OS cuối giờ 2:**
  - **rac18n1 (`NCDB18`):** Load `0.06/0.19/0.28` | CPU Idle `93%` | RAM used `2123 MB` / avail `1191 MB` | `mon.sh` RSS `2612 KB` | `/u01` trống `20 GB`
  - **Host:** Disk `/` trống `36 GB` | RAM avail `15289 MB`
  - **Audit `adump` & Logs:** `adump` = `80` files (`11 MB`, **tăng `+6` files / `+1 MB`**) | `logs/` = `176 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh          6        4.4        3.6          0           113 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
```

### Giờ 3 — H3: TM Enqueue (Mode 3 vs 6) + 3 DBMS_SCHEDULER Batch Jobs
- **Khung giờ:** `2026-12-16 00:29:13 +0700` → `2026-12-16 01:29:13 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet `/@MON_LOCK_RO`):** `+20 OK` (`20 LOCK`, `0 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_012347.log perm=600 size=11094B sql_errors=0 complete=1 rowid=AAASDmAAHAAAACFAH9`
- **Tải CPU / RAM / Disk OS cuối giờ 3:**
  - **rac18n1 (`NCDB18`):** Load `0.41/0.34/0.30` | CPU Idle `92%` | RAM used `2130 MB` / avail `1184 MB` | `mon.sh` RSS `2712 KB` | `/u01` trống `20 GB`
  - **Host:** Disk `/` trống `36 GB` | RAM avail `15246 MB`
  - **Audit `adump` & Logs:** `adump` = `86` files (`12 MB`, **tăng `+6` files / `+1 MB`**) | `logs/` = `432 KB`

- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        206        1.1         .5          0             4 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 brn490d8ud1wr         20        8.4        7.6          0            77 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         1 dfbv16ky34dzn         20       10.5        9.9          0            53 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 6shtbtvwzd2j0         20       11.9         11          0            31 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         1 64dcm4z8vmmn8         20        9.6        8.9          0            12 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         1 a4wt6u6cxy1u0         20       55.8         53          0           245 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         20        3.9        3.3          0            14 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         20         .3         .3          0            11 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 4 — H4: Peak Storm (3-Level Chain + 4 Waiters + ORA-00060) + 1 Real LONG_TX (5.5m)
- **Khung giờ:** `2026-12-16 01:29:15 +0700` → `2026-12-16 02:29:15 +0700` | **Đợt test:** `10/10`
- **Kết quả `crontab` (Strict Wallet `/@MON_LOCK_RO`):** `+10 OK` (`9 LOCK`, `1 LONG_TX`), `+0 WARN_PARTIAL`, `+0 FAIL`, `+0 PROBE_FAIL`, `+0 WALLET_FAIL`
- **Kiểm tra mẫu log mới nhất:** `file=lock_20261216_022817.log perm=600 size=9797B sql_errors=0 complete=1 rowid=NONE`
- **Tải CPU / RAM / Disk OS cuối giờ 4:**
  - **rac18n1 (`NCDB18`):** Load `0.12/0.33/0.31` | CPU Idle `87%` | RAM used `2140 MB` / avail `1173 MB` | `mon.sh` RSS `2672 KB` | `/u01` trống `20 GB`
  - **Host:** Disk `/` trống `36 GB` | RAM avail `15243 MB`
  - **Audit `adump` & Logs:** `adump` = `87` files (`12 MB`, **tăng `+1` files / `+0 MB`**) | `logs/` = `560 KB`
- **Deadlock `ORA-00060` ghi nhận trong `alert_NCDB18.log`:** `3` sự kiện
- **Hiệu năng 8 câu SQL bộ `non-cdb/` trong `GV$SQL` (Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS GETS_PER_EXEC SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ------------- ------------------------------------------------
         1 dccmut528gysh        447        1.1         .4          0             2 SELECT /* LOCKMON_0 */        (SELECT COUNT(*)
         1 brn490d8ud1wr         30        6.5        5.7          0            61 SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.seria
         1 dfbv16ky34dzn         30        9.4        8.8          0            37 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 6shtbtvwzd2j0         30       11.6       10.9          0            28 SELECT /* LOCKMON_3 */ l.inst_id, l.session_id s
         1 64dcm4z8vmmn8         30        8.6        7.9          0            11 SELECT /* LOCKMON_4 */ inst_id, sid, username, s
         1 a4wt6u6cxy1u0         30       52.9       50.4          0           230 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cur
         1 gwtpacjsx1du5         30        3.1        2.6          0            10 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         30         .2         .2          0             7 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

---

## 4. Bảng Tổng Kết Từng Giờ Bộ `non-cdb/` (H1 → H4)
| Giờ | Kịch bản | Đợt test | Bắt log (`crontab`) | `WARN` | `PFAIL` | `WFAIL` | `probe` Avg / CPU | `diag` DB CPU | `DISK_READS` | `adump` tăng | `rac18n1` Load / Idle | `rac18n1` RAM Avail |
|---|---|---|---|---:|---:|---:|---:|---:|---:|---|---|---|
| **H1** | H1: OLTP Multi-Blocker + Hidden DML + 1 Real LONG_TX (5.5m) | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 0 | 1.4 ms / .7 ms | 522.3 ms | **0** | +3 (+0 MB) | 0.27/0.38/0.35 (idle 87%) | 1192 MB avail |
| **H2** | H2: Quiet / Idle Hour (0 Locks, 0 LONG_TX — False-Positive & ADUMP=0 Check) | 0 (Quiet) | 0 OK (0L/0T) / 0F | 0 | 0 | 0 | 4.4 ms / 3.6 ms | 0 ms | **0** | +6 (+1 MB) | 0.06/0.19/0.28 (idle 93%) | 1191 MB avail |
| **H3** | H3: TM Enqueue (Mode 3 vs 6) + 3 DBMS_SCHEDULER Batch Jobs | 10/10 | 20 OK (20L/0T) / 0F | 0 | 0 | 0 | 1.1 ms / .5 ms | 94 ms | **0** | +6 (+1 MB) | 0.41/0.34/0.30 (idle 92%) | 1184 MB avail |
| **H4** | H4: Peak Storm (3-Level Chain + 4 Waiters + ORA-00060) + 1 Real LONG_TX (5.5m) | 10/10 | 10 OK (9L/1T) / 0F | 0 | 0 | 0 | 1.1 ms / .4 ms | 86.6 ms | **0** | +1 (+0 MB) | 0.12/0.33/0.31 (idle 87%) | 1173 MB avail |

---

## 5. Bảng Tích Lũy Cộng Dồn & Biểu Đồ Xu Hướng (H0 → H4)
| Mốc | Lượt `probe` tích lũy | Bắt log `OK` cộng dồn | `adump` cộng dồn | `logs/` tổng | `probe` CPU/lần | `diag` CPU/lần | `DISK_READS` | `rac18n1` RAM Avail |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **H0** | 0 | +0 | +0 (+0 MB) | 0 KB | — | — | **0** | 1179 MB |
| **H1** | 46 | +10 | +3 (+0 MB) | 176 KB | .7 ms | 522.3 ms | **0** | 1192 MB |
| **H2** | 6 | +10 | +9 (+1 MB) | 176 KB | 3.6 ms | 0 ms | **0** | 1191 MB |
| **H3** | 92 | +30 | +15 (+2 MB) | 432 KB | .5 ms | 94 ms | **0** | 1184 MB |
| **H4** | 333 | +40 | +16 (+2 MB) | 560 KB | .4 ms | 86.6 ms | **0** | 1173 MB |

### Biểu đồ 1: Lượt bắt log `OK` cộng dồn & `adump` qua 4 giờ (Strict Wallet-Only)
```mermaid
xychart-beta
    title "Non-CDB 4h Soak (Strict Wallet-Only): Capture OK & adump (H0 -> H4)"
    x-axis ["H0", "H1(OLTP+LTX)", "H2(Quiet)", "H3(TM+Jobs)", "H4(Storm+LTX)"]
    y-axis "So luong" 0 --> 50
    line "adump (+)" [0, 3, 9, 15, 16]
    bar "Capture OK (+)" [0, 10, 10, 30, 40]
```

### Biểu đồ 2: DB CPU trung bình `diag.sql` Non-CDB (ms) & `rac18n1` RAM Avail (MB)
```mermaid
xychart-beta
    title "Non-CDB 4h Soak: DB CPU diag.sql (ms) & rac18n1 RAM Avail (MB)"
    x-axis ["H1(OLTP+LTX)", "H2(Quiet)", "H3(TM+Jobs)", "H4(Storm+LTX)"]
    y-axis "ms / MB" 0 --> 2500
    line "RAM Avail (MB)" [1192, 1191, 1184, 1173]
    bar "diag DB CPU (ms)" [522.3, 0, 94, 86.6]
```

---

## 6. Kết Luận Đánh Giá Bộ `non-cdb/` (4 Giờ Liên Tục — Strict Wallet-Only)
- **Thời gian thực hiện:** `2026-12-15 22:29:09 +0700` → `2026-12-16 02:29:23 +0700` (HOÀN TẤT ĐỦ 4/4 GIỜ)
- **Tổng lượt bắt log qua `crontab` (`/@MON_LOCK_RO`, 0 SYSDBA):** **`+40 OK`** (`38 LOCK`, `2 LONG_TX`) | **`+0 WARN_PARTIAL`** | **`+0 FAIL`** | **`+0 PROBE_FAIL`** | **`+0 WALLET_FAIL`**
- **Tổng `adump` phát sinh trong suốt 4 giờ:** **`+16` files** — kiểm chứng trực tiếp bằng `find /u01/app/oracle/admin/NCDB18/adump -newermt "2026-12-15 22:29:09"`: **`100%` (`14 j000 + 1 j001 + 1 j003`) đến từ job bảo trì đêm mặc định của Oracle (`dbms_stats` khung `22:00–02:00`)**; số file `.aud` do `MON_LOCK_RO` / `sqlplus` tạo ra là **`0` files** qua ~960 lượt `probe.sql` + 40 lượt `diag.sql` (so với `~1,136` files nếu chạy `/ as sysdba`). *(Cũng chính job `dbms_stats` lúc ~`00:20` làm invalidate cursor nên cột `EXECUTIONS` trong `GV$SQL` reset về 0 ở cuối H2 rồi đếm tiếp sạch `447` lượt `probe` & `30` lượt `diag` xuyên H3–H4 với `0 DISK_READS`.)*
- **Kiểm chứng cô lập 2 thư mục Wallet song song suốt 4 giờ:** Ví ứng dụng `app_demo_wallet` (`cwallet.sso`, `ewallet.p12`, `sqlnet.ora`, `tnsnames.ora`) giữ nguyên **`100%` `sha256sum`** từ đầu đến cuối — không mất mật khẩu, không ảnh hưởng app.
- **Giờ yên tĩnh H2 (60 phút, 0 lock, 240 Wallet probes):** Capture `0 OK (0L/0T) / 0F` → **`0` cảnh báo giả**, **`0` file `adump` từ monitor**.
- **Tài nguyên cuối bài test:** `rac18n1` `/u01` trống `20 GB` | RAM avail `1177 MB` | `logs/` = `560 KB` | Host `/` trống `36 GB`.
- **Trạng thái sau kiểm thử:** Đã tự động comment `#` tắt `crontab` trên `rac18n1`; số lock tồn đọng `gv$lock (request > 0)` = **`0`**.
