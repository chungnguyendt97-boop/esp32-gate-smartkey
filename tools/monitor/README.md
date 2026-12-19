# ESP32 GPIO Monitor

A read-only local web dashboard that draws the project's GPIO map and reports app commands, authentication results, and observed pin levels from ESP32 USB Serial. A built-in demo animates the same view without connecting hardware.

## Run

From the repository root in PowerShell:

```powershell
py -m pip install -r tools/monitor/requirements.txt
py tools/monitor/serial_monitor.py
```

Open `http://127.0.0.1:8765`, select the ESP32 COM port, and click **Kết nối USB**. Keep the phone connected to `ESP32-GATE-LOCK` over BLE and use the app; the dashboard shows command/auth events and GPIO transitions. The serial link uses 115200 baud. Close PlatformIO Device Monitor first if it owns the same COM port.

Click **Chạy mô phỏng** to preview the dashboard without an ESP32. Demo events are clearly labeled and never drive hardware.

On Windows, start the monitor directly in demo mode with:

```powershell
.\tools\monitor\run-demo.ps1
```

The script opens `http://127.0.0.1:8765` and starts the GPIO simulation automatically. Press `Ctrl+C` in the terminal to stop it.

## GPIO display

The diagram follows `include/config.h`: GPIO26 lock relay, GPIO27 auxiliary relay, GPIO25 buzzer, GPIO2 status LED, GPIO32 door sensor, GPIO33 indoor exit button. Relay outputs are active-low; the sensor reads LOW when the door is closed, and the button is active-low.

The serial reader accepts only JSON lines prefixed `[MON]`. The web server binds to `127.0.0.1`; its endpoints only manage the local serial reader and demo, and cannot control the gate. It does not collect HMAC packets, PINs, nonces, or Wi-Fi/MQTT credentials.

## Checks

```powershell
py -m unittest discover -s tools/monitor/tests
pio run
```
