# Sơ đồ đấu nối & Phần cứng ESP32 Gate Smartlock

> [!CAUTION]
> **An toàn điện cổng ngoài trời:** Nguồn khóa cổng 12V (đặc biệt khóa chốt điện từ / nam châm điện) sinh ra **suất điện động ngược (flyback spike)** rất lớn khi ngắt cuộn dây, dễ làm treo hoặc reset ESP32. Bắt buộc mắc **diode dập xung ngược `1N5408` hoặc `1N4007`** song song ngược cực ngay tại 2 đầu cuộn dây khóa 12V!

## 1. Linh kiện cần chuẩn bị

1. **ESP32 DevKit V1** (WROOM-32, dùng `min_spiffs.csv` cho cả BLE + Wi-Fi).
2. **Nguồn tổ ong / Adapter 12V DC - 2A đến 5A** (cấp cho khóa cổng điện 12V).
3. **Mạch hạ áp DC-DC Buck 12V -> 5V** (LM2596 hoặc MP1584) cấp vào chân `VIN (5V)` của ESP32 và `VCC` của module relay.
4. **Module 2 Relay 5V có Optocoupler cách ly**:
   - **Relay 1 (`GPIO 26`)**: Đóng/ngắt nguồn 12V cho khóa chốt điện từ / nam châm điện.
   - **Relay 2 (`GPIO 27`)**: Đèn báo cổng / chuông cửa phụ (tùy chọn).
5. **Diode dập xung ngược `1N5408` (hoặc `1N4007`)** gắn song song tại 2 dây khóa 12V (vạch trắng `Cathode` nối vào cực `+12V`, `Anode` nối vào `-`).
6. **Công tắc từ cửa cổng (Magnetic Reed Switch)** gắn vào `GPIO 32` và `GND` để phát hiện cửa đang mở hay đã đóng.
7. **Nút nhấn Exit gắn trong nhà** nối giữa `GPIO 33` và `GND` để mở cổng nhanh từ bên trong không cần điện thoại.
8. **Buzzer 5V** gắn vào `GPIO 25` và `GND`.

---

## 2. Sơ đồ khối đấu nối

```mermaid
flowchart LR
    PSU12["Nguồn 12V DC (2A-5A)"] --> BUCK["Buck 12V -> 5V"]
    BUCK --> ESP["ESP32 DevKit V1 (VIN 5V)"]
    BUCK --> RELAY_VCC["Module 2 Relay 5V (VCC)"]

    ESP -->|GPIO 26| R1["Relay 1 (Khóa cổng 12V)"]
    PSU12 -->|+12V| R1
    R1 -->|COM/NO hoặc NC| LOCK["Khóa điện 12V + Diode 1N5408 ngược cực"]

    ESP -->|GPIO 27| R2["Relay 2 (Đèn/Chuông phụ)"]
    ESP -->|GPIO 25| BUZ["Buzzer 5V"]
    ESP -->|GPIO 32| REED["Công tắc từ cửa cổng (GND)"]
    ESP -->|GPIO 33| BTN["Nút nhấn mở từ trong nhà (GND)"]
```

---

## 3. Bảng chân GPIO ESP32

| Chân ESP32 | Chức năng | Ghi chú cấu hình (`include/config.h`) |
|---|---|---|
| `GPIO 26` | **Relay 1 — Khóa cổng 12V** | Mặc định chế độ **Fail-Secure (`LOCK_IS_FAIL_SAFE 0`)**: kích relay 4 giây để mở chốt. Nếu dùng khóa nam châm giữ điện liên tục, đặt `LOCK_IS_FAIL_SAFE 1` và đấu tiếp điểm **NC** hoặc điều chỉnh logic relay. |
| `GPIO 27` | **Relay 2 — Đèn / Chuông phụ** | Sáng theo thời gian mở khóa hoặc nháy khi bấm Chuông cổng. |
| `GPIO 25` | **Buzzer 5V** | Bíp xác nhận mở/khóa và nhắc nếu cửa mở quá 45 giây. |
| `GPIO 32` | **Cảm biến từ cửa cổng** | `INPUT_PULLUP`: nối với `GND` khi cửa đóng (`DOOR_CLOSED_STATE LOW`). |
| `GPIO 33` | **Nút nhấn mở trong nhà** | `INPUT_PULLUP`: bấm xuống `GND` để mở khóa cổng 4 giây. |
| `GPIO 2` | **LED trạng thái** | LED tích hợp trên board ESP32. |
