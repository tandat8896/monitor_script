# Danh Mục Những Thứ Cần Thay Đổi & Chuẩn Bị Khi Đưa Lên Production (Non-CDB RAC)

> **Nguyên tắc vàng khi trình bày với khách hàng:**
> **KHÔNG cần sửa bất kỳ dòng code nào trong 3 file script** ([`non-cdb/mon.sh`](non-cdb/mon.sh), [`non-cdb/probe.sql`](non-cdb/probe.sql), [`non-cdb/diag.sql`](non-cdb/diag.sql)).
> Giữ nguyên **100% mã băm `sha256sum`** đã kiểm chứng trên Lab; toàn bộ thông số đặc thù của Production được khai báo **bên ngoài** (User DB, Wallet cô lập và dòng `crontab`).

---

## 1. So Sánh Nhanh: Giữ Nguyên vs Cần Thay Đổi Khi Lên Production

### A. Những thứ GIỮ NGUYÊN 100% (Tuyệt đối không sửa)
| Thành phần | Giá trị cố định / `sha256sum` đối chiếu sau khi copy lên Production |
|---|---|
| `non-cdb/mon.sh` | `1af99e35467b17fd3a0463ff1a5247277131ee0ed307c61d13e77de1af872061` |
| `non-cdb/probe.sql` | `6c6a71f6248ce19cd932b65b88d620e589f753ead14f5972129d29b765cc2343` |
| `non-cdb/diag.sql` | `090116e2d0de05b2618402fe4cab244e1a6bc5fb8f476e76f700b1741ea738c6` |
| Cấu trúc thư mục script | Đúng **3 file** script + 1 thư mục con `wallet/` cô lập (không thêm file cấu hình phụ, không sửa `$ORACLE_HOME/network/admin/*`) |
| Cơ chế an toàn | 100% Read-Only, Fail-Closed (0 fallback `SYSDBA`), `umask 077`, `flock -n -o`, `SIGTERM` only (0 `SIGKILL`) |

### B. 8 Hạng Mục CẦN THAY ĐỔI / KHAI BÁO Theo Môi Trường Production
| # | Hạng mục | Trên Lab đang dùng | Khi lên Production phải đổi thành | Sửa ở đâu? |
|---:|---|---|---|---|
| **1** | **Tên DB & `ORACLE_SID`** | `NCDB18` / `NCDB181` (Node 1), `NCDB182` (Node 2) | `ORACLE_SID` thật của Node 1 (VD: `CATOS1`) và Node 2 dự phòng (VD: `CATOS2`) | Truyền trực tiếp trên **dòng `crontab`** (không sửa `mon.sh`) |
| **2** | **Đường dẫn `ORACLE_HOME`** | `/u01/app/oracle/product/18.0.0/dbhome_1` | Đúng `ORACLE_HOME` của DB Production (lấy từ `srvctl config database -d <DB>`) | Truyền `ORACLE_HOME=...` trên **dòng `crontab`** nếu khác mặc định |
| **3** | **Địa chỉ SCAN, Port & `SERVICE_NAME`** | `rac18-scan.rac18.local:1521` / `NCDB18.rac18.local` | SCAN hostname/IP, Port và Service Name thật của Production (ưu tiên service chuyên dụng hoặc service DB chính trên SCAN) | File **`$DIR/wallet/tnsnames.ora`** |
| **4** | **Tài khoản DB Read-Only & Mật khẩu** | User test lab `MOCK_LOCK_TEST_3`, thư mục `wallet_2` | Tạo user chuẩn Production (VD: `mon_lock_ro`), mật khẩu mạnh theo chính sách khách hàng, kiểm tra `PROFILE` tránh hết hạn bất ngờ, cấp đúng `CREATE SESSION` + **10 quyền `SELECT`** | Tạo trên DB Production + lưu vào **`$DIR/wallet/cwallet.sso`** qua `mkstore` |
| **5** | **Tên TNS Alias & Thư mục Wallet** | `WALLET_DIR=.../wallet_2`, `WALLET_ALIAS=MOCK_LOCK_TEST_3` | Dùng chuẩn mặc định **`$DIR/wallet`** và alias **`MON_LOCK_RO`** (khi dùng đúng tên mặc định thì trên dòng `crontab` thậm chí không cần truyền 2 biến này) | `mkstore` + `$DIR/wallet/{tnsnames.ora,sqlnet.ora}` |
| **6** | **Kiểm tra chính sách mạng `sqlnet.ora` của khách hàng** | Lab không bật mã hóa bắt buộc (đã test kèm case `AES256 REQUIRED`) | Kiểm tra `$ORACLE_HOME/network/admin/sqlnet.ora` trên Production: nếu khách hàng có cấu hình đặc thù (VD: `SQLNET.ALLOWED_LOGON_VERSION_CLIENT`, `WALLET` TCPS, hoặc bắt buộc thuật toán mã hóa cụ thể) thì bổ sung vào riêng **`$DIR/wallet/sqlnet.ora`** *(không sửa file hệ thống)* | File **`$DIR/wallet/sqlnet.ora`** |
| **7** | **Tinh chỉnh ngưỡng giám sát (nếu cần theo đặc thù nghiệp vụ)** | `WAIT_SEC=15`, `LONG_TX_MIN=2`, `LONG_TX_COOLDOWN_SEC=180`, `POLL_SEC=15`, `CURSOR_LIMIT=30`, `RETENTION_DAYS=7` | Giữ mặc định cho sự cố treo 2–3 phút; nếu Production có batch bình thường chạy > 2 phút gây báo nhiều `LONG_TX`, chỉ cần nâng `LONG_TX_MIN=3` hoặc `5` ngay trên dòng `crontab` | Truyền biến môi trường trên **dòng `crontab`** |
| **8** | **Thư mục cài đặt & Vị trí Node chạy `crontab`** | `/home/oracle/monitor_script` trên `rac18n1` | Chọn phân vùng còn trống **`>= 2 GB`** (VD: `/home/oracle/monitor_script` hoặc `/u01/app/oracle/monitor_script`). **Chỉ bật `crontab` trên đúng 1 node (Node 1)**; copy sẵn sang Node 2 ở trạng thái chờ (`#` chưa bật cron) | OS user `oracle` trên Node 1 (chính) & Node 2 (dự phòng) |

---

## 2. Bộ Lệnh Khảo Sát Production Trước Khi Cài (100% Chỉ Đọc — Mất 2 Phút)

Chạy dưới OS user `oracle` trên **Node 1 Production** để lấy chính xác toàn bộ giá trị cần điền ở Mục 1:

```bash
# 1. Lấy ORACLE_SID đang chạy trên Node 1
ps -ef | grep ora_pmon_ | grep -v grep

# 2. Lấy DB_UNIQUE_NAME, ORACLE_HOME, danh sách Node & Instance
srvctl config database
srvctl config database -d <DB_UNIQUE_NAME>

# 3. Lấy SCAN hostname, Port & Service Name đang mở
srvctl config scan
lsnrctl status | grep -E "Listening|Service"

# 4. Kiểm tra chính sách mạng hiện tại của khách hàng (chỉ đọc, không sửa!)
cat $ORACLE_HOME/network/admin/sqlnet.ora 2>/dev/null || echo "Khong co sqlnet.ora tuy chinh"

# 5. Kiểm tra dung lượng đĩa trống (>= 2 GB) và ghi nhận baseline adump
df -h /home/oracle /u01
ls -1 $ORACLE_BASE/admin/*/adump 2>/dev/null | wc -l

# 6. Kiểm tra chắc chắn DB là Non-CDB (CDB = NO) & bản quyền SE2
sqlplus -s "/ as sysdba" <<'EOF'
SELECT name, db_unique_name, cdb, open_mode FROM v$database;
SELECT instance_name, host_name, version, status FROM gv$instance ORDER BY inst_id;
SHOW PARAMETER service_names
SHOW PARAMETER control_management_pack_access
SELECT profile, resource_name, limit FROM dba_profiles
 WHERE resource_name IN ('PASSWORD_LIFE_TIME', 'FAILED_LOGIN_ATTEMPTS')
 ORDER BY profile, resource_name;
EXIT;
EOF
```

---

## 3. Các Điểm Cụ Thể Phải Điền Đúng Trên Production

### 3.1. Tạo User Read-Only trên DB Production (chỉ làm 1 lần, tự đồng bộ cả cụm RAC)
> Thay `<MAT_KHAU_MANH_PROD>` theo đúng tiêu chuẩn mật khẩu của khách hàng và `<PROFILE_CHUAN>` (nếu khách có profile riêng cho tài khoản monitor không hết hạn mật khẩu).

```sql
CREATE USER mon_lock_ro IDENTIFIED BY "<MAT_KHAU_MANH_PROD>"
  DEFAULT TABLESPACE USERS
  TEMPORARY TABLESPACE TEMP
  QUOTA 0 ON USERS;
-- (Tùy chọn nếu khách có profile dành cho service account):
-- ALTER USER mon_lock_ro PROFILE <PROFILE_CHUAN>;

GRANT CREATE SESSION TO mon_lock_ro;
GRANT SELECT ON sys.v_$instance       TO mon_lock_ro;
GRANT SELECT ON sys.v_$database       TO mon_lock_ro;
GRANT SELECT ON sys.v_$wait_chains    TO mon_lock_ro;
GRANT SELECT ON sys.gv_$session       TO mon_lock_ro;
GRANT SELECT ON sys.gv_$lock          TO mon_lock_ro;
GRANT SELECT ON sys.gv_$locked_object TO mon_lock_ro;
GRANT SELECT ON sys.gv_$transaction   TO mon_lock_ro;
GRANT SELECT ON sys.gv_$open_cursor   TO mon_lock_ro;
GRANT SELECT ON sys.gv_$sql           TO mon_lock_ro;
GRANT SELECT ON sys.dba_objects       TO mon_lock_ro;
```

### 3.2. File `$DIR/wallet/tnsnames.ora` (đổi SCAN, Port & Service Name của Production)
```text
MON_LOCK_RO =
  (DESCRIPTION =
    (CONNECT_TIMEOUT=5)(TRANSPORT_CONNECT_TIMEOUT=3)(RETRY_COUNT=1)
    (ADDRESS = (PROTOCOL = TCP)(HOST = <SCAN_HOSTNAME_PROD>)(PORT = <PORT_PROD>))
    (CONNECT_DATA =
      (SERVER = DEDICATED)
      (SERVICE_NAME = <SERVICE_NAME_PROD>)
    )
  )
```

### 3.3. File `$DIR/wallet/sqlnet.ora` (đổi đúng đường dẫn `DIRECTORY` trên Production)
```text
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA =
      (DIRECTORY = /home/oracle/monitor_script/wallet)
    )
  )
SQLNET.WALLET_OVERRIDE = TRUE
SSL_CLIENT_AUTHENTICATION = FALSE
```
> **Lưu ý:** Nếu bước 4 ở mục khảo sát thấy khách hàng có `SQLNET.ALLOWED_LOGON_VERSION_CLIENT` hoặc khi dry-run gặp `ORA-12660` / `ORA-28040`, bổ sung dòng tương ứng vào **riêng file này** (tuyệt đối không sửa `$ORACLE_HOME/network/admin/sqlnet.ora`).

### 3.4. Dòng `crontab` trên Node 1 Production (User `oracle`)
```cron
# Thay <SID_NODE1>, <ORACLE_HOME_PROD>, và đường dẫn/alias Wallet theo môi trường Production
# (Điền tường minh WALLET_DIR và WALLET_ALIAS giúp nhìn crontab -l rõ ràng ngay, vẫn giữ nguyên sha256sum của mon.sh)
* * * * * ORACLE_SID=<SID_NODE1> ORACLE_HOME=<ORACLE_HOME_PROD> WALLET_DIR=/home/oracle/monitor_script/wallet WALLET_ALIAS=MON_LOCK_RO bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1
```
- Nếu muốn thay đổi ngưỡng mà **vẫn giữ nguyên `sha256sum` của `mon.sh`**, chỉ cần thêm biến ngay trên dòng `crontab`, ví dụ:
  ```cron
  * * * * * ORACLE_SID=<SID_NODE1> ORACLE_HOME=<ORACLE_HOME_PROD> WALLET_DIR=/home/oracle/monitor_script/wallet WALLET_ALIAS=MON_LOCK_RO WAIT_SEC=15 LONG_TX_MIN=3 LONG_TX_COOLDOWN_SEC=180 bash /home/oracle/monitor_script/mon.sh >/dev/null 2>&1
  ```
- **Trên Node 2 dự phòng:** Copy nguyên thư mục `/home/oracle/monitor_script/` (gồm 3 file script + `wallet/` đã `chmod 700/600`), ghi sẵn dòng `crontab` với `ORACLE_SID=<SID_NODE2>` nhưng **thêm dấu `#` ở đầu dòng** (chưa bật). Chỉ bỏ dấu `#` khi Node 1 down/bảo trì!

---

## 4. Checklist 7 Bước Nghiệm Thu Bắt Buộc Trước Khi Bật `crontab` Trên Production

| Bước | Lệnh kiểm tra (user `oracle` trên Node 1) | Tiêu chuẩn ĐẠT (PASS) |
|---:|---|---|
| **1. Đối chiếu Hash** | `sha256sum /home/oracle/monitor_script/{mon.sh,probe.sql,diag.sql}` | Khớp 100% 3/3 mã băm ở Mục 1A |
| **2. Kiểm tra quyền OS** | `ls -ld /home/oracle/monitor_script /home/oracle/monitor_script/wallet && ls -la /home/oracle/monitor_script/wallet` | Thư mục `700`, file Wallet `600`, chủ sở hữu `oracle:oinstall` |
| **3. Kiểm tra cú pháp** | `bash -n /home/oracle/monitor_script/mon.sh` | Trả về trống, exit code `0` |
| **4. Test Read-Only & cô lập** | `TNS_ADMIN=/home/oracle/monitor_script/wallet sqlplus -s -L /@MON_LOCK_RO` → chạy `SELECT USER, SYS_CONTEXT('USERENV','ISDBA') FROM DUAL;` và thử `SELECT COUNT(*) FROM <1_BANG_NGHIEP_VU>;` | `USER = MON_LOCK_RO`, `ISDBA = FALSE`, truy vấn bảng nghiệp vụ báo **`ORA-00942`** (bị chặn đọc!) |
| **5. Dry-run `probe.sql` & `diag.sql`** | `time TNS_ADMIN=.../wallet sqlplus -s -L /@MON_LOCK_RO @.../probe.sql 15 2`<br>`time TNS_ADMIN=.../wallet sqlplus -s -L /@MON_LOCK_RO @.../diag.sql 2 30` | `probe` ra đúng 2 số nguyên (`0 0`) trong `< 0.5s`; `diag` kết thúc bằng `=== DIAG_COMPLETE ===`, `0` lỗi `ORA-` |
| **6. Đo tải `GV$SQL` thực tế trên Production** | Chạy câu query lọc `WHERE sql_text LIKE 'SELECT /* LOCKMON\_%' ESCAPE '\'` (có sẵn ở cuối `README.md`) | Xác nhận `probe` CPU/lần rất nhỏ (`< 50 ms`), `diag` không quét nặng Shared Pool trên quy mô session thật của Production |
| **7. Kiểm tra `adump` sau 5 phút bật cron** | So sánh `ls -1 $ORACLE_BASE/admin/*/adump \| wc -l` trước và sau 5 phút, và xem `tail -n 20 .../logs/monitor.log` | Không có file `.aud` mới từ `MON_LOCK_RO`; `0` dòng `WALLET_FAIL` / `PROBE_FAIL` / `FAIL` |

---

## 5. Quy Trình Rollback / Gỡ Bỏ Trên Production (`< 5 giây`, 0 Downtime)

```bash
# 1. Tắt giám sát ngay lập tức (< 5 giây): mở crontab -e, thêm dấu # trước dòng mon.sh rồi lưu (:wq)
crontab -e

# 2. Chờ tối đa 15 giây, xác nhận không còn tiến trình nào chạy
ps -ef | grep monitor_script/mon.sh | grep -v grep

# 3. (Khi kết thúc hẳn đợt điều tra và đã copy log về lưu trữ): xóa thư mục & xóa user DB
rm -rf /home/oracle/monitor_script
# Trên Node 2 dự phòng cũng chạy rm -rf /home/oracle/monitor_script
# Trên DB (quyền DBA):
# DROP USER mon_lock_ro;
```
