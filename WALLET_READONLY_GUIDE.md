# Hướng dẫn Dùng Tài khoản Read-Only + Oracle Wallet (`/@MON_LOCK_RO`)

Tài liệu này hướng dẫn từng bước chuyển `mon.sh` từ kết nối `/ as sysdba` sang **tài khoản DB chỉ đọc quyền tối thiểu (Least-Privilege Read-Only)** lưu trong **Oracle Auto-Login Wallet cô lập** (`$DIR/wallet/`).

## 1. Lợi ích khi dùng Read-Only User + Isolated Wallet
- **Giảm tải `adump` về 0:** Triệt tiêu hoàn toàn `~284 file .aud/giờ` phát sinh do đăng nhập `/ as sysdba` mỗi 15 giây (đã đo thực tế trên lab: **`ADUMP DELTA = 0`**).
- **Quyền tối thiểu tuyệt đối (`ISDBA = FALSE`):** Không đọc được bất kỳ bảng nghiệp vụ nào (`ORA-00942`), không có quyền `ALTER SYSTEM`, `KILL SESSION`, hay ghi dữ liệu.
- **Không lộ mật khẩu dạng plaintext:** Không lưu mật khẩu trong `mon.sh`, không hiện trong `ps -ef`.
- **Cô lập 100% với cấu hình mạng Oracle hiện có:** Dùng `export TNS_ADMIN="$DIR/wallet"` cục bộ bên trong `mon.sh` → **KHÔNG sửa** `$ORACLE_HOME/network/admin/sqlnet.ora` hay `tnsnames.ora` của hệ thống khách hàng.
- **Fail-Closed trên bộ Production `non-cdb/`:** `non-cdb/mon.sh` yêu cầu bắt buộc đủ 3 file đọc được (`cwallet.sso`, `sqlnet.ora`, `tnsnames.ora`) trong `$DIR/wallet/` và **không bao giờ fallback sang `/ as sysdba`** — nếu thiếu/lỗi wallet sẽ ghi `WALLET_FAIL` vào `monitor.log` và thoát mã `1` ngay lập tức. *(Bộ `cdb/` cho lab vẫn giữ fallback `/ as sysdba` nếu chưa có wallet.)*

---

## 2. Bước 1 — DBA tạo User Read-Only trong Database

> **Lưu ý về mật khẩu hết hạn:** Nên gán profile service-account (hoặc kiểm tra `PASSWORD_LIFE_TIME`) theo chính sách bảo mật nội bộ để tránh script bị lỗi `ORA-28001` sau 180 ngày.

### Trường hợp A: Production **Non-CDB** (dùng với bộ script [`non-cdb/`](non-cdb/))
Đăng nhập `sqlplus / as sysdba` và chạy (**chỉ đúng 10 quyền `SELECT` chuẩn — không cần `cdb_objects`, không cần `SYS.*$`**):
```sql
CREATE USER mon_lock_ro IDENTIFIED BY "<MAT_KHAU_MANH>";

GRANT CREATE SESSION                  TO mon_lock_ro;
GRANT SELECT ON sys.gv_$session       TO mon_lock_ro;
GRANT SELECT ON sys.gv_$lock          TO mon_lock_ro;
GRANT SELECT ON sys.gv_$locked_object TO mon_lock_ro;
GRANT SELECT ON sys.gv_$transaction   TO mon_lock_ro;
GRANT SELECT ON sys.gv_$open_cursor   TO mon_lock_ro;
GRANT SELECT ON sys.gv_$sql           TO mon_lock_ro;
GRANT SELECT ON sys.v_$wait_chains    TO mon_lock_ro;
GRANT SELECT ON sys.v_$instance       TO mon_lock_ro;
GRANT SELECT ON sys.v_$database       TO mon_lock_ro;
GRANT SELECT ON sys.dba_objects       TO mon_lock_ro;
```
> *Đã kiểm chứng thực tế trên Oracle 18c SE2 Non-CDB (`NCDB18`, `CDB = NO`, `CON_ID = 0`): `mon_lock_ro` chạy sạch 100% `non-cdb/probe.sql` & `non-cdb/diag.sql` với `0` lỗi `ORA-/SP2-`, `ORA-00942` trên bảng nghiệp vụ và `ADUMP DELTA = 0` (xem [`outputs/noncdb_verification.txt`](outputs/noncdb_verification.txt)).*

### Trường hợp B: Lab hoặc hệ thống **CDB / PDB** (như `ORCL18` / `PDB1`)
Đăng nhập `sqlplus / as sysdba` tại `CDB$ROOT` và chạy:
```sql
CREATE USER c##mon_lock_ro IDENTIFIED BY "<MAT_KHAU_MANH>" CONTAINER=ALL;
ALTER USER c##mon_lock_ro SET CONTAINER_DATA=ALL CONTAINER=CURRENT;

GRANT CREATE SESSION                  TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$session       TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$lock          TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$locked_object TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$transaction   TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$open_cursor   TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.gv_$sql           TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.v_$wait_chains    TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.v_$instance       TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.v_$database       TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.dba_objects       TO c##mon_lock_ro CONTAINER=ALL;
GRANT SELECT ON sys.cdb_objects       TO c##mon_lock_ro CONTAINER=ALL;
```

---

## 3. Bước 2 — Tạo Oracle Auto-Login Wallet cô lập (OS user `oracle`)

Chạy trên node đặt `mon.sh` bằng OS user `oracle`:
```bash
export ORACLE_HOME=/u01/app/oracle/product/18.0.0/dbhome_1   # Sửa đúng ORACLE_HOME của server
export PATH="$ORACLE_HOME/bin:/usr/bin:/bin"

WDIR=/home/oracle/monitor_script/wallet
mkdir -p "$WDIR"
chmod 700 "$WDIR"

# 1. Tạo auto-login wallet (nhập mật khẩu bảo vệ wallet khi được hỏi)
mkstore -wrl "$WDIR" -create

# 2. Nạp credential cho alias MON_LOCK_RO
#    - Non-CDB: dùng mon_lock_ro
#    - CDB/PDB: dùng c##mon_lock_ro
mkstore -wrl "$WDIR" -createCredential MON_LOCK_RO mon_lock_ro
# (Khi không truyền mật khẩu trên command line, mkstore sẽ hỏi tương tác -> không lưu vào bash history!)
```

---

## 4. Bước 3 — Tạo `sqlnet.ora` và `tnsnames.ora` cục bộ trong `wallet/`

> **Lưu ý:** Chỉnh đúng `HOST` (IP/hostname local của node chạy cron), `PORT`, `SERVICE_NAME` và `INSTANCE_NAME` (xem bằng lệnh `lsnrctl status`).

```bash
cat > "$WDIR/sqlnet.ora" <<'EOF'
WALLET_LOCATION =
  (SOURCE =
    (METHOD = FILE)
    (METHOD_DATA =
      (DIRECTORY = /home/oracle/monitor_script/wallet)
    )
  )
SQLNET.WALLET_OVERRIDE = TRUE
SSL_CLIENT_AUTHENTICATION = FALSE
EOF

cat > "$WDIR/tnsnames.ora" <<'EOF'
MON_LOCK_RO =
  (DESCRIPTION =
    (ADDRESS = (PROTOCOL = TCP)(HOST = <LOCAL_NODE_IP_OR_HOST>)(PORT = 1521))
    (CONNECT_DATA =
      (SERVER = DEDICATED)
      (SERVICE_NAME = <DB_SERVICE_NAME>)
      (INSTANCE_NAME = <LOCAL_INSTANCE_NAME>)
    )
  )
EOF

chmod 600 "$WDIR"/*
ls -la "$WDIR"
```

---

## 5. Bước 4 — Kiểm chứng trước khi bật Crontab

```bash
export TNS_ADMIN=/home/oracle/monitor_script/wallet

# 1. Kiểm tra đăng nhập không cần mật khẩu & xác nhận IS_DBA = FALSE
sqlplus -s -L /@MON_LOCK_RO <<'SQL'
SELECT USER, SYS_CONTEXT('USERENV','ISDBA') is_dba, SYS_CONTEXT('USERENV','CON_NAME') con_name FROM dual;
EXIT;
SQL

# 2. Xác nhận KHÔNG đọc được bảng nghiệp vụ (phải báo ORA-00942)
sqlplus -s -L /@MON_LOCK_RO <<'SQL'
SELECT COUNT(*) FROM <SCHEMA_NGHIEP_VU>.<TEN_BANG>;
EXIT;
SQL

# 3. Chạy thử probe.sql & diag.sql trực tiếp qua Wallet (không được có ORA-/SP2-)
time sqlplus -s -L /@MON_LOCK_RO @/home/oracle/monitor_script/probe.sql 15 5
time sqlplus -s -L /@MON_LOCK_RO @/home/oracle/monitor_script/diag.sql 5 30 | grep -E "^\[[1-7]\]|^===|ORA-|SP2-"

# 4. Kiểm tra adump không tăng thêm file nào (DELTA = 0)
ls -1 $ORACLE_BASE/admin/*/adump 2>/dev/null | wc -l
```

### Bảo mật bắt buộc
- **Không bao giờ** commit thư mục `wallet/` (`cwallet.sso`, `ewallet.p12`) lên Git (đã chặn sẵn trong `.gitignore`).
- Thư mục `wallet/` phải giữ quyền **`700`** và các file bên trong **`600`**, sở hữu bởi user `oracle`.
- Nếu copy sang Node 2 dự phòng, tạo riêng wallet trên Node 2 (chỉnh `HOST` và `INSTANCE_NAME` của Node 2 trong `tnsnames.ora`).

---

## 6. Bước 5 — Rollback Wallet & User Read-Only

```bash
# 1. Tắt cron trước (nếu đang bật)
crontab -e   # thêm dấu # trước dòng mon.sh

# 2. Xóa thư mục wallet (với bộ non-cdb/ fail-closed, mon.sh sẽ không thể chạy nếu thiếu wallet)
rm -rf /home/oracle/monitor_script/wallet

# 3. Xóa user DB (chạy bằng '/ as sysdba')
# Non-CDB:
sqlplus -s "/ as sysdba" <<< "DROP USER mon_lock_ro CASCADE;"
# CDB/PDB:
# sqlplus -s "/ as sysdba" <<< "DROP USER c##mon_lock_ro CASCADE;"
```
