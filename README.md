# Oracle 18c SE2 RAC — Lightweight Read-Only Lock & Long-TX Monitor

Giải pháp giám sát và thu thập bằng chứng **Blocking Lock**, **Wait Chain**, **Locked Row (`ROWID`)**, **Blocker Open Cursors** và **Long-Running Uncommitted Transactions (`LONG_TX`)** cho **Oracle 18c Standard Edition 2 (SE2) RAC** — 100% chỉ đọc (Read-Only), không sử dụng ASH / AWR / Diagnostics Pack.

---

## 1. Cấu trúc 2 Bộ Script Tách Biệt (`non-cdb/` vs `cdb/`)
Để tối ưu hiệu năng và tối giản quyền Read-Only cho từng kiến trúc, repo tách rõ thành **2 bộ script độc lập**:

| Thư mục | Môi trường áp dụng | Cách tra Object & `ROWID` | Quyền DB tối thiểu (Wallet) | Trạng thái kiểm chứng |
|---|---|---|---|---|
| **[`non-cdb/`](non-cdb/)** *(Production mục tiêu)* | **Oracle 18c SE2 RAC Non-CDB** (`CDB = NO`, `con_id = 0`) | Thuần **`DBA_OBJECTS`** (index `I_OBJ1`/`I_USER#`, **0 `CDB_OBJECTS`**, **0 `SYS.*$`**) | User `mon_lock_ro` + **10 quyền `SELECT` chuẩn** | **PASS trực tiếp trên Non-CDB thật `NCDB18`** ([`outputs/noncdb_verification.txt`](outputs/noncdb_verification.txt)) |
| **[`cdb/`](cdb/)** *(Lab / Multitenant)* | **Oracle 18c SE2 RAC CDB/PDB** (`CDB = YES`, `con_id > 0`) | **`CDB_OBJECTS`** lọc theo `con_id` (tương thích kép `con_id = 0` với `DBA_OBJECTS`) | Common user `c##mon_lock_ro` (`CONTAINER=ALL`) + `SET CONTAINER_DATA=ALL` | **PASS Soak Test 8 giờ liên tục (70/70 OK, 0 lỗi, H3 `adump +0`)** ([`outputs/SOAK_8H_V2_WALLET_REPORT.md`](outputs/SOAK_8H_V2_WALLET_REPORT.md)) |

> **Chọn bộ nào khi triển khai Production Non-CDB?** Copy đúng 3 file trong thư mục **[`non-cdb/`](non-cdb/)** (`mon.sh`, `probe.sql`, `diag.sql`). Bộ `non-cdb/` gọn hơn, không cần cấp quyền `cdb_objects`, và giảm hàng chục lần `buffer_gets` so với truy vấn `cdb_objects` đa container.

---

## 2. Lưu ý Bản quyền Oracle 18c SE2 (`V$WAIT_CHAINS`)
- Toàn bộ 3 script **KHÔNG** truy vấn bất kỳ view nào thuộc **Oracle Diagnostics Pack** (`V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*`, `V$SYSMETRIC*`...) hay **Tuning Pack**.
- **Về `V$WAIT_CHAINS`:**
  - Theo **Oracle Database 18c Database Reference** và **Oracle Database 18c Licensing Information User Manual (`dblic`)**, Oracle liệt kê rõ `V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*` và các API AWR/ADDM thuộc Diagnostics Pack; **`V$WAIT_CHAINS` không được Oracle liệt kê trong danh sách các view/API yêu cầu Diagnostics Pack**.
  - **Kiểm tra bổ trợ trên Lab Oracle 18c SE2 (`control_management_pack_access = NONE`):** `DBA_FEATURE_USAGE_STATISTICS` không ghi nhận phát sinh sử dụng AWR/Diagnostics (`DETECTED_USAGES = 0`). *(Lưu ý: đây chỉ là kiểm tra kỹ thuật bổ trợ, không thay thế đối chiếu hợp đồng bản quyền của từng khách hàng; nếu cần thận trọng tuyệt đối có thể tắt riêng block `[7] WAIT CHAINS` mà vẫn giữ đủ `[1]`–`[6]`.)*

---

## 3. Danh sách Script, Tham số Cấu hình & `sha256sum`
| File | Bộ | Vai trò | `sha256sum` |
|---|---|---|---|
| [`non-cdb/mon.sh`](non-cdb/mon.sh) | **Non-CDB** | Cron động (`TICKS = 60 / POLL_SEC`), `LONG_TX_MIN=2` phút (bắt gọn giao dịch treo 2–3 phút), truyền đè `ORACLE_SID`/ngưỡng qua biến môi trường (giữ nguyên `sha256sum` không cần sửa code), `umask 077`, `flock -n -o`, **bắt buộc Oracle Wallet cô lập (`/@MON_LOCK_RO`, fail-closed, không fallback `SYSDBA`)**, graceful `SIGTERM` (`0 SIGKILL`), `sqlplus -s -L`, validate probe 2 số nguyên, cooldown `LONG_TX` (`180s`) sau khi OK | `1af99e35467b17fd3a0463ff1a5247277131ee0ed307c61d13e77de1af872061` |
| [`non-cdb/probe.sql`](non-cdb/probe.sql) | **Non-CDB** | Quét nhẹ `GV$SESSION` (`state='WAITING'`, `wait_time_micro >= &1*1e6`) + `GV$TRANSACTION` (`>= &2` phút) | `6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343` |
| [`non-cdb/diag.sql`](non-cdb/diag.sql) | **Non-CDB** | Thu thập 7 block bằng chứng thuần **`DBA_OBJECTS`** (`0 CDB_OBJECTS`, `0 SYS.*$`, `WHENEVER SQLERROR CONTINUE`, `=== DIAG_COMPLETE ===`, guard chặt `LOCKED_ROWID`, per-blocker `OBJ_MATCH`) | `090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6` |
| [`cdb/mon.sh`](cdb/mon.sh) | **CDB/PDB** | Bản điều phối CDB/PDB (đã qua Soak Test 8 giờ trên `rac18n1`/`ORCL181`) | `1f2a446450d555f173e85253e4999ffe60a7c6e6fc95f7e132ce844fb5d655da` |
| [`cdb/probe.sql`](cdb/probe.sql) | **CDB/PDB** | Probe CDB/PDB (đã qua Soak Test 8 giờ trên `rac18n1`/`ORCL181`) | `acca44bd48102dff406db002b95b5f41d6c4cef2890fc20b3c15003f4b95d53a` |
| [`cdb/diag.sql`](cdb/diag.sql) | **CDB/PDB** | Diagnostic CDB/PDB (`CDB_OBJECTS` theo `con_id`, đã qua Soak Test 8 giờ) | `1a59ed001ef10e98a3a3c7cee87c5e772a1612183c0fda009baf0979e35ba4e3` |
| [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md) | **Chung** | Hướng dẫn từng bước tạo user Read-Only (`mon_lock_ro` / `c##mon_lock_ro`) + Oracle Wallet cô lập (`ADUMP DELTA = 0`) | *(hướng dẫn)* |

### Các tham số cấu hình tập trung ở đầu `mon.sh` (không hard-code trong SQL)
| Biến trong `mon.sh` | Giá trị mặc định | Ý nghĩa |
|---|---:|---|
| `ORACLE_SID` / `ORACLE_HOME` | *(cập nhật theo máy khách)* | SID instance local và đường dẫn Oracle Home |
| `WAIT_SEC` | `15` (giây) | Ngưỡng thời gian chờ lock để kích hoạt `diag.sql` (truyền vào `probe.sql &1`) |
| `LONG_TX_MIN` | `2` (phút) | Ngưỡng transaction mở lâu chưa commit kể cả khi chưa có waiter — bắt gọn sự cố 2–3 phút (truyền vào `probe.sql &2` & `diag.sql &1`) |
| `LONG_TX_COOLDOWN_SEC` | `180` (giây) | Khoảng nghỉ 3 phút giữa 2 lần cảnh báo riêng `LONG_TX` (tránh spam log) |
| `CURSOR_LIMIT` | `30` (cursor/blocker) | Số lượng open cursor tối đa mỗi final blocker (truyền vào `diag.sql &2`) |
| `POLL_SEC` | `15` (giây) | Chu kỳ quét trong vòng 1 phút (4 lượt/phút) |
| `PROBE_TIMEOUT_SEC` / `DIAG_TIMEOUT_SEC` | `10` / `30` (giây) | Ngắt êm bằng `SIGTERM` nếu DB phản hồi chậm |
| `RETENTION_DAYS` / `MON_LOG_MAX_BYTES` | `7` ngày / `5242880` (5 MB) | Tự xóa `lock_*.log*` quá 7 ngày & xoay vòng `monitor.log` > 5 MB |

---

## 4. Hướng dẫn Triển khai, Vận hành & Rollback Production

### 4.1. Node triển khai & Chế độ Kết nối (Production `non-cdb/` bắt buộc Read-Only Wallet)
- **Chỉ cài đặt trên 01 node RAC bất kỳ** (ví dụ Node 1), chạy dưới OS user **`oracle`**. Toàn bộ câu query dùng `GV$*` và `V$WAIT_CHAINS` nên đã giám sát xuyên tất cả các node trong cluster.
- **Chế độ kết nối:**
  1. **Bộ Production [`non-cdb/`](non-cdb/) — Bắt buộc Oracle Wallet cô lập (`/@MON_LOCK_RO`, Fail-Closed):** Yêu cầu đủ 3 file đọc được `$DIR/wallet/{cwallet.sso,sqlnet.ora,tnsnames.ora}`, đặt cục bộ `TNS_ADMIN="$DIR/wallet"` (không đụng `$ORACLE_HOME/network/admin/`) và kết nối với user Read-Only `mon_lock_ro` (`ISDBA = FALSE`, **không đọc được bảng nghiệp vụ**, **`ADUMP DELTA = 0`**). **Không có fallback `/ as sysdba`** — nếu thiếu/không đọc được wallet sẽ ghi `WALLET_FAIL` vào `monitor.log` và thoát mã `1` ngay lập tức. Xem hướng dẫn thiết lập tại [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md).
  2. **Bộ Lab [`cdb/`](cdb/):** Tự dùng Wallet `/@MON_LOCK_RO` nếu có, giữ fallback `/ as sysdba` cho môi trường lab.
- **Xử lý khi node chạy cron bị down / bảo trì:**
  1. Copy sẵn thư mục `/home/oracle/monitor_script/` sang Node 2 (chỉnh dòng `ORACLE_SID` thành SID của Node 2, **chưa bật crontab** trên Node 2).
  2. Khi Node 1 bảo trì/down, đăng nhập `oracle` trên Node 2 và bật đúng 1 dòng `crontab -e` tương tự. Khi Node 1 online lại, tắt cron trên 1 trong 2 node để tránh chạy trùng.

### 4.2. Các bước cài đặt (~5 phút)
```bash
# Bước 1: Kiểm tra môi trường (user oracle trên Node 1)
ps -ef | grep ora_pmon_ | grep -v grep                    # Lấy ORACLE_SID
srvctl config database                                    # Xem tên DB trên RAC
srvctl config database -d <DB_NAME> | grep "Oracle home"  # Lấy ORACLE_HOME
df -h /home/oracle                                        # Kiểm tra dung lượng trống (> 2 GB)
ls -1 $ORACLE_BASE/admin/*/adump 2>/dev/null | wc -l      # Ghi nhận baseline adump

# Bước 2: Copy đúng 3 file bộ Production Non-CDB & tạo Oracle Wallet Read-Only (bắt buộc)
mkdir -p /home/oracle/monitor_script && chmod 700 /home/oracle/monitor_script
cp non-cdb/mon.sh non-cdb/probe.sql non-cdb/diag.sql /home/oracle/monitor_script/
# Truyền ORACLE_SID / ORACLE_HOME / WAIT_SEC / POLL_SEC qua crontab hoặc biến môi trường (KHÔNG cần sửa mon.sh!)
# Tạo user mon_lock_ro + wallet/ theo WALLET_READONLY_GUIDE.md (bắt buộc; thiếu wallet sẽ fail-closed WALLET_FAIL)

# Bước 3: Kiểm tra cú pháp & Dry-run bằng Wallet Read-Only trước khi bật cron
bash -n /home/oracle/monitor_script/mon.sh
export TNS_ADMIN=/home/oracle/monitor_script/wallet
time sqlplus -s -L "/@MON_LOCK_RO" @/home/oracle/monitor_script/probe.sql 15 2
time sqlplus -s -L "/@MON_LOCK_RO" @/home/oracle/monitor_script/diag.sql 2 30

# Bước 4: Kích hoạt crontab (user oracle — truyền biến trực tiếp để giữ nguyên sha256sum của mon.sh)
crontab -e
# Dán đúng 1 dòng (thay <SID_NODE1>, <ORACLE_HOME_PROD>, và đường dẫn/alias Wallet nếu khác mặc định):
* * * * * ORACLE_SID=<SID_NODE1> ORACLE_HOME=<ORACLE_HOME_PROD> WALLET_DIR=/home/oracle/monitor_script/wallet WALLET_ALIAS=MON_LOCK_RO bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1
```

### 4.3. Thư mục log, Retention & Lưu ý `adump`
- **Thư mục log:** `/home/oracle/monitor_script/logs/` (quyền `700`; các file `lock_*.log` và `monitor.log` tự động tạo quyền `600` nhờ `umask 077`).
- **Retention:** Tự xóa `lock_*.log*` cũ hơn `7` ngày; tự xoay vòng `monitor.log` sang `monitor.log.1` khi vượt `5 MB`.
- **Lưu ý `adump` (`audit_file_dest`):**
  - **Chế độ Oracle Wallet Read-Only (`/@MON_LOCK_RO`):** **`+0` file/giờ (`DELTA = 0`, đã kiểm chứng trên lab)** — khuyến nghị dùng khi bật giám sát dài ngày.
  - **Chế độ fallback `/ as sysdba`:** Mỗi kết nối (4 lần/phút) tạo 1 file `.aud` (~1 KB) → trung bình **`~284 files/giờ` (`~1.4 MB/giờ`)** (đo thực tế qua soak test 5 giờ). Đảm bảo hệ thống đã có job dọn `adump` định kỳ hoặc tắt cron ngay sau cửa sổ điều tra.

### 4.4. Quy trình Rollback (`< 5 giây`, không gián đoạn DB)
```bash
# 1. Mở crontab của user oracle, thêm dấu # vào đầu dòng mon.sh rồi lưu (:wq)
crontab -e

# 2. Đợi tối đa 15s và xác nhận không còn tiến trình mon.sh
ps -ef | grep monitor_script/mon.sh | grep -v grep

# 3. Sau khi đã copy log ra ngoài, xóa gọn thư mục triển khai
rm -rf /home/oracle/monitor_script
```

---

## 5. Giới hạn Kỹ thuật đã Xác nhận
1. **Lock ngắn `< 30 giây`:** Với chu kỳ quét `POLL_SEC=15` và ngưỡng `WAIT_SEC=15`:
   - Lock `< 15s` không kích hoạt probe.
   - Lock kéo dài trong khoảng `15s–30s` có thể nằm lọt khe giữa 2 nhịp quét 15s.
   - Lock kéo dài `>= 30s` **đảm bảo 100% bị bắt**.
2. **Deadlock `ORA-00060`:** Oracle tự phát hiện và cắt deadlock sau `~3 giây` (nhanh hơn chu kỳ 15s), nên script polling không đảm bảo bắt được deadlock đã kết thúc. Để điều tra `ORA-00060`, bắt buộc đối chiếu `alert.log` và file `.trc` trên **tất cả các node RAC**:
   ```bash
   grep -n -A 2 -i "deadlock\|ORA-00060" $ORACLE_BASE/diag/rdbms/*/*/trace/alert_*.log | tail -n 20
   grep -n -A 35 "Deadlock graph\|Global Wait-For-Graph" <duong_dan_file_.trc> | head -n 60
   ```
3. **Giới hạn quy gán câu SQL gây lock từ Dynamic Performance Views (`GV$*` — đúng cho cả SE2 và EE):**
   - Trong Oracle, `V$/GV$` không lưu ánh xạ trực tiếp "câu SQL lịch sử nào trong giao dịch chưa commit đã tạo ra row lock hiện tại".
   - Do đó, nếu blocker chạy nhiều câu `UPDATE` khác nhau lên cùng một bảng, **`OBJ_MATCH = Y`** trong `[5]` chỉ là cơ chế **ưu tiên xếp hạng các câu DML ứng viên** theo đúng tên bảng + thời điểm chạy gần nhất để DBA đối chiếu cùng `LOCKED_ROWID`, **không** khẳng định tuyệt đối 100% câu nào là câu duy nhất gây lock.
   - Nếu blocker chạy 1 câu DML ad-hoc rồi đóng hẳn cursor (không còn trong `GV$OPEN_CURSOR`), SQL text vẫn có thể còn nằm trong Shared Pool (`GV$SQL`) cho đến khi bị aged out, nhưng không còn liên kết trực tiếp với session hiện tại qua `SQL_ID` / `PREV_SQL_ID` / `GV$OPEN_CURSOR` để chứng minh thuộc giao dịch đang giữ lock. *(Lưu ý: trên Oracle 18c SE2 vẫn có **LogMiner** theo tài liệu licensing — trừ phần GoldenGate Supplemental Logging — nhưng LogMiner là công cụ phân tích redo log nặng/offline, không phù hợp cho script polling 15 giây.)*
4. **Điều kiện hợp lệ của `LOCKED_ROWID`:**
   - Theo tài liệu Oracle, các cột `ROW_WAIT_OBJ#`, `ROW_WAIT_FILE#`, `ROW_WAIT_BLOCK#`, `ROW_WAIT_ROW#` chỉ đảm bảo hợp lệ khi phiên đang chờ một giao dịch khác commit/rollback (`enq: TX - row lock contention`) và `ROW_WAIT_OBJ#` hợp lệ. Vì vậy `diag.sql` chỉ dựng `LOCKED_ROWID` khi `state = 'WAITING' AND event LIKE 'enq: TX - row lock%' AND row_wait_obj# > 0 AND row_wait_file# > 0` (trả `NULL` với blocker và các loại lock không phải row lock như `TM`, `UL`, `Library Cache`).

---

## 6. Hướng dẫn Đọc nhanh 1 File Log Mẫu (Từ Kết quả Test Thật)
Xem toàn văn không cắt tại [`outputs/v2_review_verification.txt`](outputs/v2_review_verification.txt) (Test 2 & Test 3). Cách đọc từng section trong 30 giây:

1. **`[1] SESSIONS` — Xác định Ai chặn Ai, App nào, Đứng yên bao lâu & Đúng dòng `ROWID`:**
   - Dòng nạn nhân (`INST 2, SID 283`): thấy `BI=1, BS=52, FBI=1, FBS=52` → bị chặn bởi **Root Blocker `INST 1, SID 52`**; thấy rõ `MODULE=ORDER_API`, `ACTION=PAY_ORDER`, `CLIENT_IDENTIFIER=CUST_45`, `LOCKED_OBJ=MOCK_LOCK.ACCOUNTS`, **`LOCKED_ROWID=AAAR7kAAMAAAACDAAs`**.
   - Dòng thủ phạm (`INST 1, SID 52`): xem **`STATUS` + `LAST_CALL_ET`**:
     - Nếu `STATUS=INACTIVE` và `LAST_CALL_ET=20` → blocker đang **đứng yên quên `COMMIT` suốt 20 giây**.
     - Nếu `STATUS=ACTIVE` và `SQL_START=10:01:51` → blocker đang chạy dở câu lệnh từ `10:01:51`.
   - **Truy đúng bản ghi bị lock sau sự cố (100% chỉ đọc):**
     ```sql
     SELECT * FROM MOCK_LOCK.ACCOUNTS WHERE ROWID = 'AAAR7kAAMAAAACDAAs';
     -- Kết quả kiểm chứng thật: ACCT_ID = 45, BALANCE = 1000000
     ```
2. **`[2] LOCKS` & `[3] LOCKED OBJECTS` — Phân biệt loại lock & bảng bị khóa:**
   - `[2]`: `TY=TX, LMODE=6 / REQUEST=6` (đụng dòng); `TX REQUEST=4` (Unique/PK/Bitmap/ITL); `TM REQUEST=4/5` (thiếu FK Index); `TM REQUEST=6` (DDL / `LOCK TABLE`).
   - `[3]`: Hiện rõ tên bảng **`MOCK_LOCK.ACCOUNTS`** và **`MOCK_LOCK.ORDERS`** kèm `LOCKED_MODE` (kể cả với `LONG_TX` chưa có waiter).
3. **`[4] TRANSACTIONS` — Thời lượng giao dịch & cờ `LOCK` vs `LONG_TX`:**
   - Xem `TX_MIN` (số phút mở giao dịch), `USED_UBLK` / `USED_UREC` (khối lượng Undo đã sửa), `LAST_CALL_ET` và `TX_FLAG` (`LOCK` hoặc `LONG_TX`).
4. **`[5] BLOCKER OPEN CURSORS` — Bắt đúng câu DML gây lock (kể cả có comment/hint/PLSQL bị che bởi `SELECT`):**
   - Các câu có **`OBJ = Y`** (chứa đúng tên bảng đang bị lock) + `CMD_TYPE` thuộc DML (`2=INSERT, 6=UPDATE, 7=DELETE, 26=LOCK TABLE, 47=PL/SQL, 189=MERGE`) được đẩy thẳng lên **dòng #1, #2**, sắp theo **`LAST_ACTIVE` gần nhất** và hiển thị **đầy đủ 1,000 ký tự `SQL_TEXT`**:
     ```text
     INST_ID SID SQL_ID        CURSOR_TYPE          CMD_TYPE OBJ LAST_ACTIVE    SQL_TEXT
     ------- --- ------------- -------------------- -------- --- -------------- -------------------------------------------------------------------------
           1  52 1c1bcb245qa03 PL/SQL CURSOR CACHED        6 Y   12-14 10:01:51 UPDATE MOCK_LOCK.ORDERS SET AMOUNT = AMOUNT + 1 WHERE ORDER_ID = 101
           1  52 3d7v611vsx244 PL/SQL CURSOR CACHED        6 Y   12-14 10:01:51 UPDATE /*+ NO_PARALLEL */ MOCK_LOCK.ACCOUNTS SET BALANCE = BALANCE + 1 WHERE ACCT_ID = 45
     ```
5. **`[6] SQL TEXT` & `[7] WAIT CHAINS`:**
   - `[6]` tổng hợp toàn văn SQL của waiter, blocker và `LONG_TX`.
   - `[7]` đặt cuối cùng (tránh ảnh hưởng các section trên nếu DB nghẽn nặng), thể hiện `CHAIN_ID`, `CYC` (`TRUE` nếu có vòng chờ) và `NUM_WAITERS`.

---

## 7. Bằng chứng Kiểm chứng & Tài liệu Output
- **[`outputs/SOAK_NONCDB_RAC_REPORT.md`](outputs/SOAK_NONCDB_RAC_REPORT.md) — Báo cáo Kiểm chứng Tải Cao (2,000,000 dòng + 4 luồng OLTP nền + Đủ 7 kịch bản Production) cho đúng 3 file bộ Production [`non-cdb/`](non-cdb/) (khớp 100% 3/3 `sha256sum` với HEAD, `LONG_TX_MIN=2` phút, `LONG_TX_COOLDOWN_SEC=180s`, Strict Wallet-Only qua SCAN, 0 fallback SYSDBA) trên Oracle 18c SE2 RAC 2-Node Non-CDB thật (`NCDB181` + `NCDB182`, ASM `+DATA`/`+FRA`, SCAN `rac18-scan.rac18.local`):**
  - Hoàn tất trọn vẹn **6/6 chặng — 7/7 kịch bản (`8m1s`, `20:26 → 20:34`)** trên dữ liệu tải cao **2,000,000 dòng** (`1M ACCOUNTS` + `1M ORDERS`) + 4 luồng OLTP nền chạy liên tục trên cả 2 node: **`+6 OK`** (`5 LOCK` xuyên 2 node gồm Multi-Blocker Hidden DML, `TM Enqueue` `LOCKED_ROWID=NULL`, `3 DBMS_SCHEDULER Batch Jobs`, `Peak Storm 3 tầng + GES Deadlock ORA-00060`, và **`1 LONG_TX` treo 2.5 phút bắt đúng tại `TX_MIN = 2.2` với 0 waiter**), **`0 WARN_PARTIAL`**, **`0 FAIL`**, **`0 PROBE_FAIL`**, **`0 WALLET_FAIL`**, **`0` lỗi SQL**.
  - **Hiệu năng `GV$SQL` trên RAC 2-node Non-CDB dưới tải 2M dòng:** `probe.sql` **`10.1 ms` avg (`4.0 ms` DB CPU, `9` buffer gets, `0 DISK_READS`)**; tổng 7 block `diag.sql` **`942 ms` DB CPU** (`+0` `DISK_READS` mới sau lượt đầu); RAM `rac18n1` đi ngang (`1,244 → 1,245 MB`), ASM `+DATA`/`+FRA` ổn định (`20,476 / 10,236 MB`).
  - **Chặng yên tĩnh S3 (90s, 0 lock, CÓ 4 luồng OLTP nặng trên 2 triệu dòng) & `adump`:** **`+0 OK` (`0` cảnh báo giả)**; kiểm chứng trực tiếp trên cả 2 node **`0` file `.aud`** phát sinh từ user monitor / `sqlplus` (N1=`0`, N2=`0`). Sau kiểm thử đã tự động `TRUNCATE ... DROP STORAGE` dọn sạch 2 triệu dòng test (`0` lock tồn đọng).
  - **Toàn bộ 6 file log thô (`complete=1`, `0` lỗi SQL) + `monitor_run_summary.log` của đợt chạy này:** [`outputs/noncdb_rac_logs/`](outputs/noncdb_rac_logs/) (`S1` Multi-Blocker `lock_20261216_191802.log`, `S2` `LONG_TX 2.2p` `lock_20261216_192046.log`, `S4` `TM Enqueue` `lock_20261216_192346.log`, `S5` Batch Jobs `lock_20261216_192446.log`, `S6` Peak Storm `lock_20261216_192531.log` & `lock_20261216_192549.log`).
- **[`outputs/noncdb_verification.txt`](outputs/noncdb_verification.txt) — Kiểm chứng chức năng & fail-closed của bộ [`non-cdb/`](non-cdb/) trên Oracle 18c SE2 Non-CDB thật (`NCDB18`, `CDB = NO`, `CON_ID = 0`, `control_management_pack_access = NONE`):**
  - User `mon_lock_ro` (chỉ 10 quyền `SELECT` chuẩn, không `cdb_objects`, không `SYS.*$`) qua Oracle Wallet `/@MON_LOCK_RO`: `IS_DBA = FALSE`, `ORA-00942` trên bảng nghiệp vụ `app_demo.accounts`, **`ADUMP DELTA = 0`**.
  - Multi-Blocker + Hidden DML (`SELECT` che khuất + `/*+ NO_PARALLEL */` hint): bắt chuẩn 2 blocker độc lập, `OBJ = Y` cô lập từng blocker, giải mã 2 `LOCKED_ROWID` ra đúng `ACCT_ID = 45` & `ORDER_ID = 101`, `LOCKED_ROWID = NULL` cho blocker và cho `TM Enqueue` (Mode 3 vs 6).
  - Standalone `LONG_TX` (`0 1`, `TX_FLAG = LONG_TX`) + kiểm chứng cooldown chống spam (`BEFORE=1 AFTER=1`).
  - **Fail-Closed + Dynamic `TICKS` + Default `LONG_TX_MIN=2` Audit (`[TEST 6]`, 17/17 PASS):** Xác nhận `0` chuỗi `sysdba` trong `non-cdb/`, `0` `SIGKILL` (`timeout -k`), thiếu thư mục `wallet/` hoặc thiếu bất kỳ file nào trong `{cwallet.sso, sqlnet.ora, tnsnames.ora}` đều ghi `WALLET_FAIL`, thoát `rc=1` và **không gọi `sqlplus`**; mặc định `probe.sql` nhận `15 2` và `diag.sql` nhận `2 30`; `POLL_SEC=10` tự tính đúng `6` nhịp/phút (`5` lần sleep), `POLL_SEC=15` chạy `4` nhịp/phút (`3` lần sleep); `LONG_TX` chỉ ghi `last_longtx` khi `diag` thành công (`OK`).
  - Benchmark `GV$SQL` warm trên `NCDB18` (single-instance Non-CDB): `probe.sql` **`1.7 ms` (`0.9 ms` CPU, `4` gets)**; tổng cả 7 block `diag.sql` **`99.5 ms` (`94.9 ms` CPU, `315` gets, `0 DISK_READS`)**; `EXPLAIN PLAN` tra `DBA_OBJECTS` dùng `I_OBJ1` (`Cost = 2`). *(Lưu ý: thời gian thực tế trên Production RAC đông session sẽ tăng theo số session/shared pool, cần đo lại bằng câu query `GV$SQL` bên dưới khi dry-run.)*
- **[`outputs/SOAK_8H_V2_WALLET_REPORT.md`](outputs/SOAK_8H_V2_WALLET_REPORT.md) — Báo cáo Soak Test 8 giờ liên tục cho bộ [`cdb/`](cdb/) + Oracle Wallet (`/@MON_LOCK_RO`) trên 2-node RAC 18c (`rac18n1`/`rac18n2`):**
  - Hoàn tất **8/8 giờ (`8h0m59s`)**: **`+70/70 OK`** (`68 LOCK` + `2 LONG_TX` 5.5 phút), **`0 WARN_PARTIAL`**, **`0 FAIL`**, **`0 PROBE_FAIL`**, giờ yên tĩnh **H3 (`60 phút`, 240 probe): `+0 OK` (`0` false positive) & `adump +0 (+0 MB)`**, `probe` trung bình **`8.0 ms` (`4.2 ms` CPU)**, RAM & ASM `+DATA`/`+FRA` đi ngang suốt 8 giờ.
- [`outputs/v2_review_verification.txt`](outputs/v2_review_verification.txt) — Kiểm chứng 7 điểm review kỹ thuật trên 2-node RAC CDB.
- [`outputs/SOAK_5H_STORED_PROC_REPORT.md`](outputs/SOAK_5H_STORED_PROC_REPORT.md), [`outputs/regression_evidence.txt`](outputs/regression_evidence.txt), [`outputs/sample_lock_output_h5_storm.log`](outputs/sample_lock_output_h5_storm.log) — *(Tài liệu lịch sử/hồi quy tham khảo các bản trước.)*

### Lệnh đo tải trực tiếp của script trên máy Production (`GV$SQL`)
```sql
SET LINES 220 PAGES 50 TAB OFF
COL sql_txt FORMAT A50 TRUNC
SELECT inst_id, sql_id, executions,
       ROUND(elapsed_time/GREATEST(executions,1)/1000, 1) avg_ms,
       ROUND(cpu_time/GREATEST(executions,1)/1000, 1) cpu_ms,
       disk_reads, ROUND(buffer_gets/GREATEST(executions,1), 0) gets_per_exec,
       SUBSTR(sql_text, 1, 50) sql_txt
FROM gv$sql
WHERE sql_text LIKE 'SELECT /* LOCKMON\_%' ESCAPE '\'
  AND executions > 0
ORDER BY sql_txt;
```
