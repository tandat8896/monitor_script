# Oracle 18c SE2 RAC — Lightweight Read-Only Lock Monitor

Giải pháp giám sát và thu thập bằng chứng Lock / Wait Chain cho **Oracle 18c Standard Edition 2 (SE2) RAC** (không sử dụng ASH / AWR / Diagnostics Pack, tuân thủ 100% license SE2, chỉ cài trên **01 node RAC**).

## Cấu trúc thư mục
- [`mon.sh`](mon.sh) *(39 dòng)* — Script Bash chạy qua `crontab` (chu kỳ 15s/lần), có `umask 077`, `flock -n -o`, `timeout 10/30` (chỉ `SIGTERM`, không `SIGKILL`), `sqlplus -s -L`, ghi log `OK / FAIL / PROBE_FAIL`, tự xoay vòng `monitor.log > 5MB` và dọn `lock_*.log*` quá 7 ngày.
- [`probe.sql`](probe.sql) *(13 dòng)* — Câu truy vấn nhẹ quét `GV$SESSION` (`state = 'WAITING'`, `wait_time_micro >= 15000000`, bắt `blocking_session`, `enq:%`, `library cache%`, `row cache%`, `cursor: pin%`).
- [`diag.sql`](diag.sql) *(108 dòng)* — Thu thập 7 nhóm bằng chứng chỉ đọc (`[1] SESSIONS` kèm `FBI/FBS` & `row_wait_*`, `[2] LOCKS`, `[3] LOCKED OBJECTS`, `[4] TRANSACTIONS`, `[5] BLOCKER OPEN CURSORS` ưu tiên DML top 30/blocker, `[6] SQL TEXT`, `[7] WAIT CHAINS` kèm `CHAIN_ID` & `CHAIN_IS_CYCLE`).
- [`outputs/SOAK_5H_STORED_PROC_REPORT.md`](outputs/SOAK_5H_STORED_PROC_REPORT.md) — Báo cáo Soak Test 5 giờ với 5 kịch bản Stored Procedure tải tăng dần (kèm bảng tích lũy cộng dồn & biểu đồ Mermaid).
- [`outputs/regression_evidence.txt`](outputs/regression_evidence.txt) — Bằng chứng Regression Test 5 kịch bản (`TM Enqueue`, Multi-Blocker, `UL Enqueue DBMS_LOCK`, `ORA-00060` GES Deadlock, và 3 `DBMS_SCHEDULER` batch jobs đụng nhau).
- [`outputs/sample_lock_output_h5_storm.log`](outputs/sample_lock_output_h5_storm.log) — File log thực tế chụp tự động từ kịch bản bão lock liên tầng 3 cấp (H5).

## Kết quả kiểm chứng tóm tắt (Soak Test 5 giờ trên Oracle 18c SE2 RAC 2-node)
- **Độ tin cậy:** `1,206` lượt quét `probe.sql` + **`63/63` lượt bắt lock `OK`**, **`0 FAIL`**, **`0` lỗi `ORA-/SP2-`**, quyền log chuẩn `600`.
- **Hiệu năng & Tác động:** **`DISK_READS = 0`** xuyên suốt toàn bộ `1,654` lượt thực thi SQL; `probe.sql` trung bình **`6.7 ms`** (`3.2 ms` DB CPU ≈ **`0.021%`** của 1 CPU core); `diag.sql` chỉ **`~0.23s`** (`166–190 ms` DB CPU) và chỉ chạy khi có lock `>= 15s`.
- **Tài nguyên OS & ASM:** `rac18n1` CPU Idle ổn định `89%–93%`, RAM không rò rỉ, ASM `+DATA` / `+FRA` hao hụt `0 MB`, `logs/` 5 giờ chỉ `748 KB`, `adump` tăng tuyến tính `~284 files/giờ` (`+7 MB` / 5 giờ).

## Hướng dẫn triển khai nhanh (user `oracle`, trên 01 node RAC)

### 1. Xác định `ORACLE_SID` & `ORACLE_HOME`
```bash
ps -ef | grep ora_pmon_ | grep -v grep
srvctl config database
srvctl config database -d <DB_NAME> | grep "Oracle home"
df -h /home/oracle
```

### 2. Cài đặt 3 file script & cấu hình biến môi trường
```bash
mkdir -p /home/oracle/monitor_script && chmod 700 /home/oracle/monitor_script
cp mon.sh probe.sql diag.sql /home/oracle/monitor_script/
# Chỉnh đúng ORACLE_SID và ORACLE_HOME ở dòng 3-4 trong /home/oracle/monitor_script/mon.sh
```

### 3. Chạy thử kiểm chứng (Dry-run) trước khi bật cron
```bash
bash -n /home/oracle/monitor_script/mon.sh
time sqlplus -s -L "/ as sysdba" @/home/oracle/monitor_script/probe.sql
time sqlplus -s -L "/ as sysdba" @/home/oracle/monitor_script/diag.sql
```

### 4. Kích hoạt & dừng `crontab` (01 dòng duy nhất)
```bash
crontab -e
# Bật:
* * * * * bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1

# Dừng (Rollback < 5 giây): mở crontab -e, thêm dấu # đầu dòng rồi lưu lại
```

### 5. Kiểm chứng tải thực tế của script trên DB (`GV$SQL`)
```sql
SET LINES 220 PAGES 50 TAB OFF
COL sql_txt FORMAT A50 TRUNC
SELECT inst_id, sql_id, executions,
       ROUND(elapsed_time/GREATEST(executions,1)/1000, 1) avg_ms,
       ROUND(cpu_time/GREATEST(executions,1)/1000, 1) cpu_ms,
       disk_reads, buffer_gets, SUBSTR(sql_text, 1, 50) sql_txt
FROM gv$sql
WHERE sql_text LIKE 'SELECT /* LOCKMON\_%' ESCAPE '\'
  AND executions > 0
ORDER BY sql_txt;
```
