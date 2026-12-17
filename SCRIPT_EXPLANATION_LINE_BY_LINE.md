# Tài Liệu Giải Thích TỪNG DÒNG CODE (100% Không Bỏ Sót) — Bộ Script `non-cdb/` & Cẩm Nang Trả Lời Khách Hàng

> **Mục đích tài liệu:** Dùng để mở trực tiếp trong buổi họp với khách hàng. Khách chỉ vào **bất kỳ dòng nào**, **bất kỳ cờ lệnh nào**, **bất kỳ cột hay con số nào** trong 3 file [`non-cdb/mon.sh`](non-cdb/mon.sh) (117 dòng), [`non-cdb/probe.sql`](non-cdb/probe.sql) (29 dòng), [`non-cdb/diag.sql`](non-cdb/diag.sql) (234 dòng) đều có sẵn giải thích chính xác ngay lập tức.

---

## 0. Tóm Tắt Nhanh 30 Giây (Trình Bày Mở Đầu Cuộc Họp)

```mermaid
flowchart LR
    CRON["crontab (mỗi phút, chỉ chạy trên 1 node RAC)"] --> MON["mon.sh<br/>umask 077 + kiểm tra Wallet<br/>+ flock chống chạy chồng"]
    MON --> LOOP["Vòng lặp 4 nhịp/phút<br/>(mỗi 15 giây)"]
    LOOP --> PROBE["probe.sql (timeout 10s)<br/>Đọc RAM/SGA: GV$SESSION + GV$TRANSACTION<br/>Trả 2 số: LOCK_CNT LONGTX_CNT"]
    PROBE -->|"0 0 (Bình thường)"| SLEEP["Ngủ 15s, không tạo file log,<br/>~4 ms DB CPU, 0 DISK_READS"]
    PROBE -->|"LOCK_CNT > 0<br/>(chờ >= 15s)"| DIAG["diag.sql (timeout 30s)<br/>Chụp 7 block bằng chứng<br/>-> lock_YYYYMMDD_HHMMSS.log"]
    PROBE -->|"LOCK_CNT = 0 &<br/>LONGTX_CNT > 0 (>= 2p)"| CD{"Đã qua cooldown<br/>180 giây?"}
    CD -->|"Có"| DIAG
    CD -->|"Chưa"| SLEEP
```

**5 cam kết an toàn cốt lõi:**
1. **100% Read-Only:** Không có `INSERT/UPDATE/DELETE/ALTER`, không `KILL SESSION`, không `kill -9` (`SIGKILL`).
2. **Least Privilege + Fail-Closed:** Dùng user riêng `mon_lock_ro` chỉ có `CREATE SESSION` + 10 quyền `SELECT` view hệ thống, **không đọc được bảng dữ liệu nghiệp vụ** (`ORA-00942`), bắt buộc Oracle Wallet cô lập, **không fallback `/ as sysdba`**, `0` file rác `adump`.
3. **Siêu nhẹ cho Production:** Bình thường chỉ chạy `probe.sql` đọc trên RAM (`~4 ms` DB CPU, `0 DISK_READS`).
4. **Chạy trên 1 node, giám sát toàn bộ cụm RAC:** Vì dùng `GV$*` và `V$WAIT_CHAINS`.
5. **Không dùng ASH / AWR / Diagnostics Pack:** Phù hợp Oracle 18c SE2; rollback `< 5 giây` chỉ bằng cách thêm dấu `#` vào 1 dòng `crontab`.

---

## 1. Giải Thích TỪNG DÒNG `non-cdb/mon.sh` (Dòng 1 → 117)

| Dòng | Code nguyên văn | Giải thích chính xác dòng này đang làm gì & Tại sao viết như vậy |
|---:|---|---|
| **1** | `#!/bin/bash` | Shebang — bắt buộc hệ điều hành chạy file này bằng trình thông dịch Bash (không dùng `/bin/sh` vì script có cú pháp regex `[[ ... =~ ... ]]` và vòng lặp `for ((...))` của Bash). |
| **2–15** | `# Script / Purpose / Environment / ...` | Khối chú thích mô tả mục đích, môi trường Oracle 18c SE2 RAC Non-CDB, chế độ Wallet fail-closed, cách gắn `crontab`, đường dẫn output và cam kết an toàn (không có tác dụng thực thi). |
| **16** | `umask 077` | **Khóa quyền truy cập file ngay khi tạo:** Mọi thư mục tạo mới có quyền `700` (`rwx------`), mọi file log tạo mới có quyền `600` (`rw-------`). Chỉ riêng OS user `oracle` đọc/ghi được; các user OS khác trên máy chủ không thể đọc trộm SQL text trong file log. |
| **17** | *(dòng trống)* | Ngăn cách đoạn. |
| **18** | `DIR="$(cd "$(dirname "$0")" && pwd)"` | Tìm đường dẫn tuyệt đối của thư mục chứa file `mon.sh` (ví dụ `/home/oracle/monitor_script`). `dirname "$0"` lấy thư mục chứa script, `cd ... && pwd` chuẩn hóa thành đường dẫn tuyệt đối. Cần dòng này vì `crontab` chạy từ `$HOME` chứ không đứng sẵn trong thư mục script. |
| **19–20** | `# --- Environment ...` | Chú thích nhóm biến môi trường Oracle. |
| **21** | `export ORACLE_SID="${ORACLE_SID:-ORCL1}"` | Gán tên instance Oracle cục bộ (`ORACLE_SID`). Cú pháp `${BIẾN:-mặc_định}` nghĩa là: **nếu bên ngoài (trên dòng `crontab`) đã truyền `ORACLE_SID=CATOS1` thì lấy `CATOS1`, nếu không truyền thì lấy mặc định `ORCL1`**. Giúp triển khai lên mọi DB mà **không cần sửa file `mon.sh`** → giữ nguyên mã băm `sha256sum` để đối chiếu kiểm toán. |
| **22** | `export ORACLE_HOME="${ORACLE_HOME:-/u01/app/oracle/product/18.0.0/dbhome_1}"` | Gán đường dẫn cài đặt Oracle Database 18c Home (cũng cho phép truyền đè từ bên ngoài mà không sửa code). |
| **23** | `export PATH="$ORACLE_HOME/bin:/usr/bin:/bin"` | Khai báo `PATH` cố định & tối giản vì `crontab` không tự nạp `.bash_profile`. Đảm bảo tìm thấy `sqlplus` trong `$ORACLE_HOME/bin` và các lệnh chuẩn (`timeout`, `flock`, `grep`, `find`, `wc`, `mv`) trong `/usr/bin:/bin`. |
| **24–25** | `# --- Configurable Thresholds ...` | Chú thích nhóm tham số ngưỡng có thể cấu hình. |
| **26** | `LOG="${LOG:-$DIR/logs}"` | Đường dẫn thư mục chứa toàn bộ log (mặc định là thư mục con `logs/` nằm cùng chỗ với `mon.sh`). |
| **27** | `WAIT_SEC="${WAIT_SEC:-15}"` | Ngưỡng thời gian chờ lock tính bằng **giây** (mặc định `15` giây). Phiên chờ dưới 15 giây bị bỏ qua; chờ `>= 15` giây sẽ kích hoạt chụp log. Biến này truyền vào `&1` của `probe.sql`. |
| **28** | `LONG_TX_MIN="${LONG_TX_MIN:-2}"` | Ngưỡng giao dịch mở lâu chưa `COMMIT`/`ROLLBACK` tính bằng **phút** (mặc định `2` phút — phù hợp bắt sớm các sự cố treo 2–3 phút trên Production, kể cả khi chưa có ai bị chặn). Truyền vào `&2` của `probe.sql` và `&1` của `diag.sql`. |
| **29** | `LONG_TX_COOLDOWN_SEC="${LONG_TX_COOLDOWN_SEC:-180}"` | Thời gian nghỉ (cooldown) tính bằng **giây** (mặc định `180` giây = 3 phút) giữa 2 lần chụp riêng cho `LONG_TX` (khi `LOCK_CNT = 0`). Tránh việc 1 giao dịch mở 10 phút sinh ra tới 40 file log giống hệt nhau. *(Lưu ý: nếu có người bị chặn lock `LOCK_CNT > 0` thì KHÔNG bị cooldown chặn.)* |
| **30** | `CURSOR_LIMIT="${CURSOR_LIMIT:-30}"` | Số lượng open cursor tối đa lấy ra cho **mỗi final blocker** trong block `[5]` của `diag.sql` (truyền vào `&2`). Tránh trường hợp 1 session mở vài trăm cursor làm file log phình to. |
| **31** | `POLL_SEC="${POLL_SEC:-15}"` | Khoảng nghỉ giữa 2 lần chạy `probe.sql` tính bằng **giây** (mặc định `15` giây). |
| **32** | `PROBE_TIMEOUT_SEC="${PROBE_TIMEOUT_SEC:-10}"` | Thời gian chờ tối đa cho mỗi lần chạy `probe.sql` (`10` giây). Quá 10 giây, lệnh `timeout` tự gửi tín hiệu `SIGTERM` dừng êm (tuyệt đối không dùng `-k` / `SIGKILL` để tránh để lại session mồ côi trên Oracle). |
| **33** | `DIAG_TIMEOUT_SEC="${DIAG_TIMEOUT_SEC:-30}"` | Thời gian chờ tối đa cho mỗi lần chạy `diag.sql` (`30` giây, cũng chỉ gửi `SIGTERM` ngắt êm). |
| **34** | `RETENTION_DAYS="${RETENTION_DAYS:-7}"` | Số ngày giữ file log sự cố `lock_*.log*` (mặc định `7` ngày). File cũ hơn 7 ngày tự động bị xóa ở dòng 69. |
| **35** | `MON_LOG_MAX_BYTES="${MON_LOG_MAX_BYTES:-5242880}"` | Kích thước tối đa của file nhật ký `monitor.log` tính bằng **byte** (`5,242,880` byte = đúng `5 MB`). Quá 5 MB tự xoay sang `monitor.log.1` ở dòng 47–49. |
| **36–37** | `# Dynamic ticks per 60-second cron window...` | Chú thích đoạn tính số nhịp quét động trong 1 phút. |
| **38** | `if ! [[ "$POLL_SEC" =~ ^[0-9]+$ ]] \|\| [ "$POLL_SEC" -lt 1 ]; then` | Kiểm tra bảo vệ đầu vào: nếu `POLL_SEC` không phải chuỗi chữ số nguyên dương (`^[0-9]+$`) hoặc nhỏ hơn `1` (ví dụ ai đó cấu hình nhầm `POLL_SEC=0` hay chữ cái)... |
| **39** | `    POLL_SEC=15` | ...thì tự động đưa `POLL_SEC` về giá trị an toàn `15` để không bị lỗi chia cho 0 ở dòng 41. |
| **40** | `fi` | Kết thúc kiểm tra `POLL_SEC`. |
| **41** | `TICKS=$((60 / POLL_SEC))` | Tính động số lần quét trong mỗi chu kỳ 60 giây của `crontab`. Ví dụ: `POLL_SEC=15` → `TICKS=4` lần/phút; nếu đổi `POLL_SEC=10` → tự tính `TICKS=6` lần/phút; nếu đổi `POLL_SEC=30` → `TICKS=2` lần/phút. |
| **42** | `[ "$TICKS" -lt 1 ] && TICKS=1` | Phòng trường hợp cấu hình `POLL_SEC > 60` làm phép chia nguyên `60 / POLL_SEC` ra `0` → ép tối thiểu vẫn chạy `1` lần (`TICKS=1`). |
| **43** | *(dòng trống)* | Ngăn cách đoạn. |
| **44** | `mkdir -p "$LOG"` | Tạo thư mục log (`$DIR/logs`) nếu chưa có (`-p` không báo lỗi nếu đã tồn tại; quyền tạo ra là `700` nhờ `umask 077` ở dòng 16). |
| **45–46** | `# Rotate monitor.log before any logging...` | Chú thích: xoay vòng `monitor.log` **trước mọi bước ghi log** (kể cả trước bước kiểm tra Wallet để lỡ Wallet hỏng bị báo lỗi mỗi phút cũng không bao giờ làm đầy đĩa!). |
| **47** | `if [ -f "$LOG/monitor.log" ] && [ "$(wc -c < "$LOG/monitor.log")" -gt "$MON_LOG_MAX_BYTES" ]; then` | Nếu file `monitor.log` đã tồn tại VÀ kích thước (`wc -c < ...`) lớn hơn `5 MB`... |
| **48** | `    mv -f "$LOG/monitor.log" "$LOG/monitor.log.1"` | ...thì đổi tên ghi đè sang `monitor.log.1` để lần ghi tiếp theo tự tạo `monitor.log` mới (tổng dung lượng `monitor.log` + `monitor.log.1` bị chặn trần cứng ở `~10 MB`). |
| **49** | `fi` | Kết thúc xoay vòng log. |
| **50–51** | `# --- Strict Wallet-Only Mode (Fail-Closed)...` | Chú thích chế độ **bắt buộc dùng Oracle Wallet — không bao giờ fallback SYSDBA**. |
| **52** | `WALLET_DIR="${WALLET_DIR:-$DIR/wallet}"` | Thư mục chứa Oracle Wallet cô lập (mặc định `$DIR/wallet`, có thể truyền đè qua biến môi trường ví dụ `WALLET_DIR=/home/oracle/monitor_script/wallet_2`). |
| **53** | `WALLET_ALIAS="${WALLET_ALIAS:-MON_LOCK_RO}"` | Tên TNS alias khai báo trong `tnsnames.ora` và đã lưu mật khẩu mã hóa trong `cwallet.sso` (mặc định `MON_LOCK_RO`). |
| **54** | `if [ ! -r "$WALLET_DIR/cwallet.sso" ] \|\| [ ! -r "$WALLET_DIR/sqlnet.ora" ] \|\| [ ! -r "$WALLET_DIR/tnsnames.ora" ]; then` | Kiểm tra quyền đọc (`-r`) đủ cả **3 file bắt buộc** của Wallet cô lập: `cwallet.sso` (kho mật khẩu tự mở auto-login), `sqlnet.ora` (chỉ định đường dẫn Wallet), `tnsnames.ora` (địa chỉ SCAN/service DB). Thiếu hoặc không đọc được dù chỉ 1 file → vào nhánh lỗi ngay. |
| **55** | `    echo "$(date) WALLET_FAIL missing/unreadable wallet files in $WALLET_DIR ..." >> "$LOG/monitor.log"` | Ghi rõ dấu thời gian + trạng thái `WALLET_FAIL` vào `monitor.log` để DBA kiểm tra biết ngay lý do dừng. |
| **56** | `    echo "ERROR: Missing or unreadable Oracle Wallet files in $WALLET_DIR ..." >&2` | In thêm thông báo lỗi ra `stderr` (`>&2`) để khi DBA chạy test bằng tay trên màn hình thấy lỗi ngay lập tức. |
| **57** | `    exit 1` | **Fail-Closed:** Thoát ngay lập tức với mã lỗi `1`, **KHÔNG gọi `sqlplus`**, **KHÔNG fallback `/ as sysdba`**. |
| **58** | `fi` | Kết thúc kiểm tra Wallet. |
| **59** | `export TNS_ADMIN="$WALLET_DIR"` | Trỏ biến `TNS_ADMIN` **cục bộ trong tiến trình script này** sang thư mục Wallet riêng. Cam kết 0% đụng chạm tới `$ORACLE_HOME/network/admin` của DB hay app khách hàng. |
| **60** | `CONN_STR="/@${WALLET_ALIAS}"` | Tạo chuỗi kết nối dạng `/@MON_LOCK_RO` — Oracle tự đọc tài khoản/mật khẩu đã mã hóa trong `cwallet.sso`, hoàn toàn không lộ mật khẩu trong script hay trong lệnh `ps -ef`. |
| **61–62** | `# Single-instance guard (never overlap cron runs)` | Chú thích cơ chế chống chạy chồng nhiều tiến trình. |
| **63** | `if [ "${1:-}" != "--run" ]; then` | Kiểm tra tham số đầu tiên `$1` của script. Khi `crontab` gọi `bash mon.sh`, `$1` rỗng (khác `--run`) nên sẽ đi vào dòng 64 để xin khóa `flock`. |
| **64** | `    flock -n -o "$LOG/mon.lock" bash "$0" --run` | Dùng tiện ích chuẩn Linux `flock`:<br>• `-n` (non-blocking): nếu file `$LOG/mon.lock` đang bị tiến trình phút trước giữ khóa (ví dụ DB chậm chưa chạy xong), thoát ngay không chờ, không chồng chất tiến trình.<br>• `-o` (close fd before exec): đóng file descriptor khóa trước khi chạy lệnh con để tránh `sqlplus` giữ nhầm khóa file.<br>• Nếu lấy được khóa thành công, tự gọi lại chính mình kèm cờ `--run` để đi tiếp xuống dòng 68. |
| **65** | `    exit 0` | Tiến trình vỏ ngoài (cha) kết thúc êm với mã `0`. |
| **66** | `fi` | Kết thúc khối `flock`. |
| **67–68** | `# Retention cleanup` | Chú thích dọn log cũ. |
| **69** | `find "$LOG" -name "lock_*.log*" -mtime +"$RETENTION_DAYS" -delete 2>/dev/null` | Tìm trong `$LOG` các file tên bắt đầu bằng `lock_` có đuôi `.log` hoặc `.log.err` (`lock_*.log*`) đã sửa đổi cách đây quá `7` ngày (`-mtime +7`) và xóa tự động (`-delete`), ẩn thông báo thừa (`2>/dev/null`). |
| **70** | *(dòng trống)* | Ngăn cách đoạn. |
| **71** | `run_diag() {` | Định nghĩa hàm `run_diag` chịu trách nhiệm gọi `diag.sql` chụp bằng chứng và chấm điểm chất lượng file log thu được. |
| **72** | `    local reason="$1"` | Biến cục bộ nhận lý do kích hoạt: `"LOCK"` hoặc `"LONG_TX"`. |
| **73** | `    local cnt_info="$2"` | Biến cục bộ nhận chuỗi thống kê số lượng, ví dụ `"lock=2 longtx=0"`. |
| **74** | `    local out="$LOG/lock_$(date +%Y%m%d_%H%M%S).log"` | Tạo đường dẫn file output gắn timestamp chi tiết đến giây (VD: `logs/lock_20261216_191802.log`). |
| **75** | `    timeout "$DIAG_TIMEOUT_SEC" sqlplus -s -L "$CONN_STR" @"$DIR/diag.sql" "$LONG_TX_MIN" "$CURSOR_LIMIT" > "$out" 2>&1` | Thực thi `diag.sql`:<br>• `timeout 30`: tối đa 30s, quá giờ gửi `SIGTERM` ngắt êm.<br>• `sqlplus -s -L`: `-s` (silent, ẩn banner SQL*Plus cho log sạch), **`-L`** (chỉ thử đăng nhập đúng 1 lần, nếu sai/lỗi DB thì thoát ngay không treo chờ nhập lại password).<br>• Truyền 2 tham số: `&1 = $LONG_TX_MIN` (2) và `&2 = $CURSOR_LIMIT` (30).<br>• `> "$out" 2>&1`: ghi cả output chuẩn lẫn thông báo lỗi vào file `$out`. |
| **76** | `    local rc_d=$?` | Lưu ngay mã thoát (exit code) của lệnh `timeout sqlplus` (`0` = xong bình thường; `124` = bị timeout 30s; mã khác = lỗi kết nối/OS). |
| **77** | `    local has_end ora_cnt` | Khai báo 2 biến cục bộ kiểm tra tính toàn vẹn của file log. |
| **78** | `    has_end=$(grep -c "^=== DIAG_COMPLETE ===" "$out" 2>/dev/null) \|\| has_end=0` | Đếm xem dòng cuối cùng `=== DIAG_COMPLETE ===` (dòng 233 của `diag.sql`) có xuất hiện trong file không (`>= 1` nghĩa là script chạy trọn vẹn tới cuối). `\|\| has_end=0` để gán 0 sạch khi `grep -c` không tìm thấy. |
| **79** | `    ora_cnt=$(grep -cE "^(ORA-\|SP2-)" "$out" 2>/dev/null) \|\| ora_cnt=0` | Đếm xem trong file log có dòng nào bắt đầu bằng lỗi Oracle (`ORA-`) hoặc lỗi SQL*Plus (`SP2-`) hay không. |
| **80** | `    if [ "$rc_d" -eq 0 ] && [ "$has_end" -gt 0 ] && [ "$ora_cnt" -eq 0 ]; then` | **Trường hợp 1 (Hoàn hảo):** Thoát mã `0`, có dấu `=== DIAG_COMPLETE ===`, và `0` lỗi `ORA-/SP2-`... |
| **81** | `        echo "$(date) OK reason=$reason $cnt_info file=$out" >> "$LOG/monitor.log"` | ...ghi `OK` vào `monitor.log` kèm lý do, số lượng và đường dẫn file log. |
| **82** | `        return 0` | Trả về thành công (`0`). |
| **83** | `    elif [ "$has_end" -gt 0 ]; then` | **Trường hợp 2 (Hoàn tất có cảnh báo):** Có `=== DIAG_COMPLETE ===` nhưng có ít nhất 1 lỗi `ORA-` ở 1 block nhỏ (nhờ `WHENEVER SQLERROR CONTINUE`, các block còn lại vẫn thu đủ)... |
| **84** | `        echo "$(date) WARN_PARTIAL reason=$reason $cnt_info ora=$ora_cnt file=$out" >> "$LOG/monitor.log"` | ...giữ nguyên file log, ghi `WARN_PARTIAL` kèm số lượng lỗi `ora=...` để DBA kiểm tra. |
| **85** | `        return 0` | Trả về `0` (đã có bằng chứng thu được). |
| **86** | `    else` | **Trường hợp 3 (Thất bại):** Không chạy tới `=== DIAG_COMPLETE ===` (do timeout `rc=124`, mất mạng, sai Wallet, hoặc DB down)... |
| **87** | `        mv -f "$out" "$out.err"` | ...đổi đuôi file sang `.err` để phân biệt ngay với log hợp lệ. |
| **88** | `        echo "$(date) FAIL reason=$reason $cnt_info rc=$rc_d file=$out.err" >> "$LOG/monitor.log"` | ...ghi `FAIL` kèm mã lỗi `rc=$rc_d` vào `monitor.log`. |
| **89** | `        return 1` | Trả về thất bại (`1`) để nhánh `LONG_TX` ở dòng 108 **không** ghi cooldown khi chụp lỗi! |
| **90–91** | `    fi` / `}` | Kết thúc `if` và kết thúc hàm `run_diag`. |
| **92** | *(dòng trống)* | Ngăn cách đoạn. |
| **93** | `for ((i = 1; i <= TICKS; i++)); do` | Vòng lặp chạy đủ `TICKS` nhịp trong 1 phút (mặc định 4 nhịp: `i = 1, 2, 3, 4`). |
| **94** | `    OUT_P=$(timeout "$PROBE_TIMEOUT_SEC" sqlplus -s -L "$CONN_STR" @"$DIR/probe.sql" "$WAIT_SEC" "$LONG_TX_MIN" 2>&1)` | Gọi đầu dò `probe.sql` (timeout 10s), truyền `&1 = $WAIT_SEC` (15) và `&2 = $LONG_TX_MIN` (2), hứng toàn bộ stdout + stderr vào biến `OUT_P`. |
| **95** | `    RC=$?` | Lưu mã thoát của `probe.sql` (`0` = chạy xong sạch). |
| **96** | `    OUT_TRIM=$(echo "$OUT_P" \| xargs)` | Loại bỏ dòng trống, dấu cách đầu/cuối và thu gọn khoảng trắng thừa thành đúng 1 khoảng trắng duy nhất giữa 2 con số (ví dụ `"  2   0 \n"` → `"2 0"`). |
| **97** | `    if [ "$RC" -ne 0 ] \|\| ! [[ "$OUT_TRIM" =~ ^[0-9]+[[:space:]]+[0-9]+$ ]]; then` | **Xác thực output chặt:** Kiểm tra xem mã thoát có khác `0` HOẶC output đã cắt gọn có **khác** mẫu `"<số_nguyên> <số_nguyên>"` không. Bắt được cả lỗi ngầm kiểu `SP2-0310` hay output rỗng dù `sqlplus` trả `RC=0`! |
| **98** | `        echo "$(date) PROBE_FAIL rc=$RC out=$(echo "$OUT_P" \| tr '\n' ' ')" >> "$LOG/monitor.log"` | Nếu probe lỗi → ghi 1 dòng gọn gàng `PROBE_FAIL` kèm nội dung lỗi (đã thay xuống dòng thành dấu cách bằng `tr '\n' ' '`) vào `monitor.log`. |
| **99** | `    else` | Nếu probe trả về đúng 2 số nguyên hợp lệ... |
| **100** | `        read -r LOCK_CNT LONGTX_CNT <<< "$OUT_TRIM"` | Tách 2 con số vào 2 biến `LOCK_CNT` (số session chờ lock `>= 15s`) và `LONGTX_CNT` (số giao dịch mở `>= 2 phút`). |
| **101** | `        if [ "$LOCK_CNT" -gt 0 ]; then` | Nếu có **ít nhất 1 session đang chờ lock `>= 15s`**... |
| **102** | `            run_diag "LOCK" "lock=$LOCK_CNT longtx=$LONGTX_CNT"` | ...gọi ngay `run_diag` với nhãn `"LOCK"` (chụp ngay, không chờ cooldown). |
| **103** | `        elif [ "$LONGTX_CNT" -gt 0 ]; then` | Ngược lại, nếu chưa có ai bị chặn (`LOCK_CNT = 0`) nhưng có **ít nhất 1 giao dịch mở lâu `>= 2 phút`**... |
| **104** | `            NOW_EPOCH=$(date +%s)` | Lấy thời điểm hiện tại dạng Unix timestamp (tổng số giây từ 1970). |
| **105** | `            LAST_EPOCH=0` | Khởi tạo mốc chụp `LONG_TX` gần nhất bằng `0`. |
| **106** | `            [ -f "$LOG/last_longtx" ] && LAST_EPOCH=$(cat "$LOG/last_longtx" 2>/dev/null \|\| echo 0)` | Nếu file ghi nhớ `$LOG/last_longtx` tồn tại thì đọc mốc thời gian lần chụp thành công trước đó. |
| **107** | `            if [ $((NOW_EPOCH - LAST_EPOCH)) -ge "$LONG_TX_COOLDOWN_SEC" ]; then` | Kiểm tra xem đã trôi qua ít nhất `180 giây` (3 phút) kể từ lần chụp `LONG_TX` trước chưa. |
| **108** | `                if run_diag "LONG_TX" "lock=0 longtx=$LONGTX_CNT"; then` | Nếu đủ 180s → gọi `run_diag` với nhãn `"LONG_TX"` và kiểm tra xem hàm có trả về thành công (`return 0`) không... |
| **109** | `                    echo "$NOW_EPOCH" > "$LOG/last_longtx"` | ...**CHỈ ghi đè mốc cooldown khi `run_diag` thành công**. Nếu bị lỗi/timeout (`return 1`), không ghi file này để nhịp 15s sau thử chụp lại ngay! |
| **110–113** | `                fi` / `            fi` / `        fi` / `    fi` | Đóng các khối điều kiện `if`. |
| **114** | `    if [ "$i" -lt "$TICKS" ]; then` | Nếu chưa phải nhịp cuối cùng trong phút (ví dụ nhịp 1, 2, 3)... |
| **115** | `        sleep "$POLL_SEC"` | ...ngủ đúng `15 giây` rồi quay lại nhịp tiếp theo. Nhịp cuối (`i == TICKS`) bỏ qua `sleep` để tiến trình kết thúc sớm, nhả khóa `mon.lock` gọn trước khi `crontab` phút tiếp theo chạy. |
| **116–117** | `    fi` / `done` | Kết thúc điều kiện `sleep` và kết thúc vòng lặp `for`. |

---

## 2. Giải Thích TỪNG DÒNG `non-cdb/probe.sql` (Dòng 1 → 29)

| Dòng | Code nguyên văn | Giải thích chính xác dòng này đang làm gì & Tại sao viết như vậy |
|---:|---|---|
| **1–10** | `-- Script / Purpose / ...` | Khối chú thích mô tả đầu dò siêu nhẹ chỉ đọc trên RAM (SGA), chỉ cần quyền `SELECT` trên `GV$SESSION` và `GV$TRANSACTION`. |
| **11** | `WHENEVER SQLERROR EXIT SQL.SQLCODE` | Nếu câu SQL bị lỗi Oracle (ví dụ mất quyền, DB shutdown), thoát `sqlplus` ngay lập tức và trả mã lỗi SQL (`!= 0`) về cho `mon.sh` để ghi `PROBE_FAIL`. |
| **12** | `WHENEVER OSERROR EXIT FAILURE` | Nếu gặp lỗi mức OS (hỏng pipe, hết bộ nhớ), thoát ngay với mã lỗi khác 0. |
| **13** | `SET VERIFY OFF HEAD OFF FEED OFF PAGES 0` | Cấu hình SQL*Plus in kết quả cực sạch:<br>• `VERIFY OFF`: không in 2 dòng `old:` / `new:` khi thay `&1`, `&2`.<br>• `HEAD OFF`: không in tiêu đề cột.<br>• `FEED OFF`: không in dòng `1 row selected.`<br>• `PAGES 0`: tắt ngắt trang và bỏ dòng trắng thừa.<br>→ Output ra duy nhất 1 dòng `"<số_1> <số_2>"`. |
| **14** | `SELECT /* LOCKMON_0 */` | Bắt đầu truy vấn và gắn comment định danh `/* LOCKMON_0 */` để DBA dễ dàng kiểm tra lại trong `GV$SQL` xem câu probe này chạy bao nhiêu lần, tốn bao nhiêu ms CPU, bao nhiêu buffer gets. |
| **15** | `       (SELECT COUNT(*)` | Truy vấn con thứ nhất: đếm tổng số session đang bị chặn khóa trên toàn cụm RAC (`LOCK_CNT`). |
| **16** | `        FROM gv$session` | Đọc `GV$SESSION` (**Global** V$Session — quét xuyên tất cả các node RAC dù script chỉ chạy trên 1 node). View này nằm hoàn toàn trên RAM (SGA), không đọc đĩa. |
| **17** | `        WHERE state = 'WAITING'` | **Điều kiện cực quan trọng:** Chỉ lấy các phiên **hiện tại đang thực sự đứng chờ**. Trong Oracle, khi phiên chờ xong và chuyển sang chạy CPU (`state = 'WAITED SHORT TIME'` hoặc `'WAITED KNOWN TIME'`), cột `event` vẫn giữ tên sự kiện cũ — nếu thiếu `state = 'WAITING'` sẽ báo giả! |
| **18** | `          AND wait_time_micro >= (&1 * 1000000)` | Thời gian chờ của sự kiện hiện tại phải `>= 15 giây` (`15 * 1,000,000` microsecond). Dùng `wait_time_micro` thay vì `seconds_in_wait` vì trong Oracle 18c `wait_time_micro` đo chính xác riêng khoảng chờ hiện tại ở độ phân giải micro-giây. |
| **19** | `          AND (blocking_session IS NOT NULL` | Nhánh 1 trong bộ lọc loại sự kiện: Phiên có ghi nhận rõ một `blocking_session` đang chặn trực tiếp. |
| **20** | `            OR event LIKE 'enq:%'` | Nhánh 2: Hoặc đang chờ bất kỳ khóa Enqueue nào (`enq: TX - row lock contention`, `enq: TM - contention`, `enq: UL - contention`, `enq: SQ`, `enq: HW`...). |
| **21** | `            OR event LIKE 'library cache%'` | Nhánh 3: Hoặc chờ khóa Library Cache (`library cache lock`, `library cache pin`) — hay gặp khi biên dịch package/DDL đụng ứng dụng đang chạy. |
| **22** | `            OR event LIKE 'row cache%'` | Nhánh 4: Hoặc chờ khóa Data Dictionary (`row cache lock`) — hay gặp khi tranh chấp sequence/tablespace/DDL. |
| **23** | `            OR event LIKE 'cursor: pin%'))` | Nhánh 5: Hoặc chờ khóa mutex (`cursor: pin S wait on X`) — hay gặp khi parse/invalidate SQL bão hòa. Các sự kiện không phải lock (như đọc đĩa `db file sequential read`, chờ mạng `SQL*Net`) bị loại bỏ hoàn toàn. |
| **24** | `       \|\| ' ' \|\|` | Nối kết quả đếm thứ 1 và kết quả đếm thứ 2 bằng đúng 1 dấu cách. |
| **25** | `       (SELECT COUNT(*)` | Truy vấn con thứ hai: đếm tổng số giao dịch mở lâu chưa `COMMIT`/`ROLLBACK` (`LONGTX_CNT`). |
| **26** | `        FROM gv$transaction` | Đọc `GV$TRANSACTION` trên toàn cụm RAC (chỉ chứa các giao dịch đang mở thật sự trong RAM/SGA, bảng rất nhỏ nên đếm cực nhanh). |
| **27** | `        WHERE start_date <= SYSDATE - (&2 / 1440))` | Lọc giao dịch có thời điểm bắt đầu (`start_date`) cũ hơn hoặc bằng hiện tại trừ đi `&2` phút (vì 1 ngày = `24 * 60 = 1440` phút, nên `2 / 1440` ngày = đúng 2 phút). Dùng `start_date` kiểu `DATE` chuẩn thay vì parse chuỗi `start_time`. |
| **28** | `FROM dual;` | Ghép 2 scalar subquery trên 1 dòng duy nhất từ bảng giả `DUAL`. |
| **29** | `EXIT;` | Đóng phiên `sqlplus` ngay lập tức (không giữ kết nối tồn đọng trên DB). |

---

## 3. Giải Thích TỪNG DÒNG `non-cdb/diag.sql` (Dòng 1 → 234)

### Phần A — Header, Chính Sách Lỗi, Định Dạng Cột & Thông Tin Node (Dòng 1 → 43)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **1–12** | `-- Script / Purpose / ...` | Khối chú thích mô tả 7 block thu thập cho Non-CDB, chỉ đọc `GV$*`, `V$*`, `DBA_OBJECTS`. |
| **13** | `WHENEVER SQLERROR CONTINUE` | **Điểm thiết kế quan trọng:** Nếu 1 trong 7 block bị lỗi (VD: view hệ thống đang nghẽn hoặc thiếu quyền 1 view), script **KHÔNG dừng ngang** mà vẫn tiếp tục chạy tất cả các block còn lại để cứu tối đa bằng chứng. |
| **14** | `WHENEVER OSERROR EXIT FAILURE` | Nếu lỗi mức OS (hết ổ cứng không ghi được file), thoát ngay lập tức. |
| **15** | `SET VERIFY OFF LINES 340 PAGES 100 TRIMSPOOL ON TAB OFF TIMING ON` | • `VERIFY OFF`: ẩn dòng thay thế `&1`/`&2`.<br>• `LINES 340`: chiều rộng dòng 340 ký tự cho bảng dễ nhìn.<br>• `PAGES 100`: in lại tiêu đề sau mỗi 100 dòng.<br>• `TRIMSPOOL ON`: cắt khoảng trắng thừa cuối mỗi dòng cho nhẹ file log.<br>• `TAB OFF`: dùng khoảng trắng thay phím Tab để không lệch cột.<br>• `TIMING ON`: tự động in dòng `Elapsed: 00:00:00.xx` sau mỗi block để minh bạch thời gian thực thi. |
| **16** | *(dòng trống)* | Ngăn cách đoạn. |
| **17–39** | `COL inst_id FORMAT 999` ... đến `COL sql_text FORMAT A120` | Cố định độ rộng hiển thị của 23 cột để log thẳng hàng như bảng Excel:<br>• `inst_id` (`999`): 3 chữ số.<br>• `username`, `oracle_username` (`A14 TRUNC`): tối đa 14 ký tự.<br>• `osuser`, `process`, `osid` (`A10 TRUNC`): 10 ký tự.<br>• `machine` (`A18 TRUNC`): 18 ký tự.<br>• `program`, `cursor_type` (`A22 TRUNC`): 22 ký tự.<br>• `module` (`A20 TRUNC`): 20 ký tự.<br>• `action`, `client_identifier` (`A16 TRUNC`): 16 ký tự.<br>• `logon_t`, `last_active` (`A14`): định dạng `MM-DD HH24:MI:SS`.<br>• `sql_start` (`A8`): định dạng `HH24:MI:SS`.<br>• `event`, `wait_event_text` (`A30 TRUNC`): 30 ký tự.<br>• `locked_obj` (`A32 TRUNC`): 32 ký tự (`OWNER.TABLE`).<br>• `locked_rowid` (`A18`): chuẩn 18 ký tự của Extended ROWID Oracle.<br>• `tx_flag` (`A8`): `LOCK` hoặc `LONG_TX`.<br>• `cyc` (`A6`): `TRUE` / `FALSE` (vòng lặp deadlock).<br>• `obj_match` (`A3`): `Y` hoặc `N`.<br>• `sql_text` (`A120`): không `TRUNC` — tự xuống dòng để hiển thị **trọn vẹn tới 1,000 ký tự SQL**, không cắt cụt! |
| **40** | *(dòng trống)* | Ngăn cách đoạn. |
| **41** | `SELECT SYSTIMESTAMP, instance_name, host_name,` | Lấy giờ hệ thống DB (đến microsecond + múi giờ `+07:00`), tên instance đang thực thi (`instance_name`), và tên máy chủ (`host_name`). |
| **42** | `       (SELECT cdb FROM v$database) is_cdb` | Kiểm tra xem DB có phải Multitenant không — trên Production Non-CDB cột `IS_CDB` luôn hiện **`NO`** để xác nhận dùng đúng bộ script. |
| **43** | `FROM v$instance;` | Đọc từ `V$INSTANCE` của node nơi phiên monitor kết nối vào. |

---

### Block `[1] SESSIONS` — Xác Định Ai Chặn Ai, App Nào, Trạng Thái & Đúng Dòng `ROWID` (Dòng 45 → 83)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **45** | `PROMPT [1] SESSIONS` | In tiêu đề phân khu `[1] SESSIONS` ra file log. |
| **46** | `SELECT /* LOCKMON_1 */ s.inst_id, s.sid, s.serial#,` | Gắn thẻ `LOCKMON_1`; lấy mã Node RAC (`inst_id`), số phiên (`sid`), và số phiên bản phiên (`serial#` — cần cặp `SID,SERIAL#` để xác định duy nhất phiên nếu sau này DBA cần điều tra/xử lý thủ công). |
| **47** | `       s.blocking_instance bi, s.blocking_session bs,` | Lấy Node (`BI`) và SID (`BS`) của **người chặn trực tiếp** ngay phía trước phiên này. |
| **48** | `       s.final_blocking_instance fbi, s.final_blocking_session fbs,` | Lấy Node (`FBI`) và SID (`FBS`) của **thủ phạm gốc đầu chuỗi**! Ví dụ nếu `A chặn B chặn C` xuyên 2 node thì trên dòng của `C`: `BI/BS = B` còn **`FBI/FBS = A`** → nhìn phát biết ngay thủ phạm gốc. |
| **49** | `       s.username, s.status, s.last_call_et,` | Tên DB user (`username`), trạng thái `ACTIVE` hay `INACTIVE`, và **`last_call_et`** (số giây kể từ lần gần nhất trạng thái chuyển đổi):<br>• Nếu `INACTIVE` + `last_call_et = 180` → app **đứng yên quên `COMMIT` suốt 3 phút**.<br>• Nếu `ACTIVE` + `last_call_et = 180` → câu SQL hiện tại đang chạy dở 3 phút chưa xong. |
| **50** | `       TO_CHAR(s.logon_time, 'MM-DD HH24:MI:SS') logon_t,` | Thời điểm phiên đăng nhập vào DB (giúp phân biệt connection pool mở lâu hay batch job mới chạy). |
| **51** | `       TO_CHAR(s.sql_exec_start, 'HH24:MI:SS') sql_start,` | Thời điểm bắt đầu chạy câu SQL hiện tại (nếu đang `ACTIVE`). |
| **52** | `       s.osuser, s.process, s.machine, s.program, s.module, s.action, s.client_identifier,` | Đầy đủ dấu vết phía ứng dụng để giao cho đội Dev khoanh vùng đúng luồng nghiệp vụ: OS user, PID tiến trình phía app (`process`), tên server app (`machine`), tên chương trình (`program`), tên module/action và mã người dùng/request (`client_identifier`). |
| **53** | `       s.seconds_in_wait wsec, s.event, s.sql_id, s.prev_sql_id,` | Số giây chờ (`wsec`), tên sự kiện chờ (`event`), câu SQL hiện tại (`sql_id`) và câu SQL vừa chạy ngay trước đó (`prev_sql_id`). |
| **54** | `       s.row_wait_obj# rwo,` | Số `OBJECT_ID` của đối tượng mà phiên đang chờ (trường hợp không chờ bảng sẽ là `-1` hoặc `0`). |
| **55** | `       CASE WHEN s.state = 'WAITING' AND s.event LIKE 'enq: TX%' AND s.row_wait_obj# > 0 THEN` | Điều kiện an toàn trước khi dịch tên bảng: chỉ dịch khi phiên đang thực sự chờ khóa dòng `enq: TX%` và `row_wait_obj# > 0`. |
| **56** | `         (SELECT o.owner \|\| '.' \|\| o.object_name FROM dba_objects o WHERE o.object_id = s.row_wait_obj# AND ROWNUM = 1)` | Tra tên `OWNER.TEN_BANG` từ `DBA_OBJECTS` (ăn index `I_OBJ1` cực nhanh, `ROWNUM = 1` đảm bảo scalar subquery không bao giờ lỗi `ORA-01427`). |
| **57** | `       END locked_obj,` | Tên cột kết quả `LOCKED_OBJ` (trả `NULL` với blocker hoặc lock không có `row_wait_obj#`). |
| **58** | `       CASE WHEN s.state = 'WAITING' AND s.event LIKE 'enq: TX - row lock%' AND s.row_wait_obj# > 0 AND s.row_wait_file# > 0 THEN` | **Điều kiện bảo vệ chặt theo tài liệu Oracle 18c:** Các cột `ROW_WAIT_FILE#/BLOCK#/ROW#` chỉ đảm bảo hợp lệ khi phiên đang chờ một giao dịch khác commit/rollback (`enq: TX - row lock%`) và `row_wait_obj# > 0`, `row_wait_file# > 0`. Nhờ dòng này, lock bảng `TM` hay blocker luôn trả `LOCKED_ROWID = NULL`, **không bao giờ dựng nhầm ROWID rác**. |
| **59** | `         (SELECT DBMS_ROWID.ROWID_CREATE(1, NVL(o.data_object_id, s.row_wait_obj#), s.row_wait_file#, s.row_wait_block#, s.row_wait_row#)` | Gọi hàm chuẩn của Oracle dựng lại **chuỗi `ROWID` 18 ký tự** (ví dụ `AAASESAAHAAAACDABQ`) từ 4 tọa độ vật lý. Tham số `1` = định dạng Extended ROWID chuẩn từ Oracle 8i–19c; dùng `NVL(o.data_object_id, s.row_wait_obj#)` vì `ROWID` vật lý dùng `DATA_OBJECT_ID` (sẽ khác `OBJECT_ID` nếu bảng từng `TRUNCATE`/`MOVE`!). Sau sự cố DBA chỉ cần chạy `SELECT * FROM <bảng> WHERE ROWID = '...'` là biết chính xác dòng dữ liệu nào bị khóa! |
| **60** | `          FROM dba_objects o WHERE o.object_id = s.row_wait_obj# AND ROWNUM = 1)` | Lấy `data_object_id` tương ứng từ `DBA_OBJECTS`. |
| **61** | `       END locked_rowid` | Tên cột kết quả `LOCKED_ROWID`. |
| **62** | `FROM (` | Bắt đầu bảng con lọc trùng các phiên. |
| **63** | `  SELECT s.*, ROW_NUMBER() OVER (PARTITION BY s.inst_id, s.sid ORDER BY s.seconds_in_wait DESC) rn` | Đánh số thứ tự `rn = 1, 2...` cho mỗi cặp `(inst_id, sid)` vì 1 phiên vừa có thể là nạn nhân, vừa là blocker trung gian, vừa là `LONG_TX` (xuất hiện ở nhiều nhánh `UNION ALL`). |
| **64** | `  FROM (` | Bắt đầu gộp 4 nhóm phiên bằng `UNION ALL`. |
| **65–71** | `    SELECT * FROM gv$session WHERE state = 'WAITING' AND (blocking_session IS NOT NULL OR event LIKE 'enq:%' OR event LIKE 'library cache%' OR event LIKE 'row cache%' OR event LIKE 'cursor: pin%')` | **Nhánh 1 (Waiters):** Lấy toàn bộ các phiên đang đứng chờ lock/tranh chấp trên mọi node RAC (đồng bộ bộ lọc với `probe.sql`). |
| **72** | `    UNION ALL` | Gộp nhánh 2 (dùng `UNION ALL` nhanh hơn `UNION` vì đã khử trùng bằng `ROW_NUMBER()` ở dòng 63). |
| **73–74** | `    SELECT * FROM gv$session WHERE (inst_id, sid) IN (SELECT blocking_instance, blocking_session FROM gv$session WHERE blocking_session IS NOT NULL)` | **Nhánh 2 (Immediate Blockers):** Lấy thông tin đầy đủ của tất cả các phiên đang chặn trực tiếp ai đó (kể cả khi blocker ở node RAC khác). |
| **75** | `    UNION ALL` | Gộp nhánh 3. |
| **76–77** | `    SELECT * FROM gv$session WHERE (inst_id, sid) IN (SELECT final_blocking_instance, final_blocking_session FROM gv$session WHERE final_blocking_session IS NOT NULL)` | **Nhánh 3 (Final Root Blockers):** Lấy thông tin của thủ phạm gốc đứng đầu chuỗi chờ nhiều tầng. |
| **78** | `    UNION ALL` | Gộp nhánh 4. |
| **79–80** | `    SELECT s.* FROM gv$session s, gv$transaction t WHERE t.inst_id = s.inst_id AND t.addr = s.taddr AND t.start_date <= SYSDATE - (&1 / 1440)` | **Nhánh 4 (`LONG_TX`):** Join `gv$session` với `gv$transaction` qua địa chỉ giao dịch (`t.addr = s.taddr` trên cùng `inst_id`) để lấy các phiên đang mở giao dịch chưa commit `>= &1` phút (2 phút), dù chưa chặn ai. |
| **81–83** | `  ) s` / `) s` / `WHERE s.rn = 1;` | Đóng subquery và chỉ giữ đúng 1 dòng duy nhất (`rn = 1`) cho mỗi `(inst_id, sid)`. |

---

### Block `[2] LOCKS` — Chi Tiết Các Khóa Đang Tranh Chấp Trong `GV$LOCK` (Dòng 85 → 88)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **85** | `PROMPT [2] LOCKS` | In tiêu đề phân khu `[2] LOCKS`. |
| **86** | `SELECT /* LOCKMON_2 */ inst_id, sid, block, type, id1, id2, lmode, request, ctime` | Gắn thẻ `LOCKMON_2`; lấy node, SID, cờ đang chặn (`block`: `1` = chặn trên node đơn, `2` = đang chặn xuyên node trên RAC!), loại khóa (`type`: `TX`, `TM`...), cặp mã định danh tài nguyên bị tranh chấp (`id1`, `id2`), chế độ đang giữ (`lmode`), chế độ đang xin (`request`), và thời gian giữ/chờ khóa tính bằng giây (`ctime`). |
| **87** | `FROM gv$lock` | Đọc bảng khóa toàn cục trên toàn bộ các node RAC (nằm trên RAM/SGA). |
| **88** | `WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0);` | **Lọc thông minh:** Trước tiên tìm đúng các tài nguyên `(type, id1, id2)` đang có người xếp hàng xin khóa (`request > 0`), sau đó lấy **cả người đang giữ lẫn người đang chờ** trên đúng tài nguyên đó. Loại bỏ hàng nghìn dòng lock bình thường không có tranh chấp. |

---

### Block `[3] LOCKED OBJECTS` — Bảng Nào Đang Bị Khóa & Chế Độ Khóa (Dòng 90 → 105)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **90** | `PROMPT [3] LOCKED OBJECTS` | In tiêu đề phân khu `[3] LOCKED OBJECTS`. |
| **91** | `SELECT /* LOCKMON_3 */ l.inst_id, l.session_id sid, l.oracle_username, l.locked_mode, l.object_id,` | Gắn thẻ `LOCKMON_3`; lấy node, SID, user DB đang giữ khóa, mức khóa DML (`locked_mode`, thường là `3` = Row-X hoặc `6` = Exclusive), và `object_id`. |
| **92** | `       (SELECT o.owner \|\| '.' \|\| o.object_name FROM dba_objects o WHERE o.object_id = l.object_id AND ROWNUM = 1) locked_obj` | Dịch `object_id` sang tên bảng dễ đọc `OWNER.TABLE_NAME` từ `DBA_OBJECTS`. |
| **93** | `FROM (` | Bắt đầu gộp 2 nguồn đối tượng bị khóa. |
| **94–98** | `  SELECT inst_id, session_id, oracle_username, locked_mode, object_id FROM gv$locked_object WHERE (inst_id, session_id) IN (SELECT inst_id, sid FROM gv$lock WHERE (type, id1, id2) IN (SELECT type, id1, id2 FROM gv$lock WHERE request > 0))` | **Nhánh 1:** Lấy tất cả các bảng đang bị giữ khóa bởi các phiên nằm trong vụ tranh chấp lock (`gv$lock` có `request > 0`). |
| **99** | `  UNION` | Gộp với nhánh 2 và tự khử trùng (`UNION` có distinct). |
| **100–104** | `  SELECT l.inst_id, l.session_id, l.oracle_username, l.locked_mode, l.object_id FROM gv$locked_object l, gv$session s, gv$transaction t WHERE l.inst_id = s.inst_id AND l.session_id = s.sid AND t.inst_id = s.inst_id AND t.addr = s.taddr AND t.start_date <= SYSDATE - (&1 / 1440)` | **Nhánh 2:** Lấy cả các bảng đang bị giữ khóa bởi giao dịch `LONG_TX >= 2 phút` (dù chưa có ai bị chặn, DBA vẫn thấy ngay giao dịch treo đó đang ôm bảng nào!). |
| **105** | `) l;` | Đóng subquery và kết thúc block `[3]`. |

---

### Block `[4] TRANSACTIONS` — Thời Lượng Giao Dịch & Lượng Undo Chưa Commit (Dòng 107 → 131)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **107** | `PROMPT [4] TRANSACTIONS (LOCK + LONG_TX >= &1 MIN)` | In tiêu đề phân khu `[4]` kèm ngưỡng phút thực tế (VD: `>= 2 MIN`). |
| **108–110** | `SELECT /* LOCKMON_4 */ inst_id, sid, username, status, last_call_et, tx_min, start_time, used_ublk, used_urec, MIN(tx_flag) tx_flag, machine, module, sql_id, prev_sql_id` | Gắn thẻ `LOCKMON_4`; hiển thị thời lượng mở giao dịch (`tx_min`), thời điểm mở (`start_time`), số block Undo đã dùng (`used_ublk`) và số bản ghi thay đổi trong Undo (`used_urec` — số này càng lớn thì nếu kill/rollback càng lâu!). `MIN(tx_flag)` gộp nhãn: nếu 1 giao dịch vừa dính `LOCK` vừa dính `LONG_TX` thì `'LOCK' < 'LONG_TX'` nên hiện `'LOCK'` và không bị lặp 2 dòng. |
| **111** | `FROM (` | Bắt đầu gộp 2 nhánh giao dịch. |
| **112–115** | `  SELECT s.inst_id, s.sid, s.username, s.status, s.last_call_et, ROUND((SYSDATE - t.start_date) * 1440, 1) tx_min, t.start_time, t.used_ublk, t.used_urec, 'LOCK' tx_flag, s.machine, s.module, s.sql_id, s.prev_sql_id` | Tính số phút mở giao dịch làm tròn 1 số lẻ: `(SYSDATE - t.start_date) * 1440`, gắn cờ `'LOCK'`. |
| **116–119** | `  FROM gv$transaction t, gv$session s WHERE t.inst_id = s.inst_id AND t.addr = s.taddr AND (s.inst_id, s.sid) IN (SELECT inst_id, sid FROM gv$lock WHERE ... request > 0)` | **Nhánh 1:** Các giao dịch thuộc các phiên đang tham gia vụ chặn lock. |
| **120** | `  UNION ALL` | Gộp nhánh 2. |
| **121–128** | `  SELECT ... 'LONG_TX' tx_flag ... FROM gv$transaction t, gv$session s WHERE t.inst_id = s.inst_id AND t.addr = s.taddr AND t.start_date <= SYSDATE - (&1 / 1440)` | **Nhánh 2:** Các giao dịch đang mở `>= &1` phút (2 phút), gắn cờ `'LONG_TX'`. |
| **129–130** | `)` / `GROUP BY inst_id, sid, username, status, last_call_et, tx_min, start_time, used_ublk, used_urec, machine, module, sql_id, prev_sql_id` | Gộp trùng các phiên xuất hiện ở cả 2 nhánh (kết hợp với `MIN(tx_flag)` ở dòng 110). |
| **131** | `ORDER BY tx_min DESC;` | Sắp xếp giao dịch mở **lâu nhất lên đầu tiên**. |

---

### Block `[5] BLOCKER OPEN CURSORS` — Truy Tìm Câu DML Gây Lock Kể Cả Khi Bị Che Khuất (Dòng 133 → 196)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **133** | `PROMPT [5] BLOCKER OPEN CURSORS (TOP &2 PER BLOCKER, PER-BLOCKER OBJECT-MATCH + DML + RECENCY)` | In tiêu đề phân khu `[5]` kèm giới hạn Top `&2` (30 cursor/blocker). |
| **134–135** | `SELECT /* LOCKMON_5 */ inst_id, sid, sql_id, cursor_type, cmd_type, obj_match, last_active, sql_text` / `FROM (` | Gắn thẻ `LOCKMON_5`; chọn đúng 8 cột quan trọng nhất cho DBA đọc nhanh. |
| **136** | `  WITH locked_objs AS (` | **CTE thứ 1 (`locked_objs`):** Lập danh sách các bảng mà **từng blocker cụ thể** đang giữ khóa. |
| **137** | `    SELECT /*+ INLINE */ DISTINCT l.inst_id, l.session_id sid,` | Hint `/*+ INLINE */` báo bộ tối ưu Oracle không ghi bảng tạm ra disk/temp mà chạy nội tuyến trong RAM; giữ cặp `(inst_id, sid)` để **cô lập bảng khóa theo từng blocker riêng biệt** (tránh nhầm giữa Blocker A và Blocker B khi xảy ra 2 vụ lock song song). |
| **138** | `           (SELECT o.object_name FROM dba_objects o WHERE o.object_id = l.object_id AND ROWNUM = 1) obj_name` | Lấy tên bảng (`OBJECT_NAME`, VD: `ACCOUNTS`) từ `DBA_OBJECTS`. |
| **139–144** | `    FROM gv$locked_object l WHERE (l.inst_id, l.session_id) IN (SELECT final_blocking_instance, final_blocking_session ... UNION SELECT s.inst_id, s.sid FROM gv$session s, gv$transaction t WHERE ... <= SYSDATE - (&1 / 1440))` | Chỉ lấy các bảng đang bị khóa bởi **Final Root Blocker** hoặc phiên **`LONG_TX >= 2 phút`**. |
| **145** | `  ),` | Kết thúc CTE `locked_objs`. |
| **146** | `  oc_sql AS (` | **CTE thứ 2 (`oc_sql`):** Gom danh sách cursor đang mở của blocker rồi ghép lấy toàn văn SQL + loại lệnh (`command_type`). |
| **147–151** | `    SELECT oc.inst_id, oc.sid, oc.sql_id, MAX(oc.cursor_type) cursor_type, MAX(q.command_type) cmd_type, MAX(NVL(oc.last_sql_active_time, q.last_active_time)) last_act_dt, MAX(NVL(q.sql_text, oc.oc_text)) sql_text` | • `MAX(q.command_type)`: lấy mã loại lệnh từ `gv$sql` (vì `gv$open_cursor` không có cột này).<br>• `NVL(oc.last_sql_active_time, q.last_active_time)`: lấy thời điểm câu lệnh chạy gần nhất (ưu tiên giờ trên phiên, fallback sang giờ trên shared pool).<br>• `NVL(q.sql_text, oc.oc_text)`: lấy đủ 1,000 ký tự `sql_text` từ `gv$sql` (nếu đã bị đẩy khỏi shared pool thì lấy tạm 60 ký tự từ `gv$open_cursor`). |
| **152–157** | `    FROM ( SELECT inst_id, sid, sql_id, MAX(cursor_type) cursor_type, MAX(last_sql_active_time) last_sql_active_time, MAX(sql_text) oc_text FROM gv$open_cursor` | **Tối ưu CPU cực quan trọng:** Lọc và gộp gọn `gv$open_cursor` trước (chỉ còn vài chục dòng của riêng blocker) rồi mới join sang `gv$sql` theo `(inst_id, sql_id)` ở dòng 166–167 — **KHÔNG quét hay `GROUP BY` toàn bộ `GV$SQL` của Shared Pool!** |
| **158–162** | `      WHERE (inst_id, sid) IN (final blockers UNION LONG_TX)` | Chỉ quét cursor của đúng các Final Blocker và phiên `LONG_TX`. |
| **163** | `        AND cursor_type NOT IN ('OPEN-RECURSIVE', 'DICTIONARY LOOKUP CURSOR CACHED', 'BUNDLE DICTIONARY LOOKUP CACHED')` | Loại bỏ các cursor nội bộ của từ điển dữ liệu Oracle (recursive SQL), **nhưng VẪN GIỮ** `OPEN`, `OPEN-PL/SQL`, `PL/SQL CURSOR CACHED`, `SESSION CURSOR CACHED` (nơi chứa câu `UPDATE/DELETE` thật sự của app & stored procedure!). |
| **164–165** | `      GROUP BY inst_id, sid, sql_id` / `    ) oc, gv$sql q` | Khử trùng nếu 1 session mở cùng 1 `sql_id` nhiều lần, rồi nối với `gv$sql`. |
| **166–167** | `    WHERE oc.inst_id = q.inst_id(+)` / `      AND oc.sql_id  = q.sql_id(+)` | `LEFT OUTER JOIN (+)` theo đúng `inst_id` và `sql_id`: kể cả khi 1 cursor không còn dòng tương ứng trong `gv$sql` thì vẫn không bị mất dòng cursor đó. |
| **168–169** | `    GROUP BY oc.inst_id, oc.sid, oc.sql_id` / `  )` | Gộp nếu 1 `sql_id` có nhiều child cursor trong `gv$sql`, kết thúc CTE `oc_sql`. |
| **170** | `  SELECT os.inst_id, os.sid, os.sql_id, os.cursor_type, os.cmd_type,` | Lấy các cột chuẩn bị chấm điểm & xếp hạng. |
| **171–176** | `         CASE WHEN EXISTS ( SELECT 1 FROM locked_objs lo WHERE lo.inst_id = os.inst_id AND lo.sid = os.sid AND lo.obj_name IS NOT NULL AND UPPER(os.sql_text) LIKE '%' \|\| UPPER(lo.obj_name) \|\| '%' ) THEN 'Y' ELSE 'N' END obj_match,` | Đánh dấu **`OBJ = Y`** nếu nội dung câu SQL (không phân biệt hoa/thường) có chứa tên bảng mà **chính blocker `(os.inst_id, os.sid)` đó** đang khóa. Nhờ điều kiện `lo.inst_id = os.inst_id AND lo.sid = os.sid`, blocker nào chỉ so khớp với bảng của blocker đó! |
| **177–178** | `         TO_CHAR(os.last_act_dt, 'MM-DD HH24:MI:SS') last_active, os.sql_text,` | Định dạng giờ chạy gần nhất và toàn văn SQL. |
| **179–181** | `         ROW_NUMBER() OVER ( PARTITION BY os.inst_id, os.sid ORDER BY` | Xếp hạng **riêng cho từng blocker** (`PARTITION BY inst_id, sid`) theo 3 tầng ưu tiên: |
| **182–188** | `           CASE WHEN EXISTS (...khớp tên bảng của chính blocker...) AND (os.cmd_type IN (2, 6, 7, 26, 47, 189) OR UPPER(os.sql_text) LIKE '%FOR UPDATE%') THEN 1` | **Hạng 1 (đẩy thẳng lên dòng #1):** Khớp đúng bảng đang bị khóa **VÀ** là lệnh có thể sinh lock (`2=INSERT`, `6=UPDATE`, `7=DELETE`, `26=LOCK TABLE`, `47=PL/SQL`, `189=MERGE`, hoặc `SELECT ... FOR UPDATE`). Bắt được cả câu mở đầu bằng `/* comment */`, `/*+ hint */`, hay `WITH ...` (vì lọc bằng `command_type` của Oracle parser chứ không so chuỗi đầu câu!). |
| **189** | `                WHEN os.cmd_type IN (2, 6, 7, 26, 47, 189) OR UPPER(os.sql_text) LIKE '%FOR UPDATE%' THEN 2` | **Hạng 2:** Các câu DML / PL/SQL / `FOR UPDATE` khác (ví dụ gọi Stored Procedure mà tên bảng nằm bên trong thân procedure). |
| **190** | `                ELSE 3 END,` | **Hạng 3:** Các câu `SELECT` thông thường (bị đẩy xuống cuối danh sách). |
| **191** | `           os.last_act_dt DESC NULLS LAST,` | Trong cùng hạng ưu tiên, câu **vừa chạy gần nhất** được xếp lên trên cùng. |
| **192–194** | `           os.sql_id ) rn` / `  FROM oc_sql os` | Nếu trùng cả giờ thì sắp ổn định theo `sql_id`. |
| **195–196** | `)` / `WHERE rn <= &2;` | Cắt lấy đúng **Top `&2`** (mặc định 30 cursor) cho mỗi blocker. |

---

### Block `[6] SQL TEXT` — Toàn Văn SQL Hiện Tại & Trước Đó Của Mọi Phiên Liên Quan (Dòng 198 → 225)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **198** | `PROMPT [6] SQL TEXT (WAITERS + BLOCKERS + LONG_TX)` | In tiêu đề phân khu `[6] SQL TEXT`. |
| **199–200** | `SELECT /* LOCKMON_6 */ s.inst_id, s.sid, q.sql_id, q.command_type cmd_type, q.sql_text` / `FROM (` | Gắn thẻ `LOCKMON_6`; in toàn văn SQL kèm mã loại lệnh cho tất cả các phiên liên quan. |
| **201–203** | Nhánh 1 & 2: `sql_id` và `prev_sql_id` của **Waiters** (`blocking_session IS NOT NULL`) | Lấy cả câu đang bị đứng chờ và câu vừa chạy trước đó của nạn nhân. |
| **204–209** | Nhánh 3 & 4: `sql_id` và `prev_sql_id` của **Immediate Blockers** | Lấy cả câu hiện tại và câu trước đó của người chặn trực tiếp. |
| **210–215** | Nhánh 5 & 6: `sql_id` và `prev_sql_id` của **Final Root Blockers** | Lấy cả câu hiện tại và câu trước đó của thủ phạm gốc đầu chuỗi. |
| **216–221** | Nhánh 7 & 8: `sql_id` và `prev_sql_id` của **`LONG_TX >= &1` phút** | Lấy cả câu hiện tại và câu trước đó của các giao dịch mở lâu chưa commit. |
| **222–224** | `) s, gv$sql q WHERE s.inst_id = q.inst_id AND s.sql_id = q.sql_id` | Tra toàn văn từ `gv$sql` đúng trên instance chứa phiên đó (`s.inst_id = q.inst_id`). |
| **225** | `GROUP BY s.inst_id, s.sid, q.sql_id, q.command_type, q.sql_text;` | Gộp trùng nếu 1 `sql_id` có nhiều child cursor trong `gv$sql`. |

---

### Block `[7] WAIT CHAINS` & Dấu Kết Thúc Toàn Vẹn (Dòng 227 → 234)

| Dòng | Code nguyên văn | Giải thích chính xác |
|---:|---|---|
| **227** | `PROMPT [7] WAIT CHAINS` | In tiêu đề phân khu `[7] WAIT CHAINS`. **Chủ đích đặt cuối cùng** để nếu DB nghẽn quá nặng làm `V$WAIT_CHAINS` chậm/timeout 30s thì toàn bộ `[1]`–`[6]` đã ghi xong an toàn! |
| **228–229** | `SELECT /* LOCKMON_7 */ chain_id, chain_is_cycle cyc, instance, sid, osid, blocker_instance bi, blocker_sid bs, num_waiters, in_wait_secs, wait_event_text` | Gắn thẻ `LOCKMON_7`; lấy mã chuỗi chờ (`chain_id`), cờ phát hiện vòng lặp deadlock (`cyc`: `TRUE`/`FALSE`), node/SID/OS PID của phiên, node/SID người chặn, tổng số phiên đang bị kẹt phía sau (`num_waiters`), thời gian chờ và tên sự kiện chờ. |
| **230** | `FROM v$wait_chains` | View hệ thống tích hợp sẵn trong Oracle (tự tổng hợp chuỗi chờ xuyên tất cả các node RAC dù tên là `V$` chứ không có chữ `G`). |
| **231** | `WHERE num_waiters > 0 OR blocker_sid IS NOT NULL;` | Chỉ lấy các phiên đang chặn người khác (`num_waiters > 0`) hoặc đang bị người khác chặn (`blocker_sid IS NOT NULL`). |
| **232** | *(dòng trống)* | Ngăn cách đoạn. |
| **233** | `PROMPT === DIAG_COMPLETE ===` | In dòng đánh dấu chuẩn ở cuối file. Dòng 78 của `mon.sh` dò đúng chuỗi này để xác nhận file log thu thập hoàn chỉnh, không bị cắt ngang giữa chừng. |
| **234** | `EXIT;` | Đóng phiên `sqlplus` ngay lập tức và trả mã thoát `0` về cho `mon.sh`. |

---

## 4. Từ Điển Tra Nhanh Khi Khách Hàng Chỉ Vào Bất Kỳ Chữ / Con Số Nào Trên Màn Hình

### 4.1. Danh sách đúng 10 View Oracle được cấp quyền `SELECT` (100% không đụng bảng nghiệp vụ)
| # | View Oracle | Vị trí lưu | Mục đích trong script | Có thuộc Diagnostics Pack? |
|---:|---|---|---|---|
| 1 | `V$INSTANCE` | RAM (SGA) | Lấy tên instance, hostname đang chụp log | **Không** |
| 2 | `V$DATABASE` | Controlfile/SGA | Xác nhận `CDB = NO` (Non-CDB) | **Không** |
| 3 | `V$WAIT_CHAINS` | RAM (SGA) | Vẽ chuỗi chờ đa tầng xuyên RAC ở block `[7]` | **Không** *(không liệt kê trong Diagnostics Pack của Oracle 18c Licensing)* |
| 4 | `GV$SESSION` | RAM (SGA) | Quét trạng thái chờ, blocker, app/module, tọa độ `ROW_WAIT_*` | **Không** |
| 5 | `GV$LOCK` | RAM (SGA) | Xem loại khóa (`TX`/`TM`), `LMODE`/`REQUEST`, `BLOCK`, `CTIME` | **Không** |
| 6 | `GV$LOCKED_OBJECT` | RAM (SGA) | Xem phiên nào đang giữ khóa trên `OBJECT_ID` nào | **Không** |
| 7 | `GV$TRANSACTION` | RAM (SGA) | Xem giao dịch mở lâu `LONG_TX`, giờ mở, `USED_UBLK`/`USED_UREC` | **Không** |
| 8 | `GV$OPEN_CURSOR` | RAM (SGA) | Xem danh sách cursor đang mở/cached của blocker để tìm DML bị che | **Không** |
| 9 | `GV$SQL` | RAM (Shared Pool) | Lấy toàn văn `SQL_TEXT` (1,000 ký tự) và `COMMAND_TYPE` | **Không** |
| 10 | `DBA_OBJECTS` | Data Dictionary (cache) | Dịch `OBJECT_ID` → `OWNER.TABLE_NAME` và lấy `DATA_OBJECT_ID` dựng `ROWID` | **Không** |

### 4.2. Giải mã các con số `LMODE` / `REQUEST` / `LOCKED_MODE` (0 → 6)
| Số | Tên chế độ khóa | Ý nghĩa thực tế khi gặp trong log |
|---:|---|---|
| **0** | None | Chưa giữ / không xin khóa |
| **1** | Null (`NULL`) | Khóa rỗng |
| **2** | Row-S (`SS` — Sub-Share) | Khóa chia sẻ mức dòng (VD: `SELECT ... FOR UPDATE`) |
| **3** | Row-X (`SX` — Sub-Exclusive) | Khóa mức bảng tiêu chuẩn khi chạy `INSERT / UPDATE / DELETE` (cho phép người khác sửa dòng khác cùng bảng) |
| **4** | Share (`S`) | Hay gặp ở **`TX REQUEST = 4`** (đụng Unique/PK index, ITL slot, hoặc Bitmap index) hoặc **`TM REQUEST = 4`** (**thiếu Index trên Foreign Key** khi xóa/sửa bảng cha!) |
| **5** | S/Row-X (`SSX`) | Khóa chia sẻ + Row-X (hay gặp ở `TM` khi thiếu FK index kết hợp DML) |
| **6** | Exclusive (`X`) | Khóa độc quyền: **`TX LMODE=6 / REQUEST=6`** = 2 phiên đụng đúng 1 dòng dữ liệu; **`TM REQUEST=6`** = DDL (`ALTER TABLE`, `TRUNCATE`) hoặc `LOCK TABLE ... IN EXCLUSIVE MODE` |

### 4.3. Giải mã cột `CMD_TYPE` (`COMMAND_TYPE` trong block `[5]` & `[6]`)
| Mã số | Loại câu lệnh SQL | Ghi chú |
|---:|---|---|
| **2** | `INSERT` | Có thể sinh lock (`TX` đụng PK/Unique hoặc `TM` thiếu FK index) |
| **3** | `SELECT` | Chỉ đẩy lên hạng 1 nếu có `FOR UPDATE`; `SELECT` thường xuống hạng 3 |
| **6** | `UPDATE` | Nguyên nhân phổ biến nhất gây `enq: TX - row lock contention` |
| **7** | `DELETE` | Gây `TX` row lock hoặc `TM` lock nếu thiếu FK index |
| **26** | `LOCK TABLE` | Khóa bảng tường minh (`TM`) |
| **47** | `PL/SQL EXECUTE` | Gọi Stored Procedure / Anonymous Block (có thể chứa DML bên trong) |
| **189** | `MERGE` | Câu lệnh `MERGE INTO` (vừa insert vừa update) |

### 4.4. Giải mã cột `BLOCK` trong `GV$LOCK` (block `[2]`)
- `BLOCK = 0`: Không chặn ai (thường là phiên đang đợi `REQUEST > 0`).
- `BLOCK = 1`: Đang chặn phiên khác (trên cấu hình single-instance).
- `BLOCK = 2`: **Đang giữ khóa ở mức toàn cục RAC** (có khả năng đang chặn phiên ở node RAC khác — rất hay thấy trên RAC 2-node!).

### 4.5. Giải mã 5 tham số của `DBMS_ROWID.ROWID_CREATE(1, data_object_id, file#, block#, row#)`
1. **`1` (`rowid_type`)**: Kiểu **Extended ROWID** (chuẩn 18 ký tự của Oracle từ bản 8i đến 19c; `0` là Restricted ROWID kiểu Oracle 7 cũ).
2. **`NVL(o.data_object_id, s.row_wait_obj#)` (`object_number`)**: Mã segment vật lý của bảng (phải dùng `data_object_id` chứ không chỉ `object_id` vì sau `TRUNCATE`/`ALTER TABLE MOVE`, `data_object_id` thay đổi).
3. **`s.row_wait_file#` (`relative_fno`)**: Số hiệu file dữ liệu tương đối chứa dòng bị khóa.
4. **`s.row_wait_block#` (`block_number`)**: Số hiệu block chứa dòng bị khóa.
5. **`s.row_wait_row#` (`row_number`)**: Vị trí dòng bên trong block đó.
→ Sau sự cố, DBA chỉ cần chạy `SELECT * FROM <OWNER.TABLE> WHERE ROWID = '<LOCKED_ROWID>';` để thấy ngay bản ghi đang tranh chấp (100% chỉ đọc).

---

## 5. 10 Câu Hỏi Hóc Búa Nhất Khách Hàng Hay Hỏi & Cách Trả Lời Trực Diện

1. **Hỏi: Script có chạy lệnh nào thay đổi dữ liệu hay kill session của ứng dụng không?**
   - **Đáp:** Tuyệt đối **không**. 100% câu lệnh chỉ là `SELECT` bằng user Read-Only `mon_lock_ro` (không có quyền `ALTER SYSTEM`, không có quyền `INSERT/UPDATE/DELETE`, thậm chí không `SELECT` được bảng nghiệp vụ). Ở mức OS cũng chỉ dùng `timeout` gửi `SIGTERM` ngắt êm phiên `sqlplus` của chính monitor, không có `kill -9`.
2. **Hỏi: Chạy mỗi 15 giây có làm tăng tải CPU/I/O trên Production không?**
   - **Đáp:** Bình thường mỗi 15 giây chỉ chạy đúng 1 câu `probe.sql` đọc trên RAM (SGA). Kết quả đo thực tế trên Lab RAC 2-node Non-CDB nạp 2 triệu dòng + 4 luồng OLTP nền: `probe.sql` chỉ mất **`~4 ms` DB CPU (`10 ms` elapsed), `0 DISK_READS`**. Chỉ khi có lock chờ `>= 15s` hoặc giao dịch mở `>= 2 phút` mới chạy `diag.sql` (`~0.9s` DB CPU). Ngoài ra đã có `flock -n` chặn chạy chồng và `timeout` 10s/30s.
3. **Hỏi: Tại sao đặt `LONG_TX_MIN = 2` phút và `LONG_TX_COOLDOWN_SEC = 180` giây?**
   - **Đáp:** Để bắt sớm các giao dịch mở lâu `2–3 phút` chưa commit ngay cả trước khi gây nghẽn dây chuyền; còn cooldown `180s` (3 phút) đảm bảo không spam file log mỗi 15 giây khi giao dịch đó chưa gây chặn ai. Nếu muốn đổi thành `3` hay `5` phút thì chỉ cần truyền biến môi trường `LONG_TX_MIN=3` ngay trên dòng `crontab` mà không phải sửa code.
4. **Hỏi: Có lưu mật khẩu chữ thường trên server không? Tạo Oracle Wallet có ảnh hưởng tới file `sqlnet.ora`/`tnsnames.ora` của DB khách hàng không?**
   - **Đáp:** Không lưu mật khẩu chữ thường; mật khẩu nằm trong file mã hóa `cwallet.sso` (`chmod 600`). Script đặt thư mục Wallet riêng biệt (`$DIR/wallet`) và `export TNS_ADMIN="$WALLET_DIR"` cục bộ bên trong tiến trình monitor nên **0% đụng chạm** file cấu hình mạng của hệ thống. Nếu thiếu/hỏng file Wallet, script tự dừng ngay (`WALLET_FAIL`, Fail-Closed), không bao giờ fallback về `/ as sysdba`.
5. **Hỏi: Chạy liên tục như vậy có sinh hàng nghìn file `.aud` làm đầy thư mục `adump` không?**
   - **Đáp:** **Không.** File `.aud` trong `adump` chỉ sinh ra khi đăng nhập bằng đặc quyền `SYSDBA/SYSOPER`. Vì script dùng user thường Read-Only qua Wallet (`IS_DBA = FALSE`), kiểm chứng trực tiếp trên cả 2 node RAC ghi nhận **đúng `0` file `.aud`** phát sinh từ monitor.
6. **Hỏi: File log sinh ra có làm đầy ổ cứng server không?**
   - **Đáp:** Đã khóa chặn 2 lớp: (1) `find ... -mtime +7 -delete` tự động xóa toàn bộ file `lock_*.log*` cũ quá 7 ngày; (2) `monitor.log` vượt `5 MB` tự xoay vòng sang `monitor.log.1` (tổng không quá `10 MB`). Mọi file tạo ra đều có quyền `600` (`umask 077`).
7. **Hỏi: Dùng trên Oracle 18c SE2 có vi phạm bản quyền Diagnostics Pack / Tuning Pack không?**
   - **Đáp:** **Không.** Script không đụng bất kỳ view nào thuộc Diagnostics/Tuning Pack (`V$ACTIVE_SESSION_HISTORY`, `DBA_HIST_*`, AWR/ADDM). `V$WAIT_CHAINS` không nằm trong danh sách view/API yêu cầu Diagnostics Pack của Oracle 18c (kiểm tra bổ trợ trên Lab `control_management_pack_access = NONE` cho `DETECTED_USAGES = 0`). Nếu khách hàng muốn thận trọng tuyệt đối có thể tắt riêng block `[7]` mà vẫn giữ nguyên `[1]`–`[6]`.
8. **Hỏi: Cài trên 1 node thì khi Node 1 bảo trì hoặc sự cố sẽ thế nào? Gỡ bỏ mất bao lâu?**
   - **Đáp:** Cài sẵn bộ script + Wallet bên Node 2 (chưa bật `crontab`). Khi Node 1 bảo trì chỉ cần bật 1 dòng `crontab` bên Node 2 (truyền `ORACLE_SID=<SID_NODE2>`). Khi cần gỡ bỏ (rollback), chỉ comment `#` 1 dòng `crontab` là dừng hẳn trong `< 5 giây`, 0 downtime.
9. **Hỏi: Nếu một lock chỉ kéo dài 10–25 giây hoặc xảy ra Deadlock `ORA-00060` thì script có bắt được 100% không?**
   - **Đáp (nói thẳng minh bạch):** Không đảm bảo 100% với lock ngắn `< 30 giây` (vì chu kỳ quét 15s + ngưỡng chờ 15s; lock `>= 30s` đảm bảo 100% bị bắt). Với Deadlock `ORA-00060`, Oracle tự cắt sau `~3 giây` nên cần đối chiếu thêm `alert.log` và file `.trc` trên tất cả các node RAC.
10. **Hỏi: Cột `OBJ = Y` trong `[5]` có khẳng định 100% đó là câu SQL duy nhất gây lock không?**
    - **Đáp (nói thẳng minh bạch):** Đây là cơ chế xếp hạng ưu tiên các câu DML ứng viên đúng bảng + chạy gần nhất để DBA đối chiếu cùng `LOCKED_ROWID`. Trong Oracle (`GV$*`), nếu 1 blocker chạy 2 câu `UPDATE` khác nhau lên cùng 1 bảng thì cả 2 đều được đẩy lên đầu (`OBJ = Y`) để đối chiếu; còn nếu app chạy DML ad-hoc rồi đóng hẳn cursor khỏi `GV$OPEN_CURSOR` thì `[1]`–`[4]` vẫn giữ chắc session thủ phạm, app/module, bảng, dòng `ROWID` và giờ mở giao dịch.
