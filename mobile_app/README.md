# Gate Smartlock Mobile App

Flutter companion app for controlling the ESP32 gate lock over BLE, Wi-Fi LAN, or MQTT. Biometric verification protects control actions; the ESP32 independently validates commands with PIN-based HMAC.

## Local setup

Install Flutter, Android Studio with an Android SDK, and Xcode for iOS builds. From this directory run:

```sh
flutter pub get
flutter create . --platforms=android,ios
python scripts/configure_platforms.py
```

The repository ignores generated `android/` and `ios/` folders; regenerate them before native builds. The configuration script adds app-specific BLE, Wi-Fi scan, local network, and biometric settings.

## Build and validate

```sh
flutter analyze
flutter test
flutter build apk --release
flutter build ipa --release
```

Android builds require the Android SDK and JDK 17. iOS builds require macOS with Xcode and CocoaPods. Release packages must use a project-owned application identifier and signing credentials; generated Flutter defaults are for local development only.

## Security notes

Change the ESP32's default PIN (`123456`) before deployment. HMAC authenticates commands but does not encrypt Wi-Fi or MQTT configuration payloads, so configure credentials only over a trusted link. Never commit device PINs, Wi-Fi credentials, or signing keys.
