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
