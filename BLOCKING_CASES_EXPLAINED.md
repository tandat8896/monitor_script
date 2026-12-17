# Giải Thích Dễ Hiểu 7 Nhóm Case Blocking Script Bắt Được & 2 Giới Hạn Kỹ Thuật

> **Mục đích:** Giải thích bằng ngôn ngữ trực quan, dễ trình bày trong buổi họp khách hàng — mỗi case nêu rõ: **(1) Xảy ra ngoài thực tế thế nào**, **(2) Oracle thể hiện dấu hiệu gì**, **(3) Bộ script `non-cdb/` bắt được bằng chứng gì**, và **(4) DBA nhìn vào đâu trong file log để xử lý**.

---

## PHẦN A — 7 NHÓM CASE BLOCKING / TREO SCRIPT BẮT ĐƯỢC TRỌN VẸN

---

### Case 1. Tranh chấp khóa dòng — Row Lock Contention (Cùng node hoặc xuyên Node 1 ↔ Node 2)

#### 1.1. Xảy ra ngoài thực tế thế nào?
- **Phiên A** (ví dụ nằm trên **Node 1**) chạy `UPDATE` hoặc `DELETE` (hoặc `SELECT ... FOR UPDATE`) lên **Dòng #81** của bảng `ACCOUNTS`, nhưng **chưa `COMMIT` / chưa `ROLLBACK`** (có thể đang bận gọi API bên ngoài, đang tính toán dở, hoặc app bị lỗi quên commit).
- **Phiên B** (nằm cùng Node 1 hoặc trên **Node 2** của RAC) cũng chạy `UPDATE` / `DELETE` vào đúng **Dòng #81** đó → Oracle bắt Phiên B đứng chờ cho đến khi Phiên A kết thúc giao dịch.
- Nếu Phiên B chờ quá **15 giây** → `probe.sql` lập tức kích hoạt `diag.sql`.

#### 1.2. Oracle thể hiện dấu hiệu gì?
- `EVENT = enq: TX - row lock contention`
- Trong `[2] LOCKS`: Phiên A giữ `TYPE=TX, LMODE=6, BLOCK=2` (chặn xuyên RAC); Phiên B xin `TYPE=TX, REQUEST=6`.

#### 1.3. Script bắt được những bằng chứng gì?
- **`[1] SESSIONS`:** Hiện đủ cả Phiên A & Phiên B kèm `BI/BS`, `FBI/FBS` xuyên node, tên server app (`MACHINE`), `PROGRAM`, `MODULE`, `ACTION`, `CLIENT_IDENTIFIER`, tên bảng **`LOCKED_OBJ`**, và **đúng địa chỉ dòng bị khóa `LOCKED_ROWID`** (VD: `AAASESAAHAAAACDABQ`).
- Nhìn **`STATUS` + `LAST_CALL_ET`** của Phiên A biết ngay:
  - `STATUS = INACTIVE` + `LAST_CALL_ET = 120` → Phiên A đã chạy xong câu SQL và **đứng yên quên `COMMIT` suốt 2 phút**!
  - `STATUS = ACTIVE` + `SQL_START = 19:17:37` → Phiên A đang chạy dở câu lệnh từ lúc `19:17:37`.
- Sau sự cố, DBA chạy câu chỉ đọc `SELECT * FROM <LOCKED_OBJ> WHERE ROWID = '<LOCKED_ROWID>';` là biết chính xác mã đơn hàng / tài khoản nào bị tranh chấp.

---

### Case 2. Chuỗi chặn nhiều tầng / Bão chờ dây chuyền (Multi-Level Chain / Peak Storm)

#### 2.1. Xảy ra ngoài thực tế thế nào?
- **Phiên A (Node 1)** khóa Dòng 1 chưa commit.
- **Phiên B (Node 2)** khóa Dòng 2, sau đó muốn sửa Dòng 1 → **B bị A chặn**.
- **4 Phiên C, D, E, F (rải đều Node 1 & Node 2)** muốn sửa Dòng 2 → **cả 4 phiên bị B chặn**.
- Lúc này nếu chỉ nhìn người chặn trực tiếp của C, D, E, F sẽ tưởng thủ phạm là **B** — nhưng thực ra **B cũng là nạn nhân**, thủ phạm gốc là **A**!

#### 2.2. Oracle thể hiện dấu hiệu gì?
- Trên dòng của C, D, E, F:
  - Chặn trực tiếp: `BI/BS` trỏ về **Phiên B**.
  - Chặn gốc đầu chuỗi: **`FBI/FBS`** (`FINAL_BLOCKING_INSTANCE / FINAL_BLOCKING_SESSION`) trỏ thẳng về **Phiên A**!

#### 2.3. Script bắt được những bằng chứng gì?
- **`[1] SESSIONS`:** Lôi đủ cả **A (Final Blocker)**, **B (Immediate Blocker)** và **C, D, E, F (Waiters)** vào cùng 1 bảng. DBA nhìn cột **`FBI/FBS`** tìm ra thủ phạm gốc **A** trong 5 giây (tránh xử lý nhầm vào B).
- **`[7] WAIT CHAINS`:** Vẽ lại toàn bộ cây chuỗi chờ (`CHAIN_ID`), đếm chính xác tổng số nạn nhân phía sau (`NUM_WAITERS`).

---

### Case 3. Nhiều vụ lock độc lập song song & DML bị che khuất bởi Connection Pool (Hidden DML)

#### 3.1. Xảy ra ngoài thực tế thế nào?
- **Tình huống hay gặp nhất trên ứng dụng Java/JDBC/WebLogic/Stored Procedure:**
  1. Blocker chạy `UPDATE /*+ NO_PARALLEL */ ACCOUNTS SET ...` (tạo khóa dòng, chưa commit).
  2. Ngay sau đó, cùng phiên đó chạy tiếp `SELECT COUNT(*) FROM DUAL` (connection pool healthcheck) hoặc chạy 1 lệnh `SELECT` kiểm tra dữ liệu khác.
  3. Lúc này cột `SQL_ID` và `PREV_SQL_ID` trong `GV$SESSION` **chỉ còn thấy câu `SELECT` vô hại**, che mất hoàn toàn câu `UPDATE` gây lock!
- Đồng thời, trên hệ thống có thể xảy ra **2 vụ lock độc lập cùng lúc**: Blocker 1 khóa bảng `ACCOUNTS` (Node 1), Blocker 2 khóa bảng `ORDERS` (Node 2).

#### 3.2. Script xử lý và bắt được bằng chứng gì?
- **`[5] BLOCKER OPEN CURSORS`** không chỉ dựa vào `SQL_ID`/`PREV_SQL_ID`, mà quét các cursor còn mở/cached trong `GV$OPEN_CURSOR` nối sang `GV$SQL` của từng **Final Blocker**:
  - Lọc theo mã lệnh của Oracle parser (**`CMD_TYPE IN (2=INSERT, 6=UPDATE, 7=DELETE, 26=LOCK TABLE, 47=PL/SQL, 189=MERGE)`** hoặc `FOR UPDATE`) nên **bắt được cả câu có `/* comment */`, `/*+ hint */`, mệnh đề `WITH`, hay gọi bên trong Stored Procedure**!
  - **Cô lập theo từng blocker (`lo.inst_id = os.inst_id AND lo.sid = os.sid`):** Blocker 1 chỉ so khớp với bảng `ACCOUNTS`, Blocker 2 chỉ so khớp với bảng `ORDERS` → đẩy đúng câu `UPDATE ... ACCOUNTS` lên dòng #1 (`OBJ = Y`) của Blocker 1 và `UPDATE ... ORDERS` lên dòng #1 (`OBJ = Y`) của Blocker 2, hiển thị đầy đủ 1,000 ký tự `SQL_TEXT`!

---

### Case 4. Giao dịch mở lâu quên `COMMIT` dù CHƯA chặn ai (`LONG_TX >= 2 phút`)

#### 4.1. Xảy ra ngoài thực tế thế nào?
- Một phiên ứng dụng mở giao dịch (`INSERT/UPDATE/DELETE`), sửa dữ liệu xong nhưng bị treo/đứng yên **2–3 phút** chưa `COMMIT` và chưa `ROLLBACK`.
- Tại thời điểm đó **chưa có user thứ 2 nào đụng vào dòng đó**, nên `BLOCKING_SESSION` vẫn là `NULL` (các script monitor lock thông thường sẽ mù hoàn toàn!).
- Hậu quả tiềm ẩn: giữ Undo kéo dài (nguy cơ `ORA-01555`), phình Undo tablespace, và chỉ cần vài phút sau có user khác đụng vào là nổ chuỗi chờ dây chuyền.

#### 4.2. Script bắt được những bằng chứng gì?
- `probe.sql` quét thêm `GV$TRANSACTION WHERE start_date <= SYSDATE - (2 / 1440)` → trả ra `0 1` (`0` lock, `1` `LONG_TX`).
- `mon.sh` tự động chụp log với nhãn **`OK reason=LONG_TX`** (kèm cơ chế cooldown **180 giây** để không spam log lặp lại mỗi 15 giây):
  - **`[1] SESSIONS`:** Hiện rõ phiên treo, app/module/client ID, `STATUS`, `LAST_CALL_ET`.
  - **`[3] LOCKED OBJECTS`:** Hiện rõ giao dịch treo đó đang ôm bảng nào.
  - **`[4] TRANSACTIONS`:** Hiện **`TX_FLAG = LONG_TX`**, số phút đã mở (**`TX_MIN`**), giờ bắt đầu (`START_TIME`), số block & bản ghi Undo đang giữ (**`USED_UBLK`**, **`USED_UREC`** — biết ngay mức độ nặng nhẹ nếu cần rollback).
  - **`[5] BLOCKER OPEN CURSORS`:** Đẩy câu DML gây giao dịch lên dòng #1 (`OBJ = Y`).

---

### Case 5. Khóa mức bảng — TM Enqueue (Thiếu Foreign Key Index hoặc DDL / `LOCK TABLE`)

#### 5.1. Xảy ra ngoài thực tế thế nào?
Có 2 tình huống kinh điển trên Production:
1. **Thiếu Index trên cột Foreign Key (FK):** Phiên B `DELETE` hoặc `UPDATE` khóa chính ở **bảng cha** trong khi Phiên A đang `INSERT/UPDATE` **bảng con** chưa commit → Oracle buộc phải xin khóa mức bảng **`TM REQUEST = 4` hoặc `5`** trên bảng con và bị đứng chờ!
2. **Chạy DDL / `LOCK TABLE` trong giờ cao điểm:** Có người/job chạy `ALTER TABLE`, `TRUNCATE`, hoặc `LOCK TABLE ... IN EXCLUSIVE MODE` (`TM REQUEST = 6`) đụng vào các phiên ứng dụng đang giữ `TM LMODE = 3` (DML bình thường) trên Node 1 & Node 2.

#### 5.2. Oracle thể hiện dấu hiệu gì?
- `EVENT = enq: TM - contention`
- Trong `[2] LOCKS`: `TYPE = TM`, người giữ `LMODE = 3`, người chờ `REQUEST = 4 / 5 / 6`.

#### 5.3. Script bắt được những bằng chứng gì?
- Bắt đầy đủ cả phiên giữ `TM Mode 3` xuyên 2 node lẫn phiên đang chờ `TM Mode 4/5/6`, chỉ rõ tên bảng trong `[3] LOCKED OBJECTS` và câu lệnh trong `[6] SQL TEXT`.
- **An toàn `LOCKED_ROWID`:** Vì là khóa mức bảng (`TM`), không phải khóa dòng (`TX - row lock`), nên `diag.sql` cố tình trả **`LOCKED_ROWID = NULL`** (không dựng ROWID sai lệch).

---

### Case 6. Khóa chỉ mục / ITL / Sequence & Tranh chấp Batch Job (`DBMS_SCHEDULER`)

#### 6.1. Xảy ra ngoài thực tế thế nào?
- **Đụng Unique/Primary Key Index (`TX REQUEST = 4`):** 2 phiên cùng `INSERT` trùng 1 mã giao dịch (PK/Unique) khi phiên đầu chưa commit → phiên sau đứng chờ `enq: TX - row lock contention` với **`REQUEST = 4`** (khác với đụng dòng thường là `REQUEST = 6`).
- **Thiếu ITL slot trên block dữ liệu (`enq: TX - allocate ITL entry`):** Quá nhiều phiên sửa đồng thời vào cùng 1 block dữ liệu nhưng `INITRANS` quá thấp.
- **Tranh chấp Sequence (`enq: SQ - contention`)** hoặc khóa ứng dụng (`enq: UL - contention` từ `DBMS_LOCK`).
- **Tranh chấp giữa các Batch Job nền (`DBMS_SCHEDULER`):** Ví dụ job chốt sổ (`SETTLE`), job đối soát (`RECON`) và job báo cáo (`RPT`) chạy chồng giờ nhau trên cùng bảng dữ liệu (tiến trình dạng `ora_j00x_*`).

#### 6.2. Script bắt được những bằng chứng gì?
- Vì `probe.sql` bắt toàn bộ **`event LIKE 'enq:%'`**, nên tất cả các loại khóa Enqueue trên đều bị bắt gọn.
- Ở `[1] SESSIONS` và `[2] LOCKS`, DBA phân biệt ngay `TX REQUEST=4` vs `REQUEST=6`, `SQ`, `UL`, và nhận diện thẳng tên job/tiến trình `J00x` trong cột `PROGRAM` / `MODULE` / `ACTION`.

---

### Case 7. Khóa Library Cache / Row Cache / Mutex (DDL đụng App hoặc bão Parse SQL)

#### 7.1. Xảy ra ngoài thực tế thế nào?
- **Biên dịch Package / Procedure / DDL giờ cao điểm:** Dev hoặc DBA chạy `CREATE OR REPLACE PACKAGE` / `ALTER TABLE` trong lúc hàng chục phiên app đang thực thi package đó → cả hệ thống đứng chờ **`library cache lock`** hoặc **`library cache pin`**.
- **Tranh chấp Data Dictionary:** Nhiều phiên cùng thao tác DDL/Sequence/Tablespace gây **`row cache lock`**.
- **Bão Hard Parse / Invalidate Cursor:** Nhiều phiên tranh chấp mutex trên cùng 1 câu SQL gây **`cursor: pin S wait on X`**.

#### 7.2. Script bắt được những bằng chứng gì?
- Cả 3 nhóm sự kiện (`library cache%`, `row cache%`, `cursor: pin%`) đã được đưa trực tiếp vào điều kiện lọc của `probe.sql` (dòng 21–23) và `[1]` của `diag.sql` (dòng 69–71).
- Khi chờ `>= 15s`, script chụp ngay phiên đang giữ lock/pin (blocker) và toàn bộ câu SQL đang bị kẹt ở `[1]` & `[6]`.

---

## PHẦN B — 2 GIỚI HẠN KỸ THUẬT CẦN NÓI THẲNG VỚI KHÁCH HÀNG

---

### Giới hạn 1. Lock ngắn dưới 30 giây (vì sao có thể lọt khe?)

#### Cơ chế hoạt động:
- Script quét theo chu kỳ **`POLL_SEC = 15 giây`** (giây 0, 15, 30, 45) và chỉ kích hoạt khi phiên đã chờ **`WAIT_SEC >= 15 giây`**.
- **Lock `< 15 giây`:** Chưa chạm ngưỡng 15 giây → **cố tình bỏ qua** để không tạo nhiễu từ các tranh chấp thoáng qua bình thường của OLTP.
- **Lock `15 giây – 29 giây`:** Có thể rơi vào "khe giữa 2 nhịp quét". Ví dụ: lock bắt đầu lúc giây `1`, đến giây `15` mới chờ được `14s` (< 15s nên chưa kích hoạt), đến giây `25` app tự commit giải phóng, tới giây `30` probe quét lại thì đã hết lock → **có thể lọt**.
- **Lock `>= 30 giây`:** Chắc chắn bị ít nhất 1 nhịp quét bắt trúng ở trạng thái chờ `>= 15s` → **đảm bảo 100% bị bắt!**

---

### Giới hạn 2. Deadlock (`ORA-00060`) — "Oracle tự cắt deadlock" là sao?

#### 1. Deadlock xảy ra thế nào?
- **Phiên A** đang giữ khóa **Dòng 1**, lại muốn sửa **Dòng 2** (đứng chờ B).
- **Phiên B** đang giữ khóa **Dòng 2**, lại muốn sửa **Dòng 1** (đứng chờ A).
- Hai bên giữ chéo nhau thành vòng tròn — nếu để nguyên sẽ chết đứng mãi mãi.

#### 2. "Oracle tự cắt deadlock" nghĩa là gì?
- Sau khoảng **~3 giây** (trên RAC là tiến trình **GES — Global Enqueue Services** dò vòng chờ xuyên cả 2 node), Oracle tự động phát hiện vòng tròn khóa chéo này.
- Oracle lập tức **chọn 1 trong 2 phiên**, tự hủy (**rollback**) riêng câu lệnh đang đứng chờ của phiên đó và ném lỗi **`ORA-00060: deadlock detected while waiting for resource`** về cho ứng dụng.
- Nhờ vậy vòng lặp bị "cắt đứt" ngay để phiên còn lại tiếp tục chạy — đồng thời Oracle tự ghi chi tiết **Deadlock Graph / Global Wait-For-Graph** (đủ 2 câu SQL, 2 SID, 2 dòng bị khóa) vào `alert.log` và file `.trc`.
  *(Lưu ý: Oracle chỉ rollback câu lệnh bị `ORA-00060`, **không kill session**; ứng dụng nhận `ORA-00060` cần tự `ROLLBACK` hoặc retry.)*

#### 3. Tại sao script polling 15 giây không đảm bảo bắt được Deadlock?
- Vì toàn bộ vòng lặp deadlock chỉ tồn tại **~3 giây** là Oracle đã tự cắt xong — ngắn hơn nhiều so với ngưỡng chờ **15 giây** và chu kỳ quét **15 giây** của script. Khi `probe.sql` quét tới thì trạng thái chờ đó đã biến mất.
- **Cách điều tra chuẩn cho Deadlock:** Luôn kiểm tra trực tiếp **`alert.log` và file `.trc` trên TẤT CẢ các node RAC**:
  ```bash
  grep -n -A 2 -i "deadlock\|ORA-00060" $ORACLE_BASE/diag/rdbms/*/*/trace/alert_*.log | tail -n 20
  grep -n -A 35 "Deadlock graph\|Global Wait-For-Graph" <duong_dan_file_.trc> | head -n 60
  ```
