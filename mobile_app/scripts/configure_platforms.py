#!/usr/bin/env python3
"""Patch Flutter-generated platform files with biometric, BLE, Wi-Fi, and LAN settings."""

from pathlib import Path
import plistlib
import re


ROOT = Path(__file__).resolve().parent.parent

ANDROID_WIFI_SCAN_HANDLER = """
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gate_smartlock/wifi_scan")
            .setMethodCallHandler { call, result ->
                if (call.method == "scanNearbyWifi") {
                    scanNearbyWifi(result)
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun scanNearbyWifi(result: MethodChannel.Result) {
        if (checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(mapOf("status" to "permissionDenied", "accessPoints" to emptyList<Any>()))
            return
        }

        val locationManager = getSystemService(LocationManager::class.java)
        val locationEnabled = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                locationManager?.isLocationEnabled == true
            } else {
                locationManager?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true ||
                    locationManager?.isProviderEnabled(LocationManager.NETWORK_PROVIDER) == true
            }
        } catch (_: Exception) {
            false
        }
        if (!locationEnabled) {
            result.success(mapOf("status" to "locationDisabled", "accessPoints" to emptyList<Any>()))
            return
        }

        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        if (wifiManager == null) {
            result.success(mapOf("status" to "unsupported", "accessPoints" to emptyList<Any>()))
            return
        }
        if (!wifiManager.isWifiEnabled) {
            result.success(mapOf("status" to "wifiDisabled", "accessPoints" to emptyList<Any>()))
            return
        }

        val handler = Handler(Looper.getMainLooper())
        var receiver: BroadcastReceiver? = null
        var timeout: Runnable? = null
        var finished = false
        fun finish(status: String) {
            if (finished) return
            finished = true
            timeout?.let(handler::removeCallbacks)
            receiver?.let {
                try {
                    unregisterReceiver(it)
                } catch (_: IllegalArgumentException) {
                    // The receiver may not have been registered if setup failed.
                }
            }
            var resultStatus = status
            val accessPoints: List<Map<String, Any>> = try {
                wifiManager.scanResults.map {
                    mapOf(
                        "ssid" to it.SSID,
                        "rssi" to it.level,
                        "capabilities" to it.capabilities,
                    )
                }
            } catch (_: SecurityException) {
                resultStatus = "permissionDenied"
                emptyList()
            }
            if (resultStatus == "ready" && accessPoints.isEmpty()) {
                resultStatus = "empty"
            }
            result.success(mapOf("status" to resultStatus, "accessPoints" to accessPoints))
        }

        val scanReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == WifiManager.SCAN_RESULTS_AVAILABLE_ACTION) {
                    finish("ready")
                }
            }
        }
        receiver = scanReceiver
        timeout = Runnable { finish("failed") }

        try {
            val filter = IntentFilter(WifiManager.SCAN_RESULTS_AVAILABLE_ACTION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(scanReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                registerReceiver(scanReceiver, filter)
            }
            timeout?.let { handler.postDelayed(it, 15000) }
            if (!wifiManager.startScan()) {
                finish("failed")
            }
        } catch (_: SecurityException) {
            finish("permissionDenied")
        } catch (_: Exception) {
            finish("failed")
        }
    }
"""

ANDROID_WIFI_SCAN_HANDLER_JAVA = """
    private Handler wifiScanHandler = new Handler(Looper.getMainLooper());
    private BroadcastReceiver wifiScanReceiver;
    private Runnable wifiScanTimeout;
    private MethodChannel.Result wifiScanPendingResult;
    private WifiManager wifiScanManager;
    private boolean wifiScanFinished;

    @Override
    public void configureFlutterEngine(FlutterEngine flutterEngine) {
        super.configureFlutterEngine(flutterEngine);
        new MethodChannel(flutterEngine.getDartExecutor().getBinaryMessenger(), "gate_smartlock/wifi_scan")
                .setMethodCallHandler((call, result) -> {
                    if ("scanNearbyWifi".equals(call.method)) {
                        scanNearbyWifi(result);
                    } else {
                        result.notImplemented();
                    }
                });
    }

    private void scanNearbyWifi(MethodChannel.Result result) {
        if (wifiScanPendingResult != null) {
            result.success(wifiScanResponse("failed", new ArrayList<>()));
            return;
        }
        if (checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)
                != PackageManager.PERMISSION_GRANTED) {
            result.success(wifiScanResponse("permissionDenied", new ArrayList<>()));
            return;
        }

        LocationManager locationManager = getSystemService(LocationManager.class);
        boolean locationEnabled;
        try {
            locationEnabled = locationManager != null
                    && (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                        ? locationManager.isLocationEnabled()
                        : locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER)
                            || locationManager.isProviderEnabled(LocationManager.NETWORK_PROVIDER));
        } catch (Exception exception) {
            locationEnabled = false;
        }
        if (!locationEnabled) {
            result.success(wifiScanResponse("locationDisabled", new ArrayList<>()));
            return;
        }

        wifiScanManager = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        if (wifiScanManager == null) {
            result.success(wifiScanResponse("unsupported", new ArrayList<>()));
            return;
        }
        if (!wifiScanManager.isWifiEnabled()) {
            result.success(wifiScanResponse("wifiDisabled", new ArrayList<>()));
            return;
        }

        wifiScanPendingResult = result;
        wifiScanFinished = false;
        wifiScanReceiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                if (intent != null && WifiManager.SCAN_RESULTS_AVAILABLE_ACTION.equals(intent.getAction())) {
                    finishWifiScan("ready");
                }
            }
        };
        wifiScanTimeout = () -> finishWifiScan("failed");

        try {
            IntentFilter filter = new IntentFilter(WifiManager.SCAN_RESULTS_AVAILABLE_ACTION);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(wifiScanReceiver, filter, Context.RECEIVER_NOT_EXPORTED);
            } else {
                registerReceiver(wifiScanReceiver, filter);
            }
            wifiScanHandler.postDelayed(wifiScanTimeout, 15000);
            if (!wifiScanManager.startScan()) {
                finishWifiScan("failed");
            }
        } catch (SecurityException exception) {
            finishWifiScan("permissionDenied");
        } catch (Exception exception) {
            finishWifiScan("failed");
        }
    }

    private void finishWifiScan(String status) {
        if (wifiScanFinished || wifiScanPendingResult == null) return;
        wifiScanFinished = true;
        if (wifiScanTimeout != null) wifiScanHandler.removeCallbacks(wifiScanTimeout);
        if (wifiScanReceiver != null) {
            try {
                unregisterReceiver(wifiScanReceiver);
            } catch (IllegalArgumentException exception) {
                // The receiver may not have been registered if setup failed.
            }
        }

        List<Map<String, Object>> accessPoints = new ArrayList<>();
        try {
            for (ScanResult accessPoint : wifiScanManager.getScanResults()) {
                Map<String, Object> item = new HashMap<>();
                item.put("ssid", accessPoint.SSID);
                item.put("rssi", accessPoint.level);
                item.put("capabilities", accessPoint.capabilities);
                accessPoints.add(item);
            }
        } catch (SecurityException exception) {
            status = "permissionDenied";
        }
        if ("ready".equals(status) && accessPoints.isEmpty()) status = "empty";

        MethodChannel.Result pendingResult = wifiScanPendingResult;
        wifiScanPendingResult = null;
        wifiScanReceiver = null;
        wifiScanTimeout = null;
        pendingResult.success(wifiScanResponse(status, accessPoints));
    }

    private Map<String, Object> wifiScanResponse(String status, List<Map<String, Object>> accessPoints) {
        Map<String, Object> response = new HashMap<>();
        response.put("status", status);
        response.put("accessPoints", accessPoints);
        return response;
    }
"""


def patch_android_manifest() -> None:
    manifest_path = ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
    if not manifest_path.exists():
        return

    text = manifest_path.read_text(encoding="utf-8")

    if "xmlns:tools=" not in text:
        text = text.replace(
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android"',
            '<manifest xmlns:android="http://schemas.android.com/apk/res/android"\n    xmlns:tools="http://schemas.android.com/tools"',
            1,
        )

    permissions = [
        '<uses-permission android:name="android.permission.INTERNET" />',
        '<uses-permission android:name="android.permission.USE_BIOMETRIC" />',
        '<uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" tools:targetApi="s" />',
        '<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />',
        '<uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />',
        '<uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />',
        '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />',
        '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />',
        '<uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />',
        '<uses-permission android:name="android.permission.CHANGE_WIFI_STATE" />',
        '<uses-feature android:name="android.hardware.bluetooth_le" android:required="true" />',
    ]

    missing = [p for p in permissions if p.split('"')[1] not in text]
    if missing:
        block = "    " + "\n    ".join(missing) + "\n\n    <application"
        text = text.replace("<application", block, 1)

    text = re.sub(
        r'<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"[^>]*/>',
        '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />',
        text,
    )

    if "android:usesCleartextTraffic=" not in text:
        text = text.replace(
            "<application",
            '<application\n        android:usesCleartextTraffic="true"',
            1,
        )

    text = re.sub(r'android:label="[^"]*"', 'android:label="Gate Smartlock"', text, count=1)
    manifest_path.write_text(text, encoding="utf-8")
    print(f"Patched {manifest_path}")


def patch_android_main_activity() -> None:
    """local_auth requires FlutterFragmentActivity instead of FlutterActivity on Android."""
    kotlin_dir = ROOT / "android" / "app" / "src" / "main" / "kotlin"
    java_dir = ROOT / "android" / "app" / "src" / "main" / "java"

    for base_dir in (kotlin_dir, java_dir):
        if not base_dir.exists():
            continue
        for file_path in base_dir.rglob("MainActivity.*"):
            text = file_path.read_text(encoding="utf-8")
            text = text.replace(
                "io.flutter.embedding.android.FlutterActivity",
                "io.flutter.embedding.android.FlutterFragmentActivity",
            )
            text = re.sub(r":\s*FlutterActivity\s*\(\)", ": FlutterFragmentActivity()", text)
            text = re.sub(r"extends\s+FlutterActivity\b", "extends FlutterFragmentActivity", text)
            if file_path.suffix == ".kt":
                text = patch_android_wifi_scan_handler(text)
            elif file_path.suffix == ".java":
                text = patch_android_wifi_scan_handler_java(text)
            file_path.write_text(text, encoding="utf-8")
            print(f"Patched {file_path} -> FlutterFragmentActivity")


def patch_android_wifi_scan_handler(text: str) -> str:
    if "gate_smartlock/wifi_scan" in text:
        return text
    if "configureFlutterEngine(" in text:
        raise RuntimeError("Cannot install Wi-Fi scanner into a customized MainActivity.")

    imports = [
        "import android.content.BroadcastReceiver",
        "import android.content.Context",
        "import android.content.Intent",
        "import android.content.IntentFilter",
        "import android.content.pm.PackageManager",
        "import android.location.LocationManager",
        "import android.net.wifi.WifiManager",
        "import android.os.Build",
        "import android.os.Handler",
        "import android.os.Looper",
        "import io.flutter.embedding.engine.FlutterEngine",
        "import io.flutter.plugin.common.MethodChannel",
    ]
    package_match = re.search(r"(?m)^package [^\r\n]+\r?\n", text)
    if not package_match:
        raise RuntimeError("Could not find the package declaration in MainActivity.kt.")
    existing_imports = set(re.findall(r"(?m)^import [^\r\n]+", text))
    missing_imports = [item for item in imports if item not in existing_imports]
    text = (
        text[: package_match.end()]
        + "\n"
        + "\n".join(missing_imports)
        + text[package_match.end() :]
    )

    class_match = re.search(
        r"(?m)^class\s+MainActivity\s*:\s*FlutterFragmentActivity\s*\(\s*\)\s*(\{)?\s*$",
        text,
    )
    if not class_match:
        raise RuntimeError("Could not find the generated MainActivity class declaration.")

    if class_match.group(1):
        closing_brace = text.rfind("}")
        if closing_brace < class_match.end():
            raise RuntimeError("Could not find the end of MainActivity.")
        return text[:closing_brace] + ANDROID_WIFI_SCAN_HANDLER + "\n" + text[closing_brace:]

    replacement = (
        "class MainActivity : FlutterFragmentActivity() {\n"
        + ANDROID_WIFI_SCAN_HANDLER
        + "\n}"
    )
    return text[: class_match.start()] + replacement + text[class_match.end() :]


def patch_android_wifi_scan_handler_java(text: str) -> str:
    if "gate_smartlock/wifi_scan" in text:
        return text
    if "configureFlutterEngine(" in text:
        raise RuntimeError("Cannot install Wi-Fi scanner into a customized MainActivity.")

    imports = [
        "import android.content.BroadcastReceiver;",
        "import android.content.Context;",
        "import android.content.Intent;",
        "import android.content.IntentFilter;",
        "import android.content.pm.PackageManager;",
        "import android.location.LocationManager;",
        "import android.net.wifi.ScanResult;",
        "import android.net.wifi.WifiManager;",
        "import android.os.Build;",
        "import android.os.Handler;",
        "import android.os.Looper;",
        "import io.flutter.embedding.engine.FlutterEngine;",
        "import io.flutter.plugin.common.MethodChannel;",
        "import java.util.ArrayList;",
        "import java.util.HashMap;",
        "import java.util.List;",
        "import java.util.Map;",
    ]
    package_match = re.search(r"(?m)^package [^\r\n]+;\r?\n", text)
    if not package_match:
        raise RuntimeError("Could not find the package declaration in MainActivity.java.")
    existing_imports = set(re.findall(r"(?m)^import [^\r\n]+;", text))
    missing_imports = [item for item in imports if item not in existing_imports]
    text = (
        text[: package_match.end()]
        + "\n"
        + "\n".join(missing_imports)
        + text[package_match.end() :]
    )

    class_match = re.search(
        r"(?m)^(?:public\s+)?class\s+MainActivity\s+extends\s+FlutterFragmentActivity\s*\{",
        text,
    )
    if not class_match:
        raise RuntimeError("Could not find the generated MainActivity class declaration.")
    closing_brace = text.rfind("}")
    if closing_brace < class_match.end():
        raise RuntimeError("Could not find the end of MainActivity.")
    return text[:closing_brace] + ANDROID_WIFI_SCAN_HANDLER_JAVA + "\n" + text[closing_brace:]


def patch_android_gradle() -> None:
    for name in ("build.gradle.kts", "build.gradle"):
        gradle_path = ROOT / "android" / "app" / name
        if not gradle_path.exists():
            continue
        text = gradle_path.read_text(encoding="utf-8")
        text = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 23", text)
        text = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 23", text)

        if name == "build.gradle.kts" and "keystorePropertiesFile" not in text:
            imports = (
                "import java.io.FileInputStream\n"
                "import java.util.Properties\n\n"
            )
            if "import java.io.FileInputStream" not in text:
                text = imports + text

            properties = (
                "\nval keystorePropertiesFile = rootProject.file(\"key.properties\")\n"
                "val keystoreProperties = Properties()\n"
                "if (keystorePropertiesFile.exists()) {\n"
                "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
                "}\n"
            )
            android_match = re.search(r"(?m)^android \{", text)
            if android_match:
                text = text[: android_match.start()] + properties + "\n" + text[android_match.start() :]

            signing_configs = (
                "    signingConfigs {\n"
                "        if (keystorePropertiesFile.exists()) {\n"
                "            create(\"release\") {\n"
                "                keyAlias = keystoreProperties.getProperty(\"keyAlias\")\n"
                "                keyPassword = keystoreProperties.getProperty(\"keyPassword\")\n"
                "                storeFile = rootProject.file(keystoreProperties.getProperty(\"storeFile\"))\n"
                "                storePassword = keystoreProperties.getProperty(\"storePassword\")\n"
                "            }\n"
                "        }\n"
                "    }\n\n"
            )
            default_match = re.search(r"(?m)^    defaultConfig \{", text)
            if default_match:
                text = text[: default_match.start()] + signing_configs + text[default_match.start() :]

            text = re.sub(
                r"signingConfig\s*=\s*signingConfigs\.getByName\(\"debug\"\)",
                (
                    "signingConfig =\n"
                    "                if (keystorePropertiesFile.exists()) {\n"
                    "                    signingConfigs.getByName(\"release\")\n"
                    "                } else {\n"
                    "                    signingConfigs.getByName(\"debug\")\n"
                    "                }"
                ),
                text,
            )

        gradle_path.write_text(text, encoding="utf-8")
        print(f"Patched {gradle_path}")


def patch_ios_plist() -> None:
    plist_path = ROOT / "ios" / "Runner" / "Info.plist"
    if not plist_path.exists():
        return

    with plist_path.open("rb") as f:
        data = plistlib.load(f)

    data["CFBundleDisplayName"] = "Gate Smartlock"
    data["NSFaceIDUsageDescription"] = (
        "Ứng dụng sử dụng Face ID / Touch ID để xác thực chủ nhà trước khi mở khóa cổng."
    )
    data["NSBluetoothAlwaysUsageDescription"] = (
        "Ứng dụng cần Bluetooth để kết nối và điều khiển khóa cổng ESP32."
    )
    data["NSBluetoothPeripheralUsageDescription"] = (
        "Ứng dụng cần Bluetooth để kết nối và điều khiển khóa cổng ESP32."
    )
    data["NSLocalNetworkUsageDescription"] = (
        "Ứng dụng cần quyền mạng nội bộ để điều khiển khóa cổng ESP32 qua Wi-Fi LAN."
    )
    data["NSBonjourServices"] = ["_http._tcp"]

    # Allow local HTTP to ESP32 on LAN (http://esp32-gate.local or LAN IP)
    data["NSAppTransportSecurity"] = {"NSAllowsArbitraryLoads": True}

    bg_modes = list(data.get("UIBackgroundModes", []))
    if "bluetooth-central" not in bg_modes:
        bg_modes.append("bluetooth-central")
    data["UIBackgroundModes"] = bg_modes

    with plist_path.open("wb") as f:
        plistlib.dump(data, f)
    print(f"Patched {plist_path}")


def patch_ios_podfile() -> None:
    podfile_path = ROOT / "ios" / "Podfile"
    if not podfile_path.exists():
        return

    text = podfile_path.read_text(encoding="utf-8")
    text = re.sub(
        r"^#\s*platform\s*:ios,\s*'[^']+'",
        "platform :ios, '13.0'",
        text,
        flags=re.MULTILINE,
    )
    podfile_path.write_text(text, encoding="utf-8")
    print(f"Patched {podfile_path}")


if __name__ == "__main__":
    patch_android_manifest()
    patch_android_main_activity()
    patch_android_gradle()
    patch_ios_plist()
    patch_ios_podfile()
