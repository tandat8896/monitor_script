# Oracle 18c SE2 RAC — Lightweight Read-Only Lock & Long-TX Monitor

Giải pháp giám sát và thu thập bằng chứng **Blocking Lock**, **Wait Chain**, **Locked Row (`ROWID`)**, **Blocker Open Cursors** và **Long-Running Uncommitted Transactions (`LONG_TX`)** cho **Oracle 18c Standard Edition 2 (SE2) RAC** — 100% chỉ đọc (Read-Only), không sử dụng ASH / AWR / Diagnostics Pack.

---

## 1. Phạm vi & Khác biệt Môi trường (Lab vs Production)
| Hạng mục | Môi trường Lab kiểm thử | Môi trường Production mục tiêu |
|---|---|---|
| **Phiên bản DB** | Oracle Database 18c SE2 RAC (18.3.0.0.0), 2-node (`rac18n1` / `rac18n2`) | Oracle Database 18c SE2 RAC |
| **Kiến trúc** | **CDB / PDB** (`ORCL18`, `PDB1` với `con_id = 3`, bảng test `MOCK_LOCK.ACCOUNTS`, `MOCK_LOCK.ORDERS`) | **Non-CDB** (`con_id = 0`) |
| **Cách tra tên Object & `ROWID` trong `diag.sql`** | Tự động đi nhánh `ELSE` (`cdb_objects` cho `con_id > 0`) | Tự động đi nhánh `WHEN con_id = 0` (`dba_objects` qua index `I_OBJ1`/`I_USER#`, chỉ cần quyền `SELECT` chuẩn, **không cần cấp quyền bảng `SYS.*$`**) |

> **Thiết kế tương thích kép & Read-Only chuẩn:** Cùng 1 file `diag.sql` chạy được trên cả **Non-CDB** (`dba_objects`) lẫn **CDB/PDB** (`cdb_objects`), tương thích hoàn toàn với tài khoản DB Read-Only quyền tối thiểu qua Oracle Wallet (xem [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md)).

---

## 2. Lưu ý Bản quyền Oracle 18c SE2 (`V$WAIT_CHAINS`)
- Toàn bộ 3 script **KHÔNG** truy vấn bất kỳ view nào thuộc **Oracle Diagnostics Pack** (`V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*`, `V$SYSMETRIC*`...) hay **Tuning Pack**.
- **Về `V$WAIT_CHAINS`:**
  - Theo **Oracle Database 18c Database Reference** và **Oracle Database 18c Licensing Information User Manual (`dblic`)**, `V$WAIT_CHAINS` là Dynamic Performance View chuẩn của Hang Manager và **không** nằm trong danh sách view yêu cầu Diagnostics Pack (`V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*`).
  - **Kiểm tra bổ trợ trên Lab Oracle 18c SE2 RAC (`rac18n1`):** với `control_management_pack_access = NONE`, `DBA_FEATURE_USAGE_STATISTICS` không ghi nhận phát sinh sử dụng AWR/Diagnostics (`DETECTED_USAGES = 0`). *(Lưu ý: `DETECTED_USAGES = 0` chỉ là kiểm tra kỹ thuật bổ trợ, không thay thế việc đối chiếu pháp lý với hợp đồng Oracle / tài liệu `dblic` của từng khách hàng; trường hợp khách yêu cầu thận trọng tuyệt đối có thể tắt riêng block `[7] WAIT CHAINS` mà vẫn giữ đủ `[1]`–`[6]`.)*

---

## 3. Cấu trúc Script, Tham số Cấu hình & Đồng bộ `sha256sum`
| File | Vai trò | `sha256sum` (đồng bộ giữa repo và `/home/oracle/monitor_script/` trên lab) |
|---|---|---|
| [`mon.sh`](mon.sh) | Điều phối cron 15s, `umask 077`, `flock -n -o`, tự dùng Oracle Wallet cô lập (`/@MON_LOCK_RO`) nếu có hoặc fallback `/ as sysdba`, `timeout` êm ái (chỉ `SIGTERM`, **không `SIGKILL`**), `sqlplus -s -L`, validate chặt output 2 số nguyên của probe, chỉ ghi cooldown `LONG_TX` sau khi capture thành công, xoay vòng `monitor.log` & dọn log cũ | `1f2a446450d555f173e85253e4999ffe60a7c6e6fc95f7e132ce844fb5d655da` |
| [`probe.sql`](probe.sql) | Quét nhẹ `GV$SESSION` (`state = 'WAITING'`, `wait_time_micro >= &1*1e6`) + `GV$TRANSACTION` (`start_date <= SYSDATE - &2/1440`), trả về `<LOCK_CNT> <LONGTX_CNT>` | `acca44bd48102dff406db002b95b5f41d6c4cef2890fc20b3c15003f4b95d53a` |
| [`diag.sql`](diag.sql) | Thu thập 7 block bằng chứng (`WHENEVER SQLERROR CONTINUE`, kết thúc bằng `=== DIAG_COMPLETE ===`; kiểm tra chặt `state='WAITING'` + `enq: TX - row lock%` trước khi dựng `ROWID`; `obj_match` gắn đúng từng `(inst_id, sid, con_id)` blocker; chỉ dùng `DBA_OBJECTS`/`CDB_OBJECTS` chuẩn không cần `SYS.*$`; không pre-aggregate toàn bộ `GV$SQL`) | `1a59ed001ef10e98a3a3c7cee87c5e772a1612183c0fda009baf0979e35ba4e3` |
| [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md) | Hướng dẫn từng bước tạo user DB Read-Only (`mon_lock_ro` / `c##mon_lock_ro`) + Oracle Auto-Login Wallet cô lập (`$DIR/wallet/`) — triệt tiêu `adump` (`DELTA = 0`), `ISDBA = FALSE`, `ORA-00942` trên mọi bảng nghiệp vụ | *(tài liệu hướng dẫn)* |

### Các tham số cấu hình tập trung ở đầu `mon.sh` (không hard-code trong SQL)
| Biến trong `mon.sh` | Giá trị mặc định | Ý nghĩa |
|---|---:|---|
| `ORACLE_SID` / `ORACLE_HOME` | *(cập nhật theo máy khách)* | SID instance local và đường dẫn Oracle Home |
| `WAIT_SEC` | `15` (giây) | Ngưỡng thời gian chờ lock để kích hoạt `diag.sql` (truyền vào `probe.sql &1`) |
| `LONG_TX_MIN` | `5` (phút) | Ngưỡng transaction mở lâu chưa commit kể cả khi chưa có waiter (truyền vào `probe.sql &2` & `diag.sql &1`) |
| `LONG_TX_COOLDOWN_SEC` | `300` (giây) | Khoảng nghỉ giữa 2 lần cảnh báo riêng `LONG_TX` (tránh spam log) |
| `CURSOR_LIMIT` | `30` (cursor/blocker) | Số lượng open cursor tối đa mỗi final blocker (truyền vào `diag.sql &2`) |
| `POLL_SEC` | `15` (giây) | Chu kỳ quét trong vòng 1 phút (4 lượt/phút) |
| `PROBE_TIMEOUT_SEC` / `DIAG_TIMEOUT_SEC` | `10` / `30` (giây) | Ngắt êm bằng `SIGTERM` nếu DB phản hồi chậm |
| `RETENTION_DAYS` / `MON_LOG_MAX_BYTES` | `7` ngày / `5242880` (5 MB) | Tự xóa `lock_*.log*` quá 7 ngày & xoay vòng `monitor.log` > 5 MB |

---

## 4. Hướng dẫn Triển khai, Vận hành & Rollback Production

### 4.1. Node triển khai & Chế độ Kết nối (Khuyến nghị Read-Only Wallet)
- **Chỉ cài đặt trên 01 node RAC bất kỳ** (ví dụ Node 1), chạy dưới OS user **`oracle`**. Toàn bộ câu query dùng `GV$*` và `V$WAIT_CHAINS` nên đã giám sát xuyên tất cả các node trong cluster.
- **Chế độ kết nối (tự động nhận diện trong `mon.sh`):**
  1. **Khuyến nghị Production — Tài khoản Read-Only + Oracle Wallet cô lập (`/@MON_LOCK_RO`):** Nếu tồn tại `$DIR/wallet/cwallet.sso` và `$DIR/wallet/sqlnet.ora`, `mon.sh` tự đặt `TNS_ADMIN="$DIR/wallet"` cục bộ (không đụng `$ORACLE_HOME/network/admin/`) và kết nối với user Read-Only (`ISDBA = FALSE`, **không đọc được bảng nghiệp vụ**, **`ADUMP DELTA = 0`**). Xem hướng dẫn chi tiết tại [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md).
  2. **Fallback — Local `/ as sysdba`:** Nếu chưa tạo thư mục `wallet/`, script tự fallback sang `/ as sysdba` (100% READ-ONLY SQL, nhưng sẽ phát sinh `~284 file .aud/giờ` trong `adump`).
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

# Bước 2: Cài 3 file script vào /home/oracle/monitor_script/
mkdir -p /home/oracle/monitor_script && chmod 700 /home/oracle/monitor_script
cp mon.sh probe.sql diag.sql /home/oracle/monitor_script/
# Chỉnh ORACLE_SID và ORACLE_HOME ở dòng 16-17 trong mon.sh

# Bước 3: Kiểm tra cú pháp & Dry-run trước khi bật cron
bash -n /home/oracle/monitor_script/mon.sh
time sqlplus -s -L "/ as sysdba" @/home/oracle/monitor_script/probe.sql 15 5
time sqlplus -s -L "/ as sysdba" @/home/oracle/monitor_script/diag.sql 5 30

# Bước 4: Kích hoạt crontab (user oracle)
crontab -e
# Dán đúng 1 dòng:
* * * * * bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1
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
- [`outputs/v2_review_verification.txt`](outputs/v2_review_verification.txt) — **Kiểm chứng trực tiếp bản V2 mới nhất** trên lab RAC 18c: `sha256sum` đồng bộ repo ↔ `rac18n1`, mô phỏng validate `probe.sql` (kể cả `SP2-0310` & output rỗng), test Multi-Blocker 2 bảng độc lập (chứng minh `OBJ=Y` không match nhầm chéo blocker + `ROWID` chỉ dựng cho nạn nhân `WAITING` trên `enq: TX - row lock%` + giải mã `ROWID` ra `ACCT_ID=45` & `ORDER_ID=101`), test `LONG_TX` độc lập (0 waiter), `[4] TRANSACTIONS` nguyên vẹn, `EXPLAIN PLAN` của `[5]`, và **bảng benchmark `GV$SQL` riêng của chính bản V2**.
- [`outputs/SOAK_5H_STORED_PROC_REPORT.md`](outputs/SOAK_5H_STORED_PROC_REPORT.md) — *(Tham khảo lịch sử bản V1 trước khi mở rộng `LONG_TX`)* Báo cáo Soak Test 5 giờ (63/63 `OK`, `0 FAIL`, `0` disk reads); số liệu hiệu năng bản V2 xem riêng tại [`outputs/v2_review_verification.txt`](outputs/v2_review_verification.txt) và cần đo thêm Dry-run/Soak Test trên đúng bản V2 trước khi chốt tải Production.
- [`outputs/regression_evidence.txt`](outputs/regression_evidence.txt) — *(Tham khảo hồi quy 5 kịch bản trên bản V1: `TM Enqueue`, Multi-Blocker, `UL Enqueue`, `ORA-00060`, 3-job `DBMS_SCHEDULER`.)*
- [`outputs/sample_lock_output_h5_storm.log`](outputs/sample_lock_output_h5_storm.log) — *(Tham khảo file log mẫu từ bão lock 3 tầng H5 bản V1.)*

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
