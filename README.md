# ESP32 Gate Smartlock (Vân tay / Khuôn mặt điện thoại + BLE + Wi-Fi + MQTT)

Hệ thống khóa cổng thông minh sử dụng **ESP32** điều khiển khóa điện 12V qua **3 kênh kết nối**:
1. **BLE (`ESP32-GATE-LOCK`)**: Kết nối trực tiếp tại cổng, không cần Wi-Fi/Internet.
2. **Wi-Fi LAN (`http://esp32-gate.local` hoặc IP LAN)**: Điều khiển nhanh trong mạng Wi-Fi nhà.
3. **MQTT (qua Wi-Fi / 4G)**: Mở cổng từ xa khi vắng nhà.

Mọi lệnh nhạy cảm trên ứng dụng **Flutter** đều dùng xác thực nội bộ của điện thoại (**Vân tay / Face ID (`local_auth`)**) trước khi mở khóa mã bí mật từ Keystore/Keychain và ký gói tin **Challenge-Response HMAC-SHA256** (`nonce` 16 byte dùng 1 lần) gửi tới ESP32. Sinh trắc học được yêu cầu theo mặc định; phương án thay thế bằng thông tin xác thực của thiết bị (PIN/mật khẩu/khoá mẫu) chỉ được bật khi người dùng chủ động tắt tùy chọn **Chỉ dùng Vân tay / Khuôn mặt**.

---

## Bảo mật trên ứng dụng di động

- Các thao tác điều khiển và cấu hình nhạy cảm — mở/giữ mở/khóa cổng, điều khiển thiết bị phụ, kiểm tra PIN, đổi PIN/thời gian giữ mở, nạp cấu hình Wi-Fi/MQTT và thay đổi chính sách xác thực — yêu cầu xác thực nội bộ của thiết bị trước khi thực hiện. Sinh trắc học được yêu cầu theo mặc định.
- Tùy chọn **Chỉ dùng Vân tay / Khuôn mặt** mặc định bật. Khi bật, ứng dụng không tự dùng mật khẩu khóa màn hình làm phương án thay thế; người dùng phải chủ động tắt tùy chọn để cho phép fallback bằng thông tin xác thực của thiết bị.
- Mật khẩu MQTT được lưu bằng `FlutterSecureStorage` thay cho `SharedPreferences`. Khi nâng cấp từ cấu hình cũ, ứng dụng thử di chuyển một lần mật khẩu MQTT đã lưu cũ sang lưu trữ bảo mật và xóa giá trị cũ khỏi `SharedPreferences`; nếu di chuyển thất bại, lần khởi chạy sau có thể thử lại.

Các cơ chế trên là lớp xác thực và bảo vệ dữ liệu trong app, không nhằm tuyên bố bảo vệ thiết bị khỏi mọi dạng chiếm quyền hoặc toàn bộ tình huống bị xâm nhập.

---

## Cấu trúc dự án

- [platformio.ini](platformio.ini) — Cấu hình PlatformIO (`esp32dev`, `min_spiffs.csv`, `NimBLE-Arduino`, `PubSubClient`)
- [include/config.h](include/config.h) — Chân GPIO, thời gian nhả chốt (`4s`), chế độ Fail-Secure / Fail-Safe, PIN mặc định (`123456`)
- [include/security.h](include/security.h) & [src/security.cpp](src/security.cpp) — Xác thực HMAC-SHA256 (`mbedtls`), lưu PIN / Wi-Fi / MQTT vào NVS (`Preferences`), chống dò PIN (khóa 30s sau 5 lần sai)
- [include/gate_controller.h](include/gate_controller.h) & [src/gate_controller.cpp](src/gate_controller.cpp) — Điều khiển Relay khóa cổng 12V, Relay phụ, nút mở trong nhà, cảm biến từ cửa cổng & cảnh báo mở lâu (>45s)
- [include/gate_protocol.h](include/gate_protocol.h) & [src/gate_protocol.cpp](src/gate_protocol.cpp) — Bộ giải mã & thực thi lệnh thống nhất cho BLE, Wi-Fi HTTP và MQTT
- [include/ble_service.h](include/ble_service.h) & [src/ble_service.cpp](src/ble_service.cpp) — BLE GATT Server
- [include/net_service.h](include/net_service.h) & [src/net_service.cpp](src/net_service.cpp) — Wi-Fi STA, mDNS, HTTP REST API và MQTT Client
- [mobile_app/](mobile_app/lib/main.dart) — App Flutter (Vân tay / Face ID + BLE + Wi-Fi LAN + MQTT)
- [.github/workflows/build-mobile.yml](.github/workflows/build-mobile.yml) — GitHub Actions CI tự động build `.apk` (Android) và `.ipa` unsigned (iOS)
- [docs/SO_DO_MACH.md](docs/SO_DO_MACH.md) — Sơ đồ mạch đấu nối 12V & diode bảo vệ
- [tools/monitor/](tools/monitor/README.md) — Dashboard web chạy local, vẽ GPIO và xem sự kiện app–ESP32 qua USB Serial hoặc chế độ mô phỏng

---

## Hướng dẫn nhanh

### 1. Nạp Firmware lên ESP32
```powershell
cd D:\AI\esp32-gate-smartlock
pio run --target upload
pio device monitor
```
*(Mã PIN mặc định ban đầu là **`123456`**. Hãy đổi ngay sau khi kết nối lần đầu trong tab **Cài đặt** của app).*

### 2. Build & Cài App điện thoại qua GitHub Actions
1. Push dự án lên GitHub -> mở tab **Actions** để tải artifact `esp32-gate-smartlock-android-apk` (`app-release.apk`) cho Android, hoặc bấm **Run workflow** để build thêm `esp32-gate-smartlock-unsigned.ipa` cho iPhone (cài qua **Sideloadly** / **AltStore**).
2. Mở app trên điện thoại -> chọn kênh **BLE (Gần)** -> kết nối `ESP32-GATE-LOCK`.
3. Vào tab **Cài đặt** trong app để:
   - Đổi mã PIN mới.
   - Nhập tên/mật khẩu Wi-Fi nhà và bấm **Lưu Wi-Fi xuống ESP32** (không cần nạp lại code).
   - *(Tùy chọn mở từ xa)* Nhập MQTT Broker (ví dụ Mosquitto riêng hoặc `broker.hivemq.com` với Topic Prefix riêng tư) và bấm **Lưu & Gửi MQTT xuống ESP32**.
4. Quay lại tab **Điều khiển** -> bấm **MỞ CỔNG (VÂN TAY / KHUÔN MẶT)** để quét sinh trắc học và mở khóa!

### 3. Mô phỏng đồ họa GPIO và luồng app–ESP32
Xem [tools/monitor/README.md](tools/monitor/README.md) để cài và chạy dashboard. Kết nối ESP32 với PC bằng USB, mở dashboard và chọn cổng COM; điện thoại vẫn điều khiển qua BLE. Bấm **Chạy mô phỏng** để xem giao diện mà chưa cần thiết bị.

## CI và release tự động

- Workflow `CI` chạy build firmware, phân tích/test Flutter và test dashboard monitor trên mỗi push lên `main`/`master`, pull request và manual dispatch.
- Workflow `Build Mobile App` build và tải artifact Android/iOS thủ công.
- Workflow `Release` chạy khi push tag theo mẫu `v*` hoặc manual dispatch với một tag đã tồn tại. Release chứa firmware (`firmware.bin`), APK Android và IPA iOS unsigned.

Để Android release dùng keystore thay vì debug signing, thêm 4 repository secrets: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Có thể tạo giá trị keystore base64 bằng PowerShell:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("D:\duong-dan\upload-keystore.jks"))
```

Nếu chưa cấu hình secrets, workflow vẫn build APK nhưng APK dùng debug signing. iOS release artifact luôn unsigned do GitHub-hosted runner không có signing identity của project.

## Chạy CI/release local trên máy Windows

Script PowerShell [run-local-ci-release.ps1](tools/run-local-ci-release.ps1) chạy build firmware, Flutter analyze/test và monitor tests:

```powershell
.\tools\run-local-ci-release.cmd -Action ci
```

Sau khi commit thay đổi, tạo và push tag để GitHub Release workflow tự build/publish:

```powershell
.\tools\run-local-ci-release.cmd -Action release -Tag v1.0.0
```

Script sẽ yêu cầu xác nhận trước khi tạo/push tag. Dùng `-Force` để bỏ xác nhận hoặc `-NoPush` để chỉ tạo tag local. `-AllowDirty` chỉ dùng với `-Action ci`; release luôn yêu cầu working tree sạch để tránh tạo tag từ commit không chứa các thay đổi đang sửa.
