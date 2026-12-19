# ESP32 Gate Web Controller

This is a standalone browser app for controlling and configuring the gate. It is separate from `tools/monitor`, which remains a read-only GPIO telemetry monitor and simulator.

## Run locally

From the repository root in PowerShell:

```powershell
.\tools\web-controller\run.ps1
```

Open <http://localhost:8766>. `localhost` is required for browser Web Bluetooth and WebAuthn permissions. The app uses Web Bluetooth for nearby control, the ESP32 HTTP API for Wi-Fi LAN, or an MQTT broker WebSocket endpoint. The ESP32's MQTT client still connects to its broker over the configured TCP port.

The browser cannot scan nearby Wi-Fi networks; enter the SSID manually. Use the Flutter app's Android Wi-Fi scanner when you need that feature. PIN and passwords stay in the current page session and are not saved to browser storage. The existing ESP32 protocol authenticates HMAC packets but does not encrypt configuration payloads, so configure credentials only over a trusted connection.

## Browser limits

Web Bluetooth and platform authentication are browser and OS dependent. Current browsers may ask for the device PIN or screen lock instead of fingerprint/face. MQTT control requires a broker with WebSocket support (`ws://` or preferably `wss://`); it does not use the ESP32's raw TCP MQTT port from the browser.
