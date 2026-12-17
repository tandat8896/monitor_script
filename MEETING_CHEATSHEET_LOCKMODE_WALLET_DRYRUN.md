# Cẩm Nang Họp Nhanh — Lock Mode, Wallet/Crontab, An Toàn Môi Trường & Cách Dry-Run Trên Production

> **Mục đích:** Tóm gọn 5 câu hỏi trọng tâm khách hàng/DBA hay xoáy sâu nhất trong cuộc họp — mở đúng 1 file này là trả lời trôi chảy mọi câu hỏi!

---

## 1. Script Bắt Lock Mode Thế Nào? (Đọc Log Trong 5 Giây)

Script bắt **Lock Mode** ở đúng **2 block** trong [`non-cdb/diag.sql`](non-cdb/diag.sql):

### 1.1. Lấy từ 2 view hệ thống (100% RAM/SGA)
- **Block `[2] LOCKS` (dòng 86–88, từ `GV$LOCK`):**
  - Lọc các tài nguyên `(type, id1, id2)` đang có người xếp hàng chờ (`request > 0`), lấy đủ **cả người đang giữ lẫn người đang chờ**:
    - **`LMODE`**: chế độ khóa phiên đó **đang giữ** (Blocker có `LMODE > 0`, `REQUEST = 0`, `BLOCK = 1` hoặc `2`).
    - **`REQUEST`**: chế độ khóa phiên đó **đang xin nhưng bị chặn** (Waiter có `LMODE = 0`, `REQUEST > 0`).
    - **`BLOCK`**: `0` = không chặn ai; `1` = chặn trên node đơn; **`2` = đang giữ khóa toàn cục trên RAC** (có thể chặn phiên ở node RAC khác).
- **Block `[3] LOCKED OBJECTS` (dòng 91–105, từ `GV$LOCKED_OBJECT`):**
  - Lấy cột **`LOCKED_MODE`** (chế độ khóa DML trên từng bảng cụ thể) cho **cả vụ chặn lock lẫn giao dịch `LONG_TX >= 2 phút`** dù chưa có ai chờ.

### 1.2. Bảng dịch nhanh các con số Lock Mode (`0 → 6`)
| Số | Tên Mode | Khi thấy trong log nghĩa là gì? |
|---:|---|---|
| **0** | None | Không giữ / không xin khóa |
| **1** | Null | Khóa rỗng |
| **2** | Row-S (`SS`) | Khóa chia sẻ mức dòng (VD: `SELECT ... FOR UPDATE`) |
| **3** | Row-X (`SX`) | Khóa bảng tiêu chuẩn khi chạy `INSERT`/`UPDATE`/`DELETE` (nhiều phiên vẫn sửa được các dòng khác nhau trên cùng 1 bảng) |
| **4** | Share (`S`) | • **`TX REQUEST = 4`**: đụng **Primary/Unique Key** (2 phiên cùng `INSERT` trùng mã) hoặc thiếu **ITL slot**.<br>• **`TM REQUEST = 4`**: **thiếu Index trên Foreign Key** khi xóa/sửa bảng cha! |
| **5** | S/Row-X (`SSX`) | Khóa chia sẻ + Row-X (hay gặp kèm thiếu Index Foreign Key) |
| **6** | Exclusive (`X`) | • **`TX LMODE = 6` chặn `TX REQUEST = 6`**: 2 phiên đụng đúng **1 dòng dữ liệu** (`enq: TX - row lock contention`).<br>• **`TM LMODE = 3` chặn `TM REQUEST = 6`**: có DDL (`ALTER TABLE`, `TRUNCATE`) hoặc `LOCK TABLE EXCLUSIVE` đụng DML đang chạy! |

### 1.3. Ví dụ thực tế từ log đã test trên RAC 2-node Non-CDB
- **Khóa dòng (`S1`):** Blocker giữ `TY=TX, LMODE=6, REQUEST=0, BLOCK=2` ↔ Waiter xin `TY=TX, LMODE=0, REQUEST=6` (ở `[3]` cả 2 giữ `LOCKED_MODE = 3` trên `APP_DEMO.ACCOUNTS`; ở `[1]` hiện đúng `LOCKED_ROWID`).
- **Khóa bảng (`S4`):** 2 phiên DML ở Node 1 & Node 2 giữ `TY=TM, LMODE=3` ↔ Phiên `LOCK TABLE` xin `TY=TM, REQUEST=6` (ở `[1]` cố tình trả `LOCKED_ROWID = NULL`, không dựng ROWID rác).

---

## 2. Oracle Wallet, `WALLET_ALIAS`, `sqlnet.ora`, `tnsnames.ora` & Dòng `crontab`

### 2.1. Có cần tạo `tnsnames.ora` và `sqlnet.ora` riêng không?
- **CÓ — BẮT BUỘC phải có đủ 3 file** nằm trong thư mục `WALLET_DIR` (`/home/oracle/monitor_script/wallet/`, thư mục `chmod 700`, file `chmod 600`):
  1. **`cwallet.sso`**: file Wallet auto-login do `mkstore` sinh ra (chứa user + mật khẩu mã hóa).
  2. **`sqlnet.ora`**: chỉ đường dẫn `WALLET_LOCATION` tới `/home/oracle/monitor_script/wallet` + `SQLNET.WALLET_OVERRIDE = TRUE`.
  3. **`tnsnames.ora`**: định nghĩa alias `MON_LOCK_RO` trỏ tới `SCAN + Port + SERVICE_NAME` của DB Production.
- Nếu thiếu bất kỳ file nào trong 3 file trên → cơ chế **Fail-Closed** (dòng 54 `mon.sh`) ghi `WALLET_FAIL` vào `monitor.log` và thoát ngay (`exit 1`), **không gọi `sqlplus` và không fallback `/ as sysdba`**.

### 2.2. `WALLET_ALIAS` lấy từ đâu?
Là tên TNS Alias do mình đặt và **phải trùng khớp nhau ở đúng 2 chỗ**:
1. Trong lệnh tạo Credential:
   ```bash
   mkstore -wrl /home/oracle/monitor_script/wallet -createCredential MON_LOCK_RO mon_lock_ro
   #                                                                ^^^^^^^^^^^ ^^^^^^^^^^^
   #                                                               WALLET_ALIAS  DB username
   ```
2. Tên mục đầu tiên trong `wallet/tnsnames.ora`: `MON_LOCK_RO = (DESCRIPTION = ...)`.
- Xem lại alias đang có trong Wallet: `mkstore -wrl /home/oracle/monitor_script/wallet -listCredential` *(không bao giờ hiện mật khẩu)*.

### 2.3. Có cần ghi `tnsnames.ora` / `sqlnet.ora` / `TNS_ADMIN` vào `crontab` không?
- **KHÔNG!** Chỉ cần truyền đường dẫn thư mục `WALLET_DIR` — bên trong `mon.sh` (dòng 54–59) tự kiểm tra đủ 3 file và tự chạy `export TNS_ADMIN="$WALLET_DIR"`.
- Dòng `crontab` hoàn chỉnh (chạy trên **duy nhất 1 node** dưới OS user `oracle`):
  ```cron
  * * * * * ORACLE_SID=<SID_NODE1> ORACLE_HOME=<ORACLE_HOME_PROD> WALLET_DIR=/home/oracle/monitor_script/wallet WALLET_ALIAS=MON_LOCK_RO bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1
  ```
  *(Lưu ý: Nếu dùng đúng tên mặc định `$DIR/wallet` và `MON_LOCK_RO` thì thậm chí bỏ bớt 2 biến `WALLET_*` vẫn chạy được, nhưng ghi tường minh như trên giúp nhìn `crontab -l` rõ ràng ngay và vẫn giữ nguyên `sha256sum` của `mon.sh`!)*

---

## 3. Đặt Biến Môi Trường Như Vậy Có Ảnh Hưởng Tới App / DB Đang Chạy Của Khách Không?

**KHÔNG — 0% ảnh hưởng!**
1. **Cô lập tuyệt đối ở mức nhân Linux (Process Isolation):** Các biến `ORACLE_SID`, `ORACLE_HOME`, `PATH`, `TNS_ADMIN`, `WALLET_DIR` trên dòng `crontab` hoặc `export` trong `mon.sh` **chỉ sống cục bộ bên trong đúng 1 tiến trình con của `mon.sh` và `sqlplus` do chính nó gọi ra**. Trong Linux, biến môi trường **không bao giờ lan ngược ra ngoài hay sang tiến trình khác** (Oracle `pmon/smon`, Listener, App khách hàng hay các terminal khác hoàn toàn không nhìn thấy). Chạy xong 1 phút là tự hủy.
2. **Không sửa bất kỳ file cấu hình chung nào:** Không sửa `.bash_profile`/`.bashrc`, không sửa `$ORACLE_HOME/network/admin/{sqlnet.ora,tnsnames.ora}`, không chạy `ALTER SYSTEM` lên DB.
3. **Giữ nguyên `sha256sum`:** Nhờ truyền biến trên dòng `crontab` thay vì mở `vi mon.sh` sửa tay, file `mon.sh` trên Production khớp **100% mã băm** với bản đã nghiệm thu trên Lab.

---

## 4. Trên Production Không Được Tạo Lock Giả — Vậy Test / Nghiệm Thu Kiểu Gì?

Tuyệt đối **KHÔNG tạo lock giả hay đụng bảng nghiệp vụ trên Production**. Kiểm chứng an toàn 100% bằng **4 bước Dry-Run chỉ đọc (~3 phút, 0% rủi ro)**:

### Bước 1 — Đối chiếu `sha256sum` (chứng minh logic y hệt bản đã test 7 kịch bản ở Lab)
```bash
sha256sum /home/oracle/monitor_script/{mon.sh,probe.sql,diag.sql}
bash -n /home/oracle/monitor_script/mon.sh
```
Khớp đúng 3 mã băm:
- `mon.sh`: `1af99e35467b17fd3a0463ff1a5247277131ee0ed307c61d13e77de1af872061`
- `probe.sql`: `6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343`
- `diag.sql`: `090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6`

### Bước 2 — Test cô lập bảo mật & Dry-Run `probe.sql`
```bash
export TNS_ADMIN=/home/oracle/monitor_script/wallet
# Kiểm tra đúng user Read-Only, ISDBA = FALSE và bị chặn đọc bảng nghiệp vụ (ORA-00942):
sqlplus -s -L "/@MON_LOCK_RO" <<'EOF'
SELECT USER, SYS_CONTEXT('USERENV','ISDBA') is_dba FROM dual;
SELECT COUNT(*) FROM <1_BANG_NGHIEP_VU_PROD>;
EXIT;
EOF

# Chạy Dry-Run probe.sql (không cần lock -> trả ra '0 0' trong < 0.5s):
time sqlplus -s -L "/@MON_LOCK_RO" @/home/oracle/monitor_script/probe.sql 15 2
```

### Bước 3 — Ép chạy Dry-Run trực tiếp `diag.sql` (chạy thật đủ 7 block mà KHÔNG cần có lock!)
```bash
time sqlplus -s -L "/@MON_LOCK_RO" @/home/oracle/monitor_script/diag.sql 2 30 > /tmp/dryrun_diag.log 2>&1
grep -E "^(ORA-|SP2-)|=== DIAG_COMPLETE ===" /tmp/dryrun_diag.log
rm -f /tmp/dryrun_diag.log
```
- **Chứng minh được cùng lúc 3 thứ trên chính DB Production thật:**
  1. User `mon_lock_ro` đủ quyền trên cả 10 view (`0` lỗi `ORA-00942`/`ORA-01031`).
  2. Chạy trọn vẹn tới `=== DIAG_COMPLETE ===` dưới ngưỡng timeout `30s`.
  3. Đo ngay được **DB CPU / Buffer Gets / Disk Reads thực tế** của cả 8 câu `/* LOCKMON_0..7 */` trong `GV$SQL` trên quy mô session thật của Production:
     ```sql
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

### Bước 4 — Chạy thử `mon.sh` 1 phút & theo dõi 5 phút đầu sau khi bật `crontab`
```bash
# Ghi baseline adump trước khi chạy:
ls -1 $ORACLE_BASE/admin/*/adump 2>/dev/null | wc -l

# Chạy thử 1 phút (yên tĩnh):
ORACLE_SID=<SID_NODE1> ORACLE_HOME=<ORACLE_HOME_PROD> WALLET_DIR=/home/oracle/monitor_script/wallet WALLET_ALIAS=MON_LOCK_RO bash /home/oracle/monitor_script/mon.sh

# Xác nhận: 0 dòng FAIL/PROBE_FAIL/WALLET_FAIL, quyền file 600, adump tăng +0 từ monitor:
tail -n 20 /home/oracle/monitor_script/logs/monitor.log 2>/dev/null
ls -la /home/oracle/monitor_script/logs/
```

---

## 5. Nhắc Nhanh 7 Case Bắt Được & 2 Giới Hạn (Nói Trong 30 Giây)
- **7 case bắt trọn vẹn:** (1) Khóa dòng `TX Mode 6` cùng node & xuyên 2 node + giải mã `LOCKED_ROWID`; (2) Chuỗi chặn nhiều tầng `FBI/FBS` + `[7] WAIT CHAINS`; (3) Nhiều vụ lock song song + DML bị che bởi JDBC pool (`[5] OBJ = Y` cô lập từng blocker, bắt cả comment/hint/`WITH`/Stored Proc); (4) Giao dịch treo **`LONG_TX >= 2 phút`** dù chưa có waiter (`USED_UBLK/USED_UREC`, cooldown `180s`); (5) Khóa mức bảng `TM Mode 3 vs 4/5/6` (`LOCKED_ROWID = NULL`); (6) Khóa Index/PK `TX Mode 4`, ITL, `enq: SQ/UL`, `DBMS_SCHEDULER` Batch Jobs (`J00x`); (7) `library cache lock/pin`, `row cache lock`, `cursor: pin%`.
- **2 giới hạn nói thẳng minh bạch:**
  1. **Lock `< 30s`:** Quét `15s` + ngưỡng `15s` → `< 15s` bỏ qua, `15s–29s` có thể lọt khe, **`>= 30s` bắt 100%**.
  2. **Deadlock (`ORA-00060`):** Oracle tự cắt vòng lặp sau `~3s` (trên RAC qua GES) và tự ghi `Deadlock graph` vào `alert.log`/`.trc` → luôn tra thêm `alert.log` & `.trc` trên tất cả các node RAC.
