# Từ Điển Tra Nhanh Mọi Cờ `-` / `--`, Phép So Sánh & Ký Hiệu Shell Trong Bộ Script (`non-cdb/`)

> **Mục đích:** Khách chỉ vào bất kỳ dấu `-...` hay ký hiệu nào trong [`non-cdb/mon.sh`](non-cdb/mon.sh), [`README.md`](README.md), [`WALLET_READONLY_GUIDE.md`](WALLET_READONLY_GUIDE.md) là anh tra ra **ý nghĩa chính xác + ví dụ thực tế + lý do dùng trên Production** trong 3 giây!

---

## 1. Tất cả các cờ `-` / `--` trong `non-cdb/mon.sh`

### 1.1. Nhóm lệnh kết nối & chạy Oracle (`sqlplus`, `timeout`, `flock`)
| Lệnh & Cờ | Xuất hiện ở dòng (`mon.sh`) | Viết tắt của | Ý nghĩa chính xác & Lý do dùng trên Production |
|---|---:|---|---|
| `sqlplus -s` | `75`, `94` | **s**ilent | Chế độ im lặng: ẩn dòng banner bản quyền SQL*Plus, ẩn dấu nhắc `SQL>`, ẩn dòng `Connected/Disconnected`. Nhờ đó `probe.sql` ra đúng 1 dòng sạch `"0 0"` và file `lock_*.log` không có chữ rác. |
| `sqlplus -L` | `75`, `94` | **L**ogon once | **Rất quan trọng cho Production:** Chỉ thử đăng nhập đúng **1 lần duy nhất**. Nếu sai mật khẩu, sai Wallet, hay DB đang down → thoát lỗi ngay lập tức thay vì treo lơ lửng chờ người gõ lại `Enter user-name:`. |
| `flock -n` | `64` | **n**on-blocking | Xin khóa file `mon.lock` dạng **không đứng chờ**: nếu phút trước chưa chạy xong (đang giữ `mon.lock`), lần `crontab` mới sẽ thoát êm ngay, tuyệt đối không xếp chồng nhiều tiến trình `sqlplus` gây nghẽn thêm khi DB đang chậm. |
| `flock -o` | `64` | cl**o**se fd before exec | Đóng file descriptor khóa trước khi gọi lệnh con (`bash "$0" --run`). Tránh trường hợp tiến trình con (`sqlplus`) kế thừa khóa file làm kẹt `mon.lock` ngoài ý muốn. |
| `bash "$0" --run` | `63`, `64` | Cờ tự đặt của script | Tham số đánh dấu "đã lấy được khóa `flock` rồi". Khi `crontab` gọi `mon.sh` không có `--run` → đi xin `flock` rồi tự gọi lại chính mình kèm `--run` để chạy vòng lặp bên dưới. |
| `timeout 10` / `timeout 30` *(**KHÔNG** có `-k`)* | `75`, `94` | Timeout mặc định (`SIGTERM`) | Quá 10s (`probe.sql`) hoặc 30s (`diag.sql`), chỉ gửi tín hiệu **`SIGTERM` (15)** để tiến trình `sqlplus` đóng êm và báo Oracle dọn session. **Chủ đích KHÔNG dùng `-k` (`SIGKILL` / `kill -9`)** vì `kill -9` có thể để lại session mồ côi trên DB! |

### 1.2. Nhóm kiểm tra file & số nguyên trong `if [ ... ]`
| Cờ / Toán tử | Xuất hiện ở dòng (`mon.sh`) | Viết tắt của | Ý nghĩa chính xác |
|---|---:|---|---|
| `[ -f "$FILE" ]` | `47`, `106` | **f**ile | Kiểm tra đường dẫn có tồn tại và là **file thường** (regular file) hay không. |
| `[ ! -r "$FILE" ]` | `54` | `!` (NOT) + **r**eadable | Kiểm tra file **không tồn tại HOẶC không có quyền đọc** (`cwallet.sso`, `sqlnet.ora`, `tnsnames.ora`). Chỉ cần 1 trong 3 file thiếu hoặc sai quyền → thoát `WALLET_FAIL` ngay (Fail-Closed). |
| `-eq` | `80` | **eq**ual (`==`) | Bằng nhau (dùng cho số nguyên): `[ "$rc_d" -eq 0 ]` → mã thoát bằng `0`. |
| `-ne` | `97` | **n**ot **e**qual (`!=`) | Khác nhau (số nguyên): `[ "$RC" -ne 0 ]` → mã thoát khác `0` (có lỗi). |
| `-gt` | `47`, `80`, `83`, `101`, `103` | **g**reater **t**han (`>`) | Lớn hơn (số nguyên): `[ "$LOCK_CNT" -gt 0 ]` → có ít nhất 1 phiên chờ lock. |
| `-lt` | `38`, `42`, `114` | **l**ess **t**han (`<`) | Nhỏ hơn (số nguyên): `[ "$i" -lt "$TICKS" ]` → chưa phải nhịp cuối thì mới `sleep`. |
| `-ge` | `107` | **g**reater or **e**qual (`>=`) | Lớn hơn hoặc bằng (số nguyên): thời gian từ lần chụp `LONG_TX` trước `>= 180` giây. |
| `!=` | `63` | Not equal (chuỗi) | So sánh **chuỗi ký tự** khác nhau: `[ "${1:-}" != "--run" ]`. *(Lưu ý: `-ne` cho số, `!=` cho chuỗi.)* |
| `=~` | `38`, `97` | Regex match | So khớp biểu thức chính quy trong `[[ ... ]]`:<br>• `^[0-9]+$` → đúng là chuỗi chữ số nguyên dương.<br>• `^[0-9]+[[:space:]]+[0-9]+$` → đúng là 2 số nguyên cách nhau bằng khoảng trắng (`"2 0"`). |

### 1.3. Nhóm xử lý file, thư mục, log & đọc biến (`mkdir`, `mv`, `wc`, `find`, `grep`, `read`)
| Lệnh & Cờ | Xuất hiện ở dòng (`mon.sh`) | Viết tắt của | Ý nghĩa chính xác |
|---|---:|---|---|
| `mkdir -p` | `44` | **p**arents | Tạo thư mục kể cả thư mục cha nếu chưa có, và **không báo lỗi** nếu thư mục đã tồn tại. |
| `mv -f` | `48`, `87` | **f**orce | Đổi tên / di chuyển và **ghi đè thẳng không hỏi xác nhận** (`y/n`) — bắt buộc khi chạy tự động trong `crontab` (`monitor.log` → `monitor.log.1`, hoặc `.log` → `.log.err`). |
| `wc -c` | `47` | **c**haracters / bytes | Đếm chính xác kích thước file tính theo **byte** (`wc -c < monitor.log`) để so với ngưỡng `5242880` (5 MB). |
| `find ... -name "..."` | `69` | **name** pattern | Tìm file khớp tên mẫu `lock_*.log*` (bao gồm cả `lock_*.log` lẫn `lock_*.log.err`). |
| `find ... -mtime +7` | `69` | **m**odification **time** | Lọc file có thời điểm sửa đổi cuối cùng cũ hơn `7` ngày. **Dấu `+` nghĩa là "lớn hơn hẳn"** (tức `>= 8` ngày tuổi, tính tròn ngày `24h`). |
| `find ... -delete` | `69` | **delete** | Xóa trực tiếp các file tìm thấy (an toàn hơn truyền qua `rm`, không gặp lỗi tên file có dấu cách). |
| `grep -c` | `78` | **c**ount | Không in nội dung dòng, chỉ **đếm số dòng khớp** chuỗi `^=== DIAG_COMPLETE ===`. |
| `grep -cE` | `79` | **c**ount + **E**xtended regex | Gộp `-c` (đếm dòng) và `-E` (cho phép dùng dấu `\|` là HOẶC): đếm số dòng bắt đầu bằng `ORA-` **HOẶC** `SP2-` (`^(ORA-\|SP2-)`). |
| `read -r` | `100` | **r**aw | Đọc dữ liệu nguyên bản vào biến `LOCK_CNT` và `LONGTX_CNT`, không diễn giải dấu gạch chéo ngược `\`. *(Khác với `-r` trong `[ ! -r file ]` là kiểm tra quyền đọc file!)* |

> **Mẹo nhớ nhanh 2 cặp cờ trùng chữ nhưng khác lệnh (hay bị hỏi bẫy!):**
> - **`-r`**: Trong `[ ! -r "$file" ]` = **r**eadable (file đọc được không?); còn trong `read -r` = **r**aw (đọc nguyên bản không escape `\`).
> - **`-c`**: Trong `wc -c` = đếm **byte**; còn trong `grep -c` = đếm **số dòng khớp**.
> - **`-f`**: Trong `[ -f "$file" ]` = kiểm tra **file thường**; còn trong `mv -f` = **force** (ghi đè không hỏi).
> - **`-n`**: Trong `flock -n` = **non-blocking** (không chờ khóa); còn trong `bash -n` = **noexec** (chỉ kiểm tra cú pháp, không chạy thật).

---

## 2. Tất cả các cờ `-` trong Tài liệu Cài đặt, Wallet & Rollback (`README.md` & `WALLET_READONLY_GUIDE.md`)

### 2.1. Công cụ Oracle Wallet (`mkstore`)
| Cờ | Ý nghĩa chính xác | Ví dụ trong hướng dẫn |
|---|---|---|
| `-wrl <thư_mục>` | **W**allet **R**esource **L**ocator — chỉ định đường dẫn thư mục chứa Oracle Wallet (tạo `ewallet.p12` & `cwallet.sso` ở đó). | `mkstore -wrl /home/oracle/monitor_script/wallet -create` |
| `-create` | Khởi tạo mới kho Wallet (tạo sẵn cả `ewallet.p12` có mật khẩu lẫn `cwallet.sso` auto-login). | `mkstore -wrl .../wallet -create` |
| `-createCredential <alias> <user>` | Lưu cặp `<username/password>` vào Wallet gắn với tên TNS alias `<alias>` (hỏi nhập mật khẩu tương tác để không lưu vào `history`). | `mkstore -wrl .../wallet -createCredential MON_LOCK_RO mon_lock_ro` |
| `-listCredential` | Liệt kê các TNS alias và username đang lưu trong Wallet (**không bao giờ** hiện mật khẩu). | `mkstore -wrl .../wallet -listCredential` |
| `-modifyCredential` | Đổi mật khẩu của một alias đã có trong Wallet (dùng khi xoay vòng mật khẩu định kỳ). | `mkstore -wrl .../wallet -modifyCredential MON_LOCK_RO mon_lock_ro` |
| `-deleteCredential` | Xóa một alias khỏi Wallet. | `mkstore -wrl .../wallet -deleteCredential MON_LOCK_RO` |

### 2.2. Các lệnh vận hành Linux / Oracle hay dùng khi cài đặt & rollback
| Lệnh & Cờ | Ý nghĩa chính xác |
|---|---|
| `bash -n mon.sh` | **n**oexec — chỉ kiểm tra lỗi cú pháp Bash (syntax check), **không thực thi** dòng lệnh nào. |
| `crontab -e` | **e**dit — mở trình soạn thảo để thêm/sửa hoặc comment `#` tắt lịch cron của user hiện tại (`oracle`). |
| `crontab -l` | **l**ist — xem danh sách lịch cron đang cấu hình (chỉ xem, không sửa). |
| `ps -ef` | **e**very process + **f**ull format — liệt kê toàn bộ tiến trình đang chạy kèm user, PID, PPID và lệnh đầy đủ. |
| `grep -v grep` | in**v**ert match — loại bỏ chính dòng tiến trình `grep` khỏi kết quả `ps -ef \| grep ...`. |
| `grep -n -A 2 -i` | Dùng khi tra `alert.log` tìm Deadlock:<br>• `-n`: hiện **số dòng**.<br>• `-A 2`: in thêm **2 dòng phía sau** (**A**fter) dòng khớp.<br>• `-i`: không phân biệt chữ HOA/thường (**i**gnore case). |
| `ls -1` | Liệt kê mỗi tên file trên **1 dòng** (dùng ghép với `\| wc -l` để đếm tổng số file trong `adump`). |
| `ls -la` | `-l` (long: hiện quyền, chủ sở hữu, dung lượng, ngày giờ) + `-a` (all: hiện cả file ẩn). |
| `wc -l` | Đếm số **dòng** (**l**ines). |
| `df -h` | **h**uman-readable — xem dung lượng ổ đĩa trống theo đơn vị `GB`/`MB` dễ đọc. |
| `tail -n 20` / `head -n 60` | Xem `20` dòng cuối (`tail`) / `60` dòng đầu (`head`) của file log/trace. |
| `srvctl config database -d <DB>` | `-d` (**d**atabase unique name) — xem cấu hình RAC (Oracle Home, instance, node) của DB đó. |
| `rm -rf <thư_mục>` | `-r` (**r**ecursive: xóa cả thư mục con bên trong) + `-f` (**f**orce: xóa không hỏi xác nhận) — dùng ở bước cuối cùng của Rollback sau khi đã copy log ra ngoài. |

---

## 3. Các Ký Hiệu Đặc Biệt Trong Bash (Hay Bị Hỏi Kèm Dấu `-`)

| Ký hiệu | Xuất hiện ở đâu | Ý nghĩa chính xác |
|---|---|---|
| `${VAR:-default}` | Dòng `21–35`, `52–53`, `63` | Nếu biến `VAR` chưa đặt hoặc rỗng thì dùng giá trị `default`; nếu đã truyền từ ngoài (VD trên dòng `crontab`) thì dùng giá trị bên ngoài. |
| `>/dev/null 2>&1` | Dòng `crontab` (`11`) | Đẩy toàn bộ output chuẩn (`1` → `/dev/null`) và lỗi (`2` → nhập chung vào `1`) đi bỏ, tránh `crontab` gửi hàng nghìn email nội bộ (`mailx`) làm đầy `/var/spool/mail`. *(Mọi trạng thái thật của script đều đã được ghi gọn vào `$LOG/monitor.log`.)* |
| `> "$out" 2>&1` | Dòng `75` | Ghi đè toàn bộ kết quả chuẩn (`1`) **và** thông báo lỗi (`2`) của `diag.sql` vào chung 1 file `$out`. |
| `>> "$LOG/monitor.log"` | Dòng `55`, `81`, `84`, `88`, `98` | Ghi **nối tiếp vào cuối file** (append — không xóa nội dung cũ). |
| `>&2` | Dòng `56` | Chuyển hướng thông báo lỗi ra luồng lỗi chuẩn (`stderr`) để phân biệt với output thường (`stdout`). |
| `2>/dev/null` | Dòng `69`, `78`, `79`, `106` | Ẩn các thông báo lỗi phụ không cần thiết (VD file chưa tồn tại lần chạy đầu) để không làm rác màn hình/log. |
| `<<< "$OUT_TRIM"` | Dòng `100` | Here-string: đưa trực tiếp giá trị chuỗi `$OUT_TRIM` làm đầu vào cho lệnh `read -r` (không cần tạo subshell qua `echo ... \| read`). |
| `$?` | Dòng `76`, `95` | Mã thoát (exit code) của câu lệnh vừa chạy ngay trước đó (`0` = thành công, khác `0` = lỗi; riêng `124` = bị lệnh `timeout` ngắt quá giờ). |
| `$(( ... ))` | Dòng `41`, `107` | Tính toán số học số nguyên trong Bash (VD: `$((60 / POLL_SEC))` hoặc `$((NOW_EPOCH - LAST_EPOCH))`). |
| `&&` và `\|\|` | Dòng `18`, `42`, `47`, `54`, `78`, `80`, `97`, `106` | • `A && B`: chạy/đúng `A` **VÀ** tiếp tục `B`.<br>• `A \|\| B`: `A` sai/lỗi **HOẶC** thì chạy `B` (dùng làm fallback gọn như `\|\| has_end=0`). |
| `&1`, `&2` | Trong `probe.sql` & `diag.sql` | Tham số vị trí truyền từ `mon.sh` vào SQL*Plus (`@probe.sql 15 2` → `&1 = 15`, `&2 = 2`; `@diag.sql 2 30` → `&1 = 2`, `&2 = 30`). |
| `(+)` | Dòng `166–167` (`diag.sql`) | Ký hiệu `LEFT OUTER JOIN` cổ điển của Oracle: giữ toàn bộ dòng của bảng bên trái (`oc` = `gv$open_cursor`) kể cả khi không tìm thấy dòng khớp trong bảng bên phải (`q` = `gv$sql`). |
| `/*+ INLINE */` | Dòng `137` (`diag.sql`) | Oracle Optimizer Hint: ép bộ tối ưu gộp CTE `locked_objs` trực tiếp vào câu query trong RAM, không tạo bảng tạm ghi ra `TEMP` tablespace. |
| `/* LOCKMON_0 */` .. `/* LOCKMON_7 */` | `probe.sql` & `diag.sql` | Chú thích đánh dấu (tag) trong SQL text — không thay đổi kết quả chạy, chỉ giúp DBA dùng `WHERE sql_text LIKE 'SELECT /* LOCKMON\_%'` trong `GV$SQL` để đo chính xác CPU/thời gian chạy của từng câu query trên Production. |
