# Báo Cáo Soak Test 5 Giờ — 5 Kịch Bản Stored Procedure Tăng Dần
**Bộ script được test (đóng băng 160 dòng — Bản Chốt Cuối, 0 SIGKILL):** `mon.sh` (39 dòng) + `probe.sql` (13 dòng) + `diag.sql` (108 dòng) — chạy trực tiếp qua `crontab` của user `oracle` trên `rac18n1` (tần suất 15 giây/lần).

## 1. Thông tin Môi trường & Baseline trước khi chạy (`2026-12-13 21:52:06 +0700`)
- **Cluster:** Oracle 18c SE2 RAC 2-node (`rac18n1` / `ORCL181`, `rac18n2` / `ORCL182`, `PDB1`)
- **Host:** Disk `/` trống `42 GB` | RAM available `7658 MB`
- **rac18n1:** Disk `/u01` trống `23 GB` | Load `0.75/0.45/0.42` | CPU Idle `81%` | RAM used `2252 MB` / avail `886 MB`
- **rac18n2:** Load `0.57/0.37/0.39` | CPU Idle `91%` | RAM avail `961 MB`
- **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
- **Baseline `adump`:** `2887` files (`54 MB`) | **Baseline `monitor.log`:** OK=`9`, FAIL=`0`

## 2. Thiết kế 5 Kịch bản Stored Procedure Tăng Dần (1 giờ / kịch bản, 12 đợt lock / giờ)
| Giờ | Stored Procedure (`MOCK_LOCK.*`) | Mức độ & Mô tả tải |
|---|---|---|
| **H1** | `SP_LOCK_H1_TX_ROW` | **Nhẹ:** TX row lock 1 bảng cross-node (1 blocker vs 1 waiter) |
| **H2** | `SP_LOCK_H2_MULTI_TBL` | **Trung bình:** Lock 2 bảng (`accounts` + `orders`) + chạy thêm `SELECT` che khuất DML để test `[6]` & `[7]` |
| **H3** | `SP_LOCK_H3_TM_COMPAT` | **Khá:** TM Table Enqueue — 2 holder tương thích `LMODE=3` trên 2 node chặn `LOCK TABLE EXCLUSIVE REQUEST=6` |
| **H4** | `SP_LOCK_H4_MULTI_UL` | **Nặng:** Multi-Blocker đồng thời — Chain 1 TX (1 blocker vs 3 waiters) + Chain 2 `UL` (`DBMS_LOCK`) cross-node |
| **H5** | `SP_LOCK_H5_STORM_DL` | **Đỉnh (Storm + Deadlock):** Chuỗi 3 tầng `A -> B -> C` cross-node + 4 storm waiters + xen kẽ GES Deadlock thật (`ORA-00060`) mỗi đợt thứ 3 |

---

## 3. Nhật ký Chi tiết Từng Giờ (H1 → H5)

### Giờ 1 — H1: SP_LOCK_H1_TX_ROW (TX Row Lock 1-1)
- **Khung giờ:** `2026-12-13 21:52:06 +0700` → `2026-12-13 22:52:06 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+13 OK`, `+0 FAIL` | Mẫu mới nhất: `file=lock_20261213_224731.log perm=600 size=5005B sql_errors=0`
- **Tải CPU / RAM / Disk OS cuối giờ 1:**
  - **rac18n1:** Load `0.22/0.31/0.31` | CPU Idle `90%` | RAM used `2254 MB` / avail `900 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.63/0.43/0.37` | CPU Idle `86%` | RAM avail `960 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `8139 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `3159` files (`55 MB`, **tăng `+272` files / `+1 MB` trong giờ 1**) | `logs/` = `244 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 1 — Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS BUFFER_GETS SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ----------- ------------------------------------------------
         1 573z4kb6wpkx3          3        8.9        6.1          0          58 SELECT /* LOCKMONV2_0 */ COUNT(*) FROM gv$sessio
         1 26vjf2qym0s9m          3       31.8       21.6          0         770 SELECT /* LOCKMONV2_1 */ inst_id, con_id, sid, s
         1 01w703pfhffnf          3       35.2       30.2          0        1718 SELECT /* LOCKMONV2_2 */ inst_id, sid, block, ty
         1 7dxaysdchvyy4          3         45       26.6          0        1099 SELECT /* LOCKMONV2_3 */ l.inst_id, l.con_id, l.
         1 2n3u39d0dvyqk          3       45.8         26          0        1125 SELECT /* LOCKMONV2_4 */ s.inst_id, s.sid, s.use
         1 1d0m3nr9gsvqu          3       31.4       25.3          0         154 SELECT /* LOCKMONV2_5 */ inst_id, sid, sql_id, s
         1 79j66ndrszqrs          3      103.8       87.3          0        2232 SELECT /* LOCKMONV2_6 */ s.inst_id, s.sid, q.sql
         1 dnbgujursgcyp          3         .9         .7          0          24 SELECT /* LOCKMONV2_7 */ chain_id, chain_is_cycl
         1 gjspu7ghuf0jt        243        6.6        3.3          0        3898 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 5vjvvv2g6h8mz        163        7.3        3.4          0        2618 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 50dwxtj1bzfnp         14       22.3         14          0        3330 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 1vwh3ptrxp89p         15       15.6        8.5          0        1422 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 a126vqwqvyy6v         17         .4         .3          0         136 SELECT /* LOCKMON_2 */ chain_id, chain_is_cycle
         1 dfbv16ky34dzn         14       19.9       15.6          0        7882 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 ayc6k95y2zqg8         22         24       14.5          0       11920 SELECT /* LOCKMON_3 */ inst_id, sid, block, type
         1 7161vwnx9zuuh         14       43.1         33          0       16461 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 1d2aas2j2600j         15         49       34.5          0       16859 SELECT /* LOCKMON_4 */ l.inst_id, l.con_id, l.se
         1 3tc7gqg7hyq8n         14       30.3       23.2          0       13971 SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.usern
         1 0sgvc0pw14par         14       22.3       18.3          0         666 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql
         1 8ztu7zzrcd0sg         17       39.2       23.8          0       15846 SELECT /* LOCKMON_5 */ s.inst_id, s.sid, s.usern
         1 d92h06ukuavqp         12       23.9       17.8          0         554 SELECT /* LOCKMON_6 */ inst_id, sid, sql_id, sql
         1 18u81qx19g1sy         14       78.8       64.2          0        9936 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         14         .4         .4          0         112 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
         1 0418pmhnjarz1         17       78.9       59.2          0       11484 SELECT /* LOCKMON_7 */ s.inst_id, s.sid, q.sql_i
24 rows selected.
```

### Giờ 2 — H2: SP_LOCK_H2_MULTI_TBL (Multi-Table + Hidden DML)
- **Khung giờ:** `2026-12-13 22:52:10 +0700` → `2026-12-13 23:52:10 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+12 OK`, `+0 FAIL` | Mẫu mới nhất: `file=lock_20261213_234731.log perm=600 size=5508B sql_errors=0`
- **Tải CPU / RAM / Disk OS cuối giờ 2:**
  - **rac18n1:** Load `0.54/0.45/0.39` | CPU Idle `93%` | RAM used `2264 MB` / avail `906 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.35/0.31/0.32` | CPU Idle `88%` | RAM avail `958 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `8316 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `3430` files (`57 MB`, **tăng `+271` files / `+2 MB` trong giờ 2**) | `logs/` = `344 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 2 — Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS BUFFER_GETS SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ----------- ------------------------------------------------
         1 gjspu7ghuf0jt        483        6.6        3.3          0        7738 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 50dwxtj1bzfnp         26       22.2       13.7          0        6210 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 dfbv16ky34dzn         26         19       14.6          0       14818 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 7161vwnx9zuuh         26       41.6       31.7          0       30921 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 3tc7gqg7hyq8n         26       28.9       21.8          0       26487 SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.usern
         1 0sgvc0pw14par         26       22.7       18.7          0        1242 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql
         1 18u81qx19g1sy         26       79.4       65.7          0       18576 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         26         .3         .3          0         208 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 3 — H3: SP_LOCK_H3_TM_COMPAT (TM Enqueue Mode 3 vs 6)
- **Khung giờ:** `2026-12-13 23:52:14 +0700` → `2026-12-14 00:52:46 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+14 OK`, `+0 FAIL` | Mẫu mới nhất: `file=lock_20261214_004816.log perm=600 size=5251B sql_errors=0`
- **Tải CPU / RAM / Disk OS cuối giờ 3:**
  - **rac18n1:** Load `0.33/0.30/0.31` | CPU Idle `92%` | RAM used `2386 MB` / avail `807 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.50/0.35/0.31` | CPU Idle `92%` | RAM avail `958 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `7975 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `3714` files (`58 MB`, **tăng `+284` files / `+1 MB` trong giờ 3**) | `logs/` = `456 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 3 — Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS BUFFER_GETS SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ----------- ------------------------------------------------
         1 gjspu7ghuf0jt        726        6.6        3.3          0       11626 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 50dwxtj1bzfnp         40       22.2       13.6          0        9570 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 dfbv16ky34dzn         40       18.7       14.4          0       22910 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 7161vwnx9zuuh         40       48.2       35.4          0       53418 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 3tc7gqg7hyq8n         40       34.2       25.7          0       46941 SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.usern
         1 0sgvc0pw14par         40       23.1       18.9          0        1914 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql
         1 18u81qx19g1sy         40       79.9       66.2          0       28656 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         40         .3         .3          0         320 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 4 — H4: SP_LOCK_H4_MULTI_UL (Multi-Blocker 3 TX + UL)
- **Khung giờ:** `2026-12-14 00:52:50 +0700` → `2026-12-14 01:52:50 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+12 OK`, `+0 FAIL` | Mẫu mới nhất: `file=lock_20261214_014817.log perm=600 size=10658B sql_errors=0`
- **Tải CPU / RAM / Disk OS cuối giờ 4:**
  - **rac18n1:** Load `0.23/0.25/0.27` | CPU Idle `89%` | RAM used `2393 MB` / avail `828 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.40/0.30/0.32` | CPU Idle `88%` | RAM avail `960 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `7913 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `4009` files (`59 MB`, **tăng `+295` files / `+1 MB` trong giờ 4**) | `logs/` = `600 KB`

- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 4 — Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS BUFFER_GETS SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ----------- ------------------------------------------------
         1 gjspu7ghuf0jt        966        6.7        3.2          0       15466 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 50dwxtj1bzfnp         52       22.3       13.5          0       12450 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 dfbv16ky34dzn         52       18.8       14.5          0       29846 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 7161vwnx9zuuh         52       54.5       40.9          0       77526 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 3tc7gqg7hyq8n         52       32.9       24.8          0       59457 SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.usern
         1 0sgvc0pw14par         52       23.5       19.4          0        2490 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql
         1 18u81qx19g1sy         52         81       67.2          0       37296 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         52         .3         .3          0         416 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

### Giờ 5 — H5: SP_LOCK_H5_STORM_DL (3-Level Chain + 4 Storm + Deadlock)
- **Khung giờ:** `2026-12-14 01:52:54 +0700` → `2026-12-14 02:52:54 +0700` | **Đợt lock đã chạy:** `12/12`
- **Kết quả bắt log qua `crontab`:** `+12 OK`, `+0 FAIL` | Mẫu mới nhất: `file=lock_20261214_024816.log perm=600 size=9650B sql_errors=0`
- **Tải CPU / RAM / Disk OS cuối giờ 5:**
  - **rac18n1:** Load `0.31/0.36/0.39` | CPU Idle `90%` | RAM used `2403 MB` / avail `845 MB` | `mon.sh` RSS `0 KB` | `/u01` trống `23 GB`
  - **rac18n2:** Load `0.47/0.41/0.41` | CPU Idle `91%` | RAM avail `958 MB`
  - **Host:** Disk `/` trống `42 GB` | RAM avail `7942 MB`
  - **ASM:** `+DATA` free `15100 MB` | `+FRA` free `8844 MB`
  - **Audit `adump` & Logs:** `adump` = `4308` files (`61 MB`, **tăng `+299` files / `+2 MB` trong giờ 5**) | `logs/` = `748 KB`
- **GES Deadlock ghi nhận trong `alert_ORCL181.log` (tích lũy):** `11` sự kiện
- **Hiệu năng 8 câu SQL monitor trong `GV$SQL` (cửa sổ giờ 5 — Tổng `DISK_READS = 0`):**
```text
   INST_ID SQL_ID        EXECUTIONS     AVG_MS     CPU_MS DISK_READS BUFFER_GETS SQL_TXT
---------- ------------- ---------- ---------- ---------- ---------- ----------- ------------------------------------------------
         1 gjspu7ghuf0jt       1206        6.7        3.2          0       19306 SELECT /* LOCKMON_0 */ COUNT(*) FROM gv$session
         1 50dwxtj1bzfnp         64       22.3       13.4          0       15330 SELECT /* LOCKMON_1 */ inst_id, con_id, sid, ser
         1 dfbv16ky34dzn         64       18.9       14.5          0       36782 SELECT /* LOCKMON_2 */ inst_id, sid, block, type
         1 7161vwnx9zuuh         64       64.1         49          0      111282 SELECT /* LOCKMON_3 */ l.inst_id, l.con_id, l.se
         1 3tc7gqg7hyq8n         64       34.9       26.3          0       76989 SELECT /* LOCKMON_4 */ s.inst_id, s.sid, s.usern
         1 0sgvc0pw14par         64       23.4       19.4          0        3066 SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, sql
         1 18u81qx19g1sy         64         81       67.5          0       45936 SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_i
         1 50445yrvx73ur         64         .3         .3          0         512 SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle
8 rows selected.
```

---

## 4. Bảng Tổng Kết Từng Giờ (H1 → H5)
| Giờ | Kịch bản Stored Procedure | Đợt lock | Bắt log (`crontab`) | `probe` Avg / CPU | `diag` Tổng DB CPU | `DISK_READS` | `adump` tăng | `rac18n1` Load / CPU Idle | `rac18n1` RAM Avail |
|---|---|---|---|---:|---:|---:|---|---|---|
| **H1** | H1: SP_LOCK_H1_TX_ROW (TX Row Lock 1-1) | 12/12 | 13 OK / 0 FAIL | 6.6 ms / 3.3 ms | 168.3 ms | **0** | +272 (+1 MB) | 0.22/0.31/0.31 (idle 90%) | 900 MB avail |
| **H2** | H2: SP_LOCK_H2_MULTI_TBL (Multi-Table + Hidden DML) | 12/12 | 12 OK / 0 FAIL | 6.6 ms / 3.3 ms | 166.5 ms | **0** | +271 (+2 MB) | 0.54/0.45/0.39 (idle 93%) | 906 MB avail |
| **H3** | H3: SP_LOCK_H3_TM_COMPAT (TM Enqueue Mode 3 vs 6) | 12/12 | 14 OK / 0 FAIL | 6.6 ms / 3.3 ms | 174.5 ms | **0** | +284 (+1 MB) | 0.33/0.30/0.31 (idle 92%) | 807 MB avail |
| **H4** | H4: SP_LOCK_H4_MULTI_UL (Multi-Blocker 3 TX + UL) | 12/12 | 12 OK / 0 FAIL | 6.7 ms / 3.2 ms | 180.6 ms | **0** | +295 (+1 MB) | 0.23/0.25/0.27 (idle 89%) | 828 MB avail |
| **H5** | H5: SP_LOCK_H5_STORM_DL (3-Level Chain + 4 Storm + Deadlock) | 12/12 | 12 OK / 0 FAIL | 6.7 ms / 3.2 ms | 190.3 ms | **0** | +299 (+2 MB) | 0.31/0.36/0.39 (idle 90%) | 845 MB avail |

---

## 5. Bảng Tích Lũy Cộng Dồn & Biểu Đồ Xu Hướng (H0 → H5)
| Mốc thời gian | Tổng lượt `probe` tích lũy | Tổng bắt lock `OK` cộng dồn | Tổng `adump` tăng cộng dồn | Tổng `logs/` | `probe` DB CPU/lần | `diag` DB CPU/lần | `DISK_READS` cộng dồn | `rac18n1` RAM Avail |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| **H0 (Baseline)** | 0 | 0 | +0 (+0 MB) | ~120 KB | — | — | **0** | 886 MB |
| **H1** | 243 | +13 | +272 (+1 MB) | 244 KB | 3.3 ms | 168.3 ms | **0** | 900 MB |
| **H2** | 483 | +25 | +543 (+3 MB) | 344 KB | 3.3 ms | 166.5 ms | **0** | 906 MB |
| **H3** | 726 | +39 | +827 (+4 MB) | 456 KB | 3.3 ms | 174.5 ms | **0** | 807 MB |
| **H4** | 966 | +51 | +1122 (+5 MB) | 600 KB | 3.2 ms | 180.6 ms | **0** | 828 MB |
| **H5** | 1206 | +63 | +1421 (+7 MB) | 748 KB | 3.2 ms | 190.3 ms | **0** | 845 MB |

### Biểu đồ 1: Tăng trưởng cộng dồn `adump` (files) & Lượt bắt lock `OK` (tuyến tính, không tăng đột biến)
```mermaid
xychart-beta
    title "Tich luy cong don adump files & Luot bat lock OK (H0 -> H5)"
    x-axis ["H0", "H1", "H2", "H3", "H4", "H5"]
    y-axis "So luong cong don" 0 --> 1500
    line "adump files (+)" [0, 272, 543, 827, 1122, 1421]
    bar "Lock OK (+)" [0, 13, 25, 39, 51, 63]
```

### Biểu đồ 2: DB CPU trung bình mỗi lượt `diag.sql` (ms) & `rac18n1` RAM Available (MB) qua 5 mức tải tăng dần
```mermaid
xychart-beta
    title "DB CPU diag.sql (ms) & rac18n1 RAM Avail (MB) theo H1 -> H5"
    x-axis ["H1 (1-1)", "H2 (Multi)", "H3 (TM)", "H4 (Multi+UL)", "H5 (Storm+DL)"]
    y-axis "ms / MB" 0 --> 1100
    line "RAM Avail (MB)" [900, 906, 807, 828, 845]
    bar "diag DB CPU (ms)" [168.3, 166.5, 174.5, 180.6, 190.3]
```

---

## 6. Kết Luận Đánh Giá Sẵn Sàng Production
- **Thời gian thực hiện:** `2026-12-13 21:52:06 +0700` → `2026-12-14 02:52:58 +0700` (HOÀN TẤT ĐỦ 5/5 GIỜ)
- **Tổng lượt bắt lock qua `crontab`:** **`+63 OK` / `+0 FAIL`** (`0` file `.err`, `0` lỗi `ORA-/SP2-`)
- **Tài nguyên tiêu thụ sau 5 giờ chạy liên tục:**
  - **DB Disk I/O:** **`0 physical reads`** xuyên suốt cả 5 giờ tải tăng dần.
  - **`adump` phát sinh tổng 5 giờ:** `+1424` files (`+7 MB`) — trung bình `~284` files/giờ (tuyến tính hoàn toàn).
  - **Thư mục `logs/`:** `748 KB` (rất nhỏ, an toàn ổ đĩa).
  - **ASM `+DATA` / `+FRA`:** `15100 MB` / `8844 MB` (ổn định).
  - **Host `/` & RAM:** `42 GB` trống / `7944 MB` RAM avail.
- **Trạng thái sau kiểm thử:** Đã tự động comment `#` tắt `crontab` trên `rac18n1` sau khi hoàn tất 5 giờ; số lock tồn đọng `gv$lock (request > 0)` = **`0`**.
