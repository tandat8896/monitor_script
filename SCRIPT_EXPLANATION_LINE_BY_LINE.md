# Giải Thích Chi Tiết Từng Dòng 3 File Script Production (`non-cdb/`) & Tài Liệu Chuẩn Bị Họp Khách Hàng

Tài liệu này giải thích **từng dòng code** của bộ 3 script Production **Oracle 18c SE2 RAC Non-CDB**:
- [`non-cdb/mon.sh`](non-cdb/mon.sh) (117 dòng — Điều phối `crontab`, bảo vệ an toàn, Wallet fail-closed)
- [`non-cdb/probe.sql`](non-cdb/probe.sql) (29 dòng — Đầu dò siêu nhẹ quét SGA mỗi 15 giây)
- [`non-cdb/diag.sql`](non-cdb/diag.sql) (234 dòng — Bộ thu thập 7 nhóm bằng chứng chi tiết khi có sự cố)

---

## 0. Tóm tắt Luồng Chạy 30 Giây (Dùng mở đầu buổi họp)

```mermaid
flowchart LR
    CRON["crontab (mỗi phút, 1 node RAC)"] --> MON["mon.sh<br/>umask 077 + kiểm tra Wallet<br/>+ flock chống chạy chồng"]
    MON --> LOOP["Vòng lặp 4 nhịp/phút<br/>(mỗi 15 giây)"]
    LOOP --> PROBE["probe.sql (timeout 10s)<br/>Đọc SGA: GV$SESSION + GV$TRANSACTION<br/>Trả 2 số: LOCK_CNT LONGTX_CNT"]
    PROBE -->|"0 0 (Bình thường)"| SLEEP["Ngủ 15s, không ghi log,<br/>0 tác động DB"]
    PROBE -->|"LOCK_CNT > 0<br/>(chờ >= 15s)"| DIAG["diag.sql (timeout 30s)<br/>Thu 7 block bằng chứng<br/>-> lock_YYYYMMDD_HHMMSS.log"]
    PROBE -->|"LOCK_CNT = 0 &<br/>LONGTX_CNT > 0 (>= 2p)"| CD{"Đã qua cooldown<br/>180 giây?"}
    CD -->|"Có"| DIAG
    CD -->|"Chưa"| SLEEP
```

**5 thông điệp cốt lõi khẳng định với khách hàng:**
1. **100% Chỉ đọc (Read-Only):** Không có bất kỳ lệnh DML/DDL, không `ALTER SYSTEM KILL SESSION`, không `kill -9` (`SIGKILL`).
2. **Tối thiểu quyền (Least Privilege + Fail-Closed):** Dùng user riêng `mon_lock_ro` chỉ có đúng **10 quyền `SELECT`** lên view hệ thống (`GV$*`, `V$*`, `DBA_OBJECTS`), **không đọc được bất kỳ bảng dữ liệu nghiệp vụ nào** (`ORA-00942`), kết nối qua **Oracle Wallet cô lập** (không lưu mật khẩu dạng chữ thường, không sửa `sqlnet.ora`/`tnsnames.ora` của hệ thống, **không fallback `/ as sysdba`** → `0` file rác `adump`).
3. **Siêu nhẹ cho Production:** Bình thường chỉ chạy `probe.sql` đọc trên RAM (SGA) mất **`~4–10 ms`**, `0 DISK_READS`, không đụng đĩa. Chỉ khi thực sự có lock chờ `>= 15s` hoặc giao dịch mở `>= 2 phút` mới chạy `diag.sql`.
4. **Cài trên đúng 1 node nhưng giám sát toàn cụm RAC:** Vì dùng `GV$*` và `V$WAIT_CHAINS` nên đọc được session/lock xuyên tất cả các node RAC.
5. **Không dùng ASH / AWR / Diagnostics Pack:** Phù hợp bản quyền Oracle 18c Standard Edition 2 (SE2); rollback mất `< 5 giây` chỉ bằng cách comment `#` 1 dòng `crontab`.

---

## 1. Giải Thích Từng Dòng `non-cdb/mon.sh` (117 dòng)

### Phần A — Header, Quyền tạo file & Biến môi trường (Dòng 1–35)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **1** | `#!/bin/bash` | Chỉ định chạy bằng trình thông dịch Bash. |
| **2–15** | `# Script / Purpose / Environment / Privileges / Usage / Output / Safety` | Khối chú thích đầu file mô tả rõ mục đích, môi trường Oracle 18c SE2 RAC Non-CDB, yêu cầu Wallet fail-closed, cách gắn `crontab`, file output và cam kết an toàn. |
| **16** | `umask 077` | **Bảo mật file log:** Mọi thư mục và file do script tạo ra (`logs/`, `lock_*.log`, `monitor.log`, `mon.lock`) chỉ có quyền đọc/ghi cho riêng OS user `oracle` (`700` cho thư mục, `600` cho file) — người dùng OS khác không đọc trộm được SQL text trong log. |
| **18** | `DIR="$(cd "$(dirname "$0")" && pwd)"` | Tự động xác định đường dẫn tuyệt đối của thư mục chứa `mon.sh`, giúp script chạy ổn định từ `crontab` bất kể thư mục làm việc hiện tại là gì. |
| **21** | `export ORACLE_SID="${ORACLE_SID:-ORCL1}"` | Gán `ORACLE_SID`; cú pháp `${VAR:-default}` cho phép truyền đè trực tiếp từ dòng `crontab` (VD: `ORACLE_SID=CATOS1`) mà **không cần sửa file `mon.sh`** → giữ nguyên mã băm `sha256sum` giữa lab và Production. |
| **22** | `export ORACLE_HOME="${ORACLE_HOME:-/u01/app/oracle/product/18.0.0/dbhome_1}"` | Đường dẫn cài đặt Oracle Database Home (có thể truyền đè qua biến môi trường). |
| **23** | `export PATH="$ORACLE_HOME/bin:/usr/bin:/bin"` | Khai báo `PATH` tường minh vì `crontab` chạy trong môi trường tối giản không nạp `.bash_profile`, đảm bảo tìm đúng lệnh `sqlplus`, `timeout`, `flock`. |
| **26** | `LOG="${LOG:-$DIR/logs}"` | Thư mục lưu log mặc định nằm ngay trong `$DIR/logs`. |
| **27** | `WAIT_SEC="${WAIT_SEC:-15}"` | Ngưỡng thời gian chờ lock (**15 giây**) để kích hoạt thu log. Truyền vào tham số `&1` của `probe.sql`. |
| **28** | `LONG_TX_MIN="${LONG_TX_MIN:-2}"` | Ngưỡng giao dịch mở lâu chưa commit (**2 phút**) kể cả khi chưa có ai bị chặn (bắt gọn sự cố treo 2–3 phút). Truyền vào `&2` của `probe.sql` và `&1` của `diag.sql`. |
| **29** | `LONG_TX_COOLDOWN_SEC="${LONG_TX_COOLDOWN_SEC:-180}"` | Thời gian nghỉ (**180 giây = 3 phút**) giữa 2 lần chụp riêng cho `LONG_TX` (khi chưa có waiter) để tránh spam file log mỗi 15 giây. |
| **30** | `CURSOR_LIMIT="${CURSOR_LIMIT:-30}"` | Giới hạn tối đa **30 open cursor** lấy ra cho mỗi blocker chính (truyền vào `&2` của `diag.sql`), tránh log phình to. |
| **31** | `POLL_SEC="${POLL_SEC:-15}"` | Chu kỳ quét giữa các nhịp probe (**15 giây**). |
| **32** | `PROBE_TIMEOUT_SEC="${PROBE_TIMEOUT_SEC:-10}"` | Giới hạn chạy tối đa **10 giây** cho `probe.sql`. Quá 10 giây, lệnh `timeout` gửi tín hiệu `SIGTERM` ngắt êm (tuyệt đối không dùng `SIGKILL`/`-k`). |
| **33** | `DIAG_TIMEOUT_SEC="${DIAG_TIMEOUT_SEC:-30}"` | Giới hạn chạy tối đa **30 giây** cho `diag.sql` (ngắt êm bằng `SIGTERM`). |
| **34** | `RETENTION_DAYS="${RETENTION_DAYS:-7}"` | Tự động xóa các file `lock_*.log*` cũ hơn **7 ngày** để tránh đầy đĩa. |
| **35** | `MON_LOG_MAX_BYTES="${MON_LOG_MAX_BYTES:-5242880}"` | Ngưỡng xoay vòng `monitor.log` khi vượt **5 MB** (`5,242,880` byte). |

### Phần B — Tính số nhịp động, Tạo thư mục & Xoay vòng log (Dòng 37–49)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **38–40** | `if ! [[ "$POLL_SEC" =~ ^[0-9]+$ ]] \|\| [ "$POLL_SEC" -lt 1 ]; then POLL_SEC=15; fi` | Kiểm tra an toàn nếu ai đó truyền sai `POLL_SEC` (không phải số nguyên dương hoặc bằng 0) thì tự trả về mặc định `15` để tránh lỗi chia cho 0. |
| **41–42** | `TICKS=$((60 / POLL_SEC)); [ "$TICKS" -lt 1 ] && TICKS=1` | Tự động tính số nhịp quét trong 1 phút theo `POLL_SEC`: nếu `POLL_SEC=15` → chạy `4` nhịp/phút; nếu đổi `POLL_SEC=10` → tự chạy `6` nhịp/phút (không bị hard-code 4 nhịp). |
| **44** | `mkdir -p "$LOG"` | Tạo thư mục `logs/` nếu chưa có (quyền `700` do `umask 077`). |
| **47–49** | `if [ -f "$LOG/monitor.log" ] && [ "$(wc -c < ...)" -gt "$MON_LOG_MAX_BYTES" ]; then mv -f ...` | Kiểm tra dung lượng `monitor.log` ngay từ đầu (trước cả bước kiểm tra Wallet để đảm bảo kể cả khi báo lỗi lặp vẫn không đầy ổ cứng); nếu > 5 MB thì xoay sang `monitor.log.1` (giữ tối đa ~10 MB). |

### Phần C — Kiểm tra Oracle Wallet Fail-Closed & Chống chạy chồng `flock` (Dòng 51–69)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **52–53** | `WALLET_DIR="${WALLET_DIR:-$DIR/wallet}"`<br>`WALLET_ALIAS="${WALLET_ALIAS:-MON_LOCK_RO}"` | Khai báo thư mục Wallet cô lập và tên TNS alias (có thể truyền đè qua biến môi trường, ví dụ trỏ sang `wallet_2`). |
| **54–58** | `if [ ! -r "$WALLET_DIR/cwallet.sso" ] \|\| [ ! -r "$WALLET_DIR/sqlnet.ora" ] \|\| [ ! -r "$WALLET_DIR/tnsnames.ora" ]; then ... exit 1; fi` | **Cơ chế Fail-Closed (đóng an toàn):** Kiểm tra đủ cả 3 file bắt buộc của Wallet có tồn tại và đọc được không. Nếu thiếu dù chỉ 1 file → ghi dòng `WALLET_FAIL` vào `monitor.log`, báo lỗi ra `stderr` và thoát ngay (`exit 1`), **tuyệt đối không gọi `sqlplus` và không tự tụt xuống `/ as sysdba`**. |
| **59–60** | `export TNS_ADMIN="$WALLET_DIR"`<br>`CONN_STR="/@${WALLET_ALIAS}"` | Ép **riêng tiến trình monitor này** đọc cấu hình mạng từ thư mục Wallet cô lập (0% ảnh hưởng đến `$ORACLE_HOME/network/admin` của DB hay ứng dụng khách hàng), và dùng chuỗi kết nối không mật khẩu `/@MON_LOCK_RO`. |
| **63–66** | `if [ "${1:-}" != "--run" ]; then flock -n -o "$LOG/mon.lock" bash "$0" --run; exit 0; fi` | **Chống chạy chồng chéo:** `crontab` gọi `mon.sh` mỗi phút. Dòng này xin khóa file `mon.lock` dạng non-blocking (`-n`); nếu lần chạy phút trước chưa xong (ví dụ DB đang chậm), lần mới sẽ thoát êm ngay lập tức thay vì xếp chồng nhiều `sqlplus`. Cờ `-o` đảm bảo tiến trình con (`sqlplus`) không kế thừa file descriptor khóa. |
| **69** | `find "$LOG" -name "lock_*.log*" -mtime +"$RETENTION_DAYS" -delete 2>/dev/null` | Dọn tự động mọi file log chụp sự cố (cả `.log` và `.log.err`) cũ quá 7 ngày. |

### Phần D — Hàm thu thập `run_diag()` (Dòng 71–91)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **71–74** | `run_diag() { local reason="$1"; local cnt_info="$2"; local out="$LOG/lock_$(date +%Y%m%d_%H%M%S).log"` | Khởi tạo hàm chụp bằng chứng, đặt tên file theo mốc thời gian đến từng giây. |
| **75–76** | `timeout "$DIAG_TIMEOUT_SEC" sqlplus -s -L "$CONN_STR" @"$DIR/diag.sql" "$LONG_TX_MIN" "$CURSOR_LIMIT" > "$out" 2>&1; local rc_d=$?` | Chạy `diag.sql` với giới hạn thời gian 30s (`SIGTERM`). Cờ `-s` (silent) bỏ banner; cờ **`-L`** (chỉ thử đăng nhập đúng 1 lần, sai thì thoát ngay, không treo chờ nhập lại password). |
| **78–79** | `has_end=$(grep -c "^=== DIAG_COMPLETE ===" "$out" ...)`<br>`ora_cnt=$(grep -cE "^(ORA-\|SP2-)" "$out" ...)` | Kiểm tra chất lượng file log thu được: (1) có chạy tới dòng đánh dấu kết thúc `=== DIAG_COMPLETE ===` không, và (2) có phát sinh lỗi `ORA-` / `SP2-` nào ở giữa không. |
| **80–82** | `if [ "$rc_d" -eq 0 ] && [ "$has_end" -gt 0 ] && [ "$ora_cnt" -eq 0 ]; then ... OK ... return 0` | **Thành công hoàn toàn (`OK`):** Mã thoát 0, chạy hết đủ 7 block, 0 lỗi Oracle → ghi `OK` vào `monitor.log`. |
| **83–85** | `elif [ "$has_end" -gt 0 ]; then ... WARN_PARTIAL ... return 0` | **Thành công một phần (`WARN_PARTIAL`):** Có 1 section nhỏ báo lỗi `ORA-` nhưng script vẫn chạy hết các section còn lại tới `=== DIAG_COMPLETE ===` → giữ nguyên file log, ghi cảnh báo số lỗi để DBA biết. |
| **86–90** | `else mv -f "$out" "$out.err"; ... FAIL ... return 1; fi` | **Thất bại (`FAIL`):** Bị timeout 30s hoặc mất kết nối DB chưa kịp tới cuối → đổi đuôi sang `.err`, ghi `FAIL` kèm mã lỗi `rc_d`, và trả `return 1` (để vòng gọi `LONG_TX` biết là chụp thất bại và không đặt cooldown). |

### Phần E — Vòng lặp quét chính mỗi 15 giây (Dòng 93–117)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **93** | `for ((i = 1; i <= TICKS; i++)); do` | Lặp đủ `TICKS` nhịp trong 1 phút (mặc định 4 nhịp: giây 0, 15, 30, 45). |
| **94–96** | `OUT_P=$(timeout "$PROBE_TIMEOUT_SEC" sqlplus -s -L ... @probe.sql "$WAIT_SEC" "$LONG_TX_MIN" 2>&1); RC=$?; OUT_TRIM=$(echo "$OUT_P" \| xargs)` | Chạy đầu dò `probe.sql` (timeout 10s), bắt mã thoát `RC` và cắt khoảng trắng thừa để chuẩn hóa output về dạng `"<số_1> <số_2>"`. |
| **97–98** | `if [ "$RC" -ne 0 ] \|\| ! [[ "$OUT_TRIM" =~ ^[0-9]+[[:space:]]+[0-9]+$ ]]; then ... PROBE_FAIL ...` | **Xác thực output chặt chẽ:** Nếu `sqlplus` lỗi (`RC != 0`) HOẶC output không phải đúng 2 số nguyên (ví dụ `SP2-0310` hay output rỗng dù `RC=0`) → ghi `PROBE_FAIL` vào `monitor.log`, không bỏ sót lỗi âm thầm. |
| **100** | `read -r LOCK_CNT LONGTX_CNT <<< "$OUT_TRIM"` | Tách 2 con số: `LOCK_CNT` (số session đang chờ lock `>= 15s`) và `LONGTX_CNT` (số giao dịch mở `>= 2 phút`). |
| **101–102** | `if [ "$LOCK_CNT" -gt 0 ]; then run_diag "LOCK" ...` | **Ưu tiên cao nhất:** Hễ có bất kỳ session nào chờ lock `>= 15s` → gọi `run_diag` ngay lập tức (không bị giới hạn cooldown). |
| **103–112** | `elif [ "$LONGTX_CNT" -gt 0 ]; then ... if [ $((NOW_EPOCH - LAST_EPOCH)) -ge "$LONG_TX_COOLDOWN_SEC" ]; then if run_diag "LONG_TX" ...; then echo "$NOW_EPOCH" > "$LOG/last_longtx"; fi; fi` | **Cảnh báo sớm `LONG_TX`:** Nếu chưa có ai bị chờ (`LOCK_CNT=0`) nhưng có giao dịch mở `>= 2 phút` → kiểm tra file `last_longtx`; chỉ chụp nếu đã qua ít nhất `180s` kể từ lần chụp thành công trước. **Chỉ ghi mốc `last_longtx` SAU KHI `run_diag` trả về thành công** (nếu lần này chụp lỗi thì nhịp sau vẫn thử lại ngay). |
| **114–116** | `if [ "$i" -lt "$TICKS" ]; then sleep "$POLL_SEC"; fi` | Nghỉ `15 giây` giữa các nhịp; riêng nhịp cuối cùng (`i == TICKS`) **không sleep thêm** để kết thúc gọn trước khi `crontab` phút kế tiếp khởi chạy. |

---

## 2. Giải Thích Từng Dòng `non-cdb/probe.sql` (29 dòng)

| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **1–10** | `-- Script / Purpose / Environment / Privileges / Usage / Output` | Chú thích đầu file: chỉ cần `SELECT` trên `GV$SESSION` và `GV$TRANSACTION`, 100% chỉ đọc trên RAM (SGA). |
| **11–12** | `WHENEVER SQLERROR EXIT SQL.SQLCODE`<br>`WHENEVER OSERROR EXIT FAILURE` | Nếu truy vấn đầu dò gặp bất kỳ lỗi Oracle/OS nào thì thoát ngay với mã lỗi khác 0 để `mon.sh` nhận diện `PROBE_FAIL`. |
| **13** | `SET VERIFY OFF HEAD OFF FEED OFF PAGES 0` | Tắt tiêu đề cột, tắt dòng "1 row selected", tắt thông báo thay thế biến `&1`/`&2` để output ra đúng 1 dòng sạch `"<LOCK_CNT> <LONGTX_CNT>"`. |
| **14** | `SELECT /* LOCKMON_0 */` | Gắn thẻ chú thích `LOCKMON_0` giúp DBA dễ dàng lọc chính xác câu query này trong `GV$SQL` để kiểm toán CPU/elapsed time trên Production. |
| **15–18** | `(SELECT COUNT(*) FROM gv$session WHERE state = 'WAITING' AND wait_time_micro >= (&1 * 1000000)` | Đếm số session trên **toàn bộ các node RAC** (`GV$SESSION`) hiện đang ở trạng thái **thực sự đang chờ** (`state = 'WAITING'`, loại bỏ session đã chờ xong đang chạy CPU) với thời gian chờ `>= 15 giây` (`15 * 1,000,000` microsecond — chính xác hơn `seconds_in_wait`). |
| **19–23** | `AND (blocking_session IS NOT NULL OR event LIKE 'enq:%' OR event LIKE 'library cache%' OR event LIKE 'row cache%' OR event LIKE 'cursor: pin%'))` | Chỉ bắt các trạng thái **chờ khóa/tranh chấp thật sự**: có blocker trực tiếp, khóa Enqueue (`TX`, `TM`, `UL`...), khóa Library Cache / Row Cache (DDL/Parse), hoặc khóa `cursor: pin%` (mutex). Loại bỏ hoàn toàn các wait I/O hay idle bình thường. |
| **24** | `\|\| ' ' \|\|` | Nối 2 kết quả bằng 1 dấu cách. |
| **25–27** | `(SELECT COUNT(*) FROM gv$transaction WHERE start_date <= SYSDATE - (&2 / 1440))` | Đếm số giao dịch đang mở chưa `COMMIT`/`ROLLBACK` trên toàn bộ cụm RAC (`GV$TRANSACTION`) có thời điểm bắt đầu cách hiện tại `>= 2 phút` (`&2 / 1440` ngày). Nhờ đó phát hiện sớm app quên commit ngay cả khi chưa có session khác đụng vào dòng đó. |
| **28–29** | `FROM dual; EXIT;` | Trả về đúng 1 dòng kết quả và đóng phiên `sqlplus` ngay lập tức (thời gian DB CPU thực tế đo trên RAC 2-node Non-CDB chỉ **`~4 ms`**, **`0 DISK_READS`**). |

---

## 3. Giải Thích Từng Dòng `non-cdb/diag.sql` (234 dòng)

### Phần A — Chính sách lỗi, Định dạng & Thông tin hệ thống (Dòng 1–43)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **1–12** | Header chú thích | Mô tả 7 block thu thập cho Non-CDB, chỉ đọc `GV$*`, `V$*`, `DBA_OBJECTS`. |
| **13** | `WHENEVER SQLERROR CONTINUE` | **Chính sách chống mất log:** Nếu 1 trong 7 block bị lỗi (ví dụ view hệ thống bị bận), script **tiếp tục chạy các block tiếp theo** chứ không dừng ngang làm mất toàn bộ bằng chứng. |
| **14** | `WHENEVER OSERROR EXIT FAILURE` | Nếu lỗi mức hệ điều hành (đầy đĩa, mất pipe) thì thoát ngay báo lỗi. |
| **15** | `SET VERIFY OFF LINES 340 PAGES 100 TRIMSPOOL ON TAB OFF TIMING ON` | Định dạng bảng rộng 340 ký tự cho dễ đọc, bỏ khoảng trắng thừa cuối dòng và bật `TIMING ON` để ghi rõ thời gian chạy (`Elapsed:`) của từng block ngay trong file log. |
| **17–39** | Các lệnh `COL ... FORMAT ...` | Cố định độ rộng từng cột hiển thị (tránh vỡ dòng, giúp DBA đọc log sự cố nhanh trong 30 giây). |
| **41–43** | `SELECT SYSTIMESTAMP, instance_name, host_name, (SELECT cdb FROM v$database) is_cdb FROM v$instance;` | Ghi dấu thời gian chính xác đến microsecond (kèm múi giờ), node nào đang thu log, và xác nhận `IS_CDB = NO` (Non-CDB). |

### Block `[1] SESSIONS` — Ai đang chặn ai, ứng dụng nào, dòng ROWID nào (Dòng 45–83)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **45–48** | `PROMPT [1] SESSIONS`<br>`SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.serial#, s.blocking_instance bi, s.blocking_session bs, s.final_blocking_instance fbi, s.final_blocking_session fbs,` | In định danh phiên (`INST_ID`, `SID`, `SERIAL#`), người chặn trực tiếp (`BI/BS`) và **thủ phạm gốc đầu chuỗi (`FBI/FBS`)** kể cả khi chuỗi chờ vắt ngang Node 1 ↔ Node 2. |
| **49–51** | `s.username, s.status, s.last_call_et, TO_CHAR(s.logon_time,...), TO_CHAR(s.sql_exec_start,...)` | **`STATUS` + `LAST_CALL_ET`** cho biết ngay blocker đang `ACTIVE` (đang chạy câu SQL từ lúc `SQL_START`) hay `INACTIVE` (đã chạy xong và **đứng yên quên `COMMIT`** suốt bao nhiêu giây). |
| **52–53** | `s.osuser, s.process, s.machine, s.program, s.module, s.action, s.client_identifier, s.seconds_in_wait wsec, s.event, s.sql_id, s.prev_sql_id,` | Định vị chính xác máy trạm (`MACHINE`), tên app (`PROGRAM`), chức năng ứng dụng (`MODULE`/`ACTION`), mã người dùng/phiên cuối (`CLIENT_IDENTIFIER`), sự kiện chờ, câu SQL đang chạy (`SQL_ID`) và câu vừa chạy trước đó (`PREV_SQL_ID`). |
| **54–57** | `s.row_wait_obj# rwo, CASE WHEN s.state = 'WAITING' AND s.event LIKE 'enq: TX%' AND s.row_wait_obj# > 0 THEN (SELECT o.owner \|\| '.' \|\| o.object_name FROM dba_objects o WHERE o.object_id = s.row_wait_obj# AND ROWNUM = 1) END locked_obj,` | Tra tên bảng bị khóa (`OWNER.TABLE_NAME`) thuần từ **`DBA_OBJECTS`** (ăn index `I_OBJ1`, nhẹ hơn nhiều so với `CDB_OBJECTS` và không cần quyền `SYS.*$`). Chỉ tra khi phiên đang chờ `enq: TX%`. |
| **58–61** | `CASE WHEN s.state = 'WAITING' AND s.event LIKE 'enq: TX - row lock%' AND s.row_wait_obj# > 0 AND s.row_wait_file# > 0 THEN (SELECT DBMS_ROWID.ROWID_CREATE(1, NVL(o.data_object_id, s.row_wait_obj#), s.row_wait_file#, s.row_wait_block#, s.row_wait_row#) FROM dba_objects o ...)` | **Giải mã chính xác `LOCKED_ROWID`** của bản ghi đang bị tranh chấp! Có điều kiện bảo vệ chặt theo đúng tài liệu Oracle: chỉ dựng `ROWID` khi phiên đang chờ **`enq: TX - row lock%`** và có `row_wait_obj# > 0`, `row_wait_file# > 0` (trả `NULL` với blocker và các lock mức bảng `TM` để không bao giờ dựng ROWID rác). Dùng `data_object_id` để chính xác cả với bảng đã từng `TRUNCATE`/`MOVE`. |
| **62–83** | 4 nhánh `UNION ALL` + `ROW_NUMBER() OVER (PARTITION BY inst_id, sid ...) rn ... WHERE s.rn = 1` | Thu đủ 4 nhóm đối tượng vào 1 bảng duy nhất rồi lọc trùng: **(1)** Các nạn nhân đang chờ khóa, **(2)** Blocker trực tiếp (`BI/BS`), **(3)** Root Blocker đầu chuỗi (`FBI/FBS`), và **(4)** Các phiên đang giữ giao dịch `LONG_TX >= &1` phút. |

### Block `[2] LOCKS` — Chi tiết loại khóa & chế độ khóa (Dòng 85–88)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **85–88** | `SELECT /* LOCKMON_2 */ inst_id, sid, block, type, id1, id2, lmode, request, ctime FROM gv$lock WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0);` | Liệt kê tất cả các khóa đang xảy ra tranh chấp (`request > 0`) cùng cả người giữ (`lmode > 0`, `block > 0`) và người đợi (`request > 0`). Giúp phân biệt tức thì: `TX mode 6` (đụng dòng), `TX mode 4` (Unique/PK/ITL), `TM mode 4/5` (thiếu FK Index), `TM mode 6` (DDL / `LOCK TABLE`). |

### Block `[3] LOCKED OBJECTS` — Danh sách bảng đang bị khóa (Dòng 90–105)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **90–92** | `SELECT /* LOCKMON_3 */ l.inst_id, l.session_id sid, l.oracle_username, l.locked_mode, l.object_id, (SELECT o.owner \|\| '.' \|\| o.object_name FROM dba_objects o ...)` | Hiển thị rõ tên từng bảng đang bị giữ khóa kèm mức độ khóa (`LOCKED_MODE`: 3=Row-X, 6=Exclusive...). |
| **93–105** | `FROM ( ... gv$locked_object cho các phiên trong gv$lock ... UNION ... gv$locked_object cho các phiên LONG_TX >= &1 phút ... )` | Thu đủ cả bảng bị khóa trong vụ chặn lock lẫn bảng đang bị giữ khóa bởi giao dịch `LONG_TX` (dù chưa có ai bị chặn). |

### Block `[4] TRANSACTIONS` — Độ dài giao dịch & lượng dữ liệu chưa Commit (Dòng 107–131)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **107–115** | `SELECT /* LOCKMON_4 */ inst_id, sid, username, status, last_call_et, tx_min, start_time, used_ublk, used_urec, MIN(tx_flag) tx_flag, ...` | Hiển thị số phút đã mở giao dịch (`tx_min`), giờ bắt đầu (`start_time`), số block/bản ghi Undo đang chiếm (`used_ublk`, `used_urec` — giúp ước lượng nếu rollback sẽ mất bao lâu!). |
| **116–129** | Nhánh 1 gán nhãn `'LOCK'` (đang dính tranh chấp) `UNION ALL` Nhánh 2 gán nhãn `'LONG_TX'` (mở lâu `>= &1` phút) | Hợp nhất cả 2 loại giao dịch. |
| **130–131** | `GROUP BY ... ORDER BY tx_min DESC;` | Dùng `MIN(tx_flag)` để nếu 1 giao dịch vừa là `LOCK` vừa là `LONG_TX` thì ưu tiên hiện `'LOCK'` (chữ `'L'` đứng trước `'LONG_TX'`? *Lưu ý:* `'LOCK' < 'LONG_TX'` theo bảng chữ cái nên `MIN` luôn chọn `'LOCK'`) và không bị nhân đôi dòng; sắp giao dịch mở lâu nhất lên đầu. |

### Block `[5] BLOCKER OPEN CURSORS` — Truy tìm câu DML gây lock dù bị che bởi `SELECT` (Dòng 133–196)
Đây là block giá trị nhất khi app dùng connection pool (JDBC/WebLogic) chạy `UPDATE` rồi chạy tiếp `SELECT 1 FROM DUAL` làm `PREV_SQL_ID` bị trôi mất câu `UPDATE`!

| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **136–145** | CTE `locked_objs`: `SELECT /*+ INLINE */ DISTINCT l.inst_id, l.session_id sid, (SELECT o.object_name FROM dba_objects ...) obj_name FROM gv$locked_object l WHERE (l.inst_id, l.session_id) IN (final blockers UNION LONG_TX)` | Lấy danh sách tên các bảng mà **chính từng blocker đó** (`inst_id, sid`) đang giữ khóa. Dùng hint `/*+ INLINE */` để tránh Oracle tạo temp table không cần thiết. Việc giữ cặp `(inst_id, sid)` đảm bảo **cô lập hoàn toàn từng blocker**: khi có 2 vụ lock song song trên 2 bảng khác nhau, SQL của Blocker A sẽ không bị so nhầm với bảng của Blocker B. |
| **146–169** | CTE `oc_sql`: Đọc `gv$open_cursor` của các final blocker & `LONG_TX`, lọc bỏ cursor nội bộ (`OPEN-RECURSIVE`, `DICTIONARY LOOKUP...`), rồi `LEFT JOIN (+)` sang `gv$sql` theo `(inst_id, sql_id)` | Lấy đầy đủ toàn văn SQL (`q.sql_text` lên tới 1,000 ký tự thay vì bị cắt 60 ký tự trong `gv$open_cursor`), mã loại lệnh **`command_type`** (`2=INSERT`, `6=UPDATE`, `7=DELETE`, `26=LOCK TABLE`, `47=PL/SQL`, `189=MERGE`), và thời điểm thực thi gần nhất (`last_sql_active_time`). Lọc `gv$open_cursor` trước rồi mới join `gv$sql` theo `sql_id` nên **không quét toàn bộ Shared Pool**, rất nhẹ CPU! |
| **170–178** | `CASE WHEN EXISTS (SELECT 1 FROM locked_objs lo WHERE lo.inst_id = os.inst_id AND lo.sid = os.sid AND UPPER(os.sql_text) LIKE '%' \|\| UPPER(lo.obj_name) \|\| '%') THEN 'Y' ELSE 'N' END obj_match` | Gắn cờ **`OBJ = Y`** nếu nội dung câu SQL của blocker chứa đúng tên bảng mà chính blocker đó đang khóa. |
| **179–196** | `ROW_NUMBER() OVER (PARTITION BY os.inst_id, os.sid ORDER BY ... ) rn ... WHERE rn <= &2` | **Xếp hạng 3 mức ưu tiên** cho từng blocker rồi lấy Top `&2` (mặc định 30):<br>— **Hạng 1 (lên dòng #1):** `OBJ = Y` **VÀ** là câu DML/Lock/PLSQL (`cmd_type IN (2,6,7,26,47,189)` hoặc có `FOR UPDATE`) — bắt được cả câu có comment `/*...*/`, hint `/*+...*/`, mệnh đề `WITH`, hay gọi qua Stored Procedure!<br>— **Hạng 2:** Các câu DML/PLSQL khác.<br>— **Hạng 3:** Các câu `SELECT` còn lại.<br>Trong cùng hạng, câu chạy gần nhất (`last_act_dt DESC`) được đưa lên trên cùng. |

### Block `[6] SQL TEXT` — Toàn văn SQL của mọi phiên liên quan (Dòng 198–225)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **198–225** | `SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_id, q.command_type cmd_type, q.sql_text FROM ( 8 nhánh UNION ... ) s, gv$sql q WHERE s.inst_id = q.inst_id AND s.sql_id = q.sql_id GROUP BY ...` | Gom trọn bộ `SQL_ID` và `PREV_SQL_ID` của cả 4 nhóm (Waiter, Immediate Blocker, Final Blocker, `LONG_TX`), tra nguyên văn từ `gv$sql` đúng trên instance chứa session đó và gộp trùng bằng `GROUP BY`. |

### Block `[7] WAIT CHAINS` & Dấu kết thúc (Dòng 227–234)
| Dòng | Nội dung code | Ý nghĩa & Mục đích kỹ thuật |
|---|---|---|
| **227–231** | `SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle cyc, instance, sid, osid, blocker_instance bi, blocker_sid bs, num_waiters, in_wait_secs, wait_event_text FROM v$wait_chains WHERE num_waiters > 0 OR blocker_sid IS NOT NULL;` | Vẽ lại chuỗi chờ đa tầng xuyên cluster (kèm cờ `CYC = TRUE` nếu có vòng chờ). **Chủ đích đặt ở vị trí cuối cùng `[7]`** để nếu hệ thống đang nghẽn quá nặng làm `v$wait_chains` chạy chậm/timeout thì 6 block quan trọng nhất `[1]`–`[6]` phía trên vẫn đã ghi xong an toàn. |
| **233–234** | `PROMPT === DIAG_COMPLETE ===`<br>`EXIT;` | In dòng đánh dấu kết thúc trọn vẹn để `mon.sh` kiểm chứng file log không bị cắt giữa chừng, rồi đóng kết nối. |

---

## 4. Bộ Câu Hỏi Khách Hàng Hay Hỏi Nhất Trong Cuộc Họp (Q&A Chuẩn Bị Sẵn)

### Q1. Script có ảnh hưởng hiệu năng Production hay làm chậm hệ thống đang chạy không?
- **Trả lời:** Tải gần như bằng 0. Bình thường mỗi 15 giây chỉ chạy `probe.sql` đọc trên RAM (SGA), đo thực tế trên cụm RAC 2-node Non-CDB tải 2 triệu dòng + 4 luồng OLTP chỉ mất **`~4 ms` DB CPU (`10 ms` elapsed), `0 DISK_READS`**. Chỉ khi thực sự có phiên bị chờ lock `>= 15 giây` hoặc giao dịch treo `>= 2 phút` mới chạy `diag.sql` (`~0.9s` DB CPU cho toàn bộ 7 block). Ngoài ra đã có `flock` chống chạy chồng và `timeout` 10s/30s ngắt êm bằng `SIGTERM`.

### Q2. Tài khoản chạy script có quyền gì? Có đọc được dữ liệu nghiệp vụ khách hàng không?
- **Trả lời:** **Không thể đọc dữ liệu nghiệp vụ.** Script bắt buộc chạy bằng user riêng `mon_lock_ro` chỉ được cấp đúng `CREATE SESSION` và **10 quyền `SELECT`** trên view giám sát (`V_$INSTANCE`, `V_$DATABASE`, `V_$WAIT_CHAINS`, `GV_$SESSION`, `GV_$LOCK`, `GV_$LOCKED_OBJECT`, `GV_$TRANSACTION`, `GV_$OPEN_CURSOR`, `GV_$SQL`, `DBA_OBJECTS`). Đã test trực tiếp: `IS_DBA = FALSE` và thử `SELECT` bảng nghiệp vụ bị Oracle chặn ngay bằng `ORA-00942`.

### Q3. Lưu mật khẩu ở đâu? Cài đặt Wallet có đụng vào file `sqlnet.ora` / `tnsnames.ora` của DB khách hàng không?
- **Trả lời:** **Không lưu mật khẩu dạng chữ thường** và **không sửa bất kỳ file cấu hình mạng nào của DB**. Script dùng thư mục Wallet riêng biệt (`chmod 700/600`) và đặt biến `TNS_ADMIN` cục bộ bên trong riêng tiến trình `mon.sh`. Nếu thư mục Wallet bị thiếu/lỗi, script tự dừng an toàn (`WALLET_FAIL`, fail-closed) và không bao giờ tự fallback về `/ as sysdba`.

### Q4. Có làm phình thư mục `adump` hoặc đầy ổ cứng không?
- **Trả lời:** **Không.**
  - Vì không dùng `SYSDBA`, kiểm chứng thực tế trên cả 2 node RAC cho thấy số file `.aud` phát sinh từ monitor = **`0` file** (kể cả khi chạy liên tục hàng trăm lượt probe/diag).
  - Thư mục log tự xóa file `lock_*.log*` cũ quá **7 ngày** và tự xoay vòng `monitor.log` khi vượt **5 MB** (tổng dung lượng log cực nhỏ, chỉ vài trăm KB đến vài MB).

### Q5. Oracle 18c SE2 không có Diagnostics Pack (ASH/AWR), chạy script này có vi phạm bản quyền không?
- **Trả lời:** **Không dùng bất kỳ view nào thuộc Diagnostics Pack / Tuning Pack** (`V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*`, AWR/ADDM). Theo tài liệu *Oracle 18c Licensing Information User Manual*, `V$WAIT_CHAINS` không nằm trong danh sách view/API yêu cầu Diagnostics Pack (và kiểm tra bổ trợ trên Lab `control_management_pack_access = NONE` cho thấy `DBA_FEATURE_USAGE_STATISTICS` giữ nguyên `DETECTED_USAGES = 0`). Nếu khách hàng muốn thận trọng tuyệt đối có thể bỏ riêng block `[7]` mà vẫn đủ 100% thông tin ở `[1]`–`[6]`.

### Q6. Chỉ chạy trên 1 node, vậy nếu Node 1 bảo trì/down thì xử lý thế nào? Khi cần gỡ bỏ (rollback) mất bao lâu?
- **Trả lời:**
  - Copy sẵn thư mục script + Wallet sang Node 2 nhưng **chưa bật `crontab`** trên Node 2. Khi Node 1 bảo trì, chỉ cần bật đúng 1 dòng `crontab` bên Node 2 (đổi `ORACLE_SID=<SID_NODE2>`).
  - **Rollback mất `< 5 giây`, 0 downtime:** Chỉ cần vào `crontab -e` thêm dấu `#` trước dòng `mon.sh` là dừng hẳn (sau khi copy log xong có thể `rm -rf /home/oracle/monitor_script` và `DROP USER mon_lock_ro`).

### Q7. Những giới hạn nào cần trao đổi thẳng thắn với khách hàng?
- **Lock ngắn `< 30 giây`:** Với chu kỳ quét `15s` và ngưỡng `15s`, lock `< 15s` không kích hoạt; lock `15s–30s` có thể lọt khe giữa 2 nhịp; lock **`>= 30s` đảm bảo 100% bị bắt**.
- **Deadlock `ORA-00060`:** Oracle tự cắt deadlock sau `~3 giây` (nhanh hơn chu kỳ `15s`), nên khi có deadlock vẫn cần đối chiếu `alert.log` + file `.trc` trên các node RAC.
- **Truy vết câu SQL gây lock (`OBJ = Y`):** Trong Oracle (`GV$*`), nếu 1 blocker chạy nhiều câu `UPDATE` lên cùng 1 bảng thì `OBJ = Y` giúp đẩy các câu DML ứng viên đúng bảng lên đầu để DBA đối chiếu với `LOCKED_ROWID`; còn nếu app chạy câu DML ad-hoc rồi đóng hẳn cursor (không còn trong `GV$OPEN_CURSOR`) thì vẫn giữ chắc **session thủ phạm, app/module, tên bảng, dòng `ROWID` và thời điểm mở giao dịch** từ `[1]`–`[4]`.
