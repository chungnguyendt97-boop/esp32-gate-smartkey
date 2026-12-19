#include "security.h"
#include <Preferences.h>
#include <esp_random.h>
#include <mbedtls/md.h>

namespace {
constexpr char NVS_NS[]        = "gatelock";
constexpr char KEY_PIN[]       = "pin";
constexpr char KEY_HOLD_MS[]   = "hold_ms";
constexpr char KEY_WIFI_SSID[] = "w_ssid";
constexpr char KEY_WIFI_PASS[] = "w_pass";
constexpr char KEY_MQTT_HOST[] = "m_host";
constexpr char KEY_MQTT_PORT[] = "m_port";
constexpr char KEY_MQTT_USER[] = "m_user";
constexpr char KEY_MQTT_PASS[] = "m_pass";
constexpr char KEY_MQTT_PREF[] = "m_pref";
}  // namespace

void SecurityManager::begin() {
    Preferences prefs;
    prefs.begin(NVS_NS, true);
    _pin = prefs.getString(KEY_PIN, DEFAULT_PIN);
    prefs.end();

    if (_pin.length() < MIN_PIN_LEN || _pin.length() > MAX_PIN_LEN) {
        _pin = DEFAULT_PIN;
    }
    rotateNonce();
}

void SecurityManager::rotateNonce() {
    esp_fill_random(_nonce, NONCE_LEN);
}

String SecurityManager::getNonceHex() const {
    return bytesToHex(_nonce, NONCE_LEN);
}

bool SecurityManager::isLockedOut() const {
    if (_lockoutUntilMs == 0) return false;
    return static_cast<int32_t>(millis() - _lockoutUntilMs) < 0;
}

uint32_t SecurityManager::lockoutRemainingMs() const {
    if (!isLockedOut()) return 0;
    return _lockoutUntilMs - millis();
}

bool SecurityManager::computeHmac(const uint8_t* msg, size_t msgLen, uint8_t outHmac[HMAC_LEN]) const {
    const mbedtls_md_info_t* info = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
    if (!info) return false;

    constexpr size_t BLOCK_SIZE = 64;
    uint8_t keyBlock[BLOCK_SIZE] = {0};
    const uint8_t* keyPtr = reinterpret_cast<const uint8_t*>(_pin.c_str());
    size_t keyLen = _pin.length();

    mbedtls_md_context_t ctx;
    mbedtls_md_init(&ctx);
    if (mbedtls_md_setup(&ctx, info, 0) != 0) {
        mbedtls_md_free(&ctx);
        return false;
    }

    int rc = 0;
    if (keyLen > BLOCK_SIZE) {
        rc = mbedtls_md_starts(&ctx);
        if (rc == 0) rc = mbedtls_md_update(&ctx, keyPtr, keyLen);
        if (rc == 0) rc = mbedtls_md_finish(&ctx, keyBlock);
    } else {
        memcpy(keyBlock, keyPtr, keyLen);
    }

    uint8_t ipad[BLOCK_SIZE];
    uint8_t opad[BLOCK_SIZE];
    for (size_t i = 0; i < BLOCK_SIZE; ++i) {
        ipad[i] = keyBlock[i] ^ 0x36;
        opad[i] = keyBlock[i] ^ 0x5C;
    }

    uint8_t innerHash[HMAC_LEN] = {0};
    if (rc == 0) rc = mbedtls_md_starts(&ctx);
    if (rc == 0) rc = mbedtls_md_update(&ctx, ipad, BLOCK_SIZE);
    if (rc == 0) rc = mbedtls_md_update(&ctx, _nonce, NONCE_LEN);
    if (rc == 0 && msgLen > 0) rc = mbedtls_md_update(&ctx, msg, msgLen);
    if (rc == 0) rc = mbedtls_md_finish(&ctx, innerHash);

    if (rc == 0) rc = mbedtls_md_starts(&ctx);
    if (rc == 0) rc = mbedtls_md_update(&ctx, opad, BLOCK_SIZE);
    if (rc == 0) rc = mbedtls_md_update(&ctx, innerHash, HMAC_LEN);
    if (rc == 0) rc = mbedtls_md_finish(&ctx, outHmac);

    mbedtls_md_free(&ctx);
    return rc == 0;
}

bool SecurityManager::constantTimeEquals(const uint8_t* a, const uint8_t* b, size_t len) {
    uint8_t diff = 0;
    for (size_t i = 0; i < len; ++i) {
        diff |= (a[i] ^ b[i]);
    }
    return diff == 0;
}

AuthResult SecurityManager::verifyCommand(const uint8_t* payload, size_t payloadLen, const uint8_t* providedHmac) {
    if (isLockedOut()) return AuthResult::LOCKED_OUT;
    if (!payload || payloadLen == 0 || !providedHmac) return AuthResult::INVALID_FORMAT;

    uint8_t expected[HMAC_LEN] = {0};
    if (!computeHmac(payload, payloadLen, expected)) {
        return AuthResult::INVALID_FORMAT;
    }

    bool valid = constantTimeEquals(expected, providedHmac, HMAC_LEN);
    rotateNonce();

    if (!valid) {
        _failedAttempts++;
        if (_failedAttempts >= MAX_FAILED_ATTEMPTS) {
            _lockoutUntilMs = millis() + LOCKOUT_DURATION_MS;
            _failedAttempts = 0;
        }
        return AuthResult::INVALID_HMAC;
    }

    _failedAttempts = 0;
    _lockoutUntilMs = 0;
    return AuthResult::OK;
}

bool SecurityManager::setPin(const char* newPin, size_t len) {
    if (!newPin || len < MIN_PIN_LEN || len > MAX_PIN_LEN) return false;
    for (size_t i = 0; i < len; ++i) {
        if (newPin[i] < 0x20 || newPin[i] > 0x7E) return false;
    }

    String updated;
    updated.reserve(len);
    for (size_t i = 0; i < len; ++i) {
        updated += newPin[i];
    }

    Preferences prefs;
    if (!prefs.begin(NVS_NS, false)) return false;
    if (prefs.putString(KEY_PIN, updated) == 0) {
        prefs.end();
        return false;
    }
    prefs.end();

    _pin = updated;
    return true;
}

uint32_t SecurityManager::loadUnlockHoldMs() const {
    Preferences prefs;
    prefs.begin(NVS_NS, true);
    uint32_t ms = prefs.getUInt(KEY_HOLD_MS, DEFAULT_UNLOCK_HOLD_MS);
    prefs.end();
    if (ms < MIN_UNLOCK_HOLD_MS || ms > MAX_UNLOCK_HOLD_MS) {
        return DEFAULT_UNLOCK_HOLD_MS;
    }
    return ms;
}

void SecurityManager::saveUnlockHoldMs(uint32_t holdMs) {
    if (holdMs < MIN_UNLOCK_HOLD_MS) holdMs = MIN_UNLOCK_HOLD_MS;
    if (holdMs > MAX_UNLOCK_HOLD_MS) holdMs = MAX_UNLOCK_HOLD_MS;
    Preferences prefs;
    if (!prefs.begin(NVS_NS, false)) return;
    prefs.putUInt(KEY_HOLD_MS, holdMs);
    prefs.end();
}

NetConfig SecurityManager::loadNetConfig() const {
    NetConfig cfg;
    Preferences prefs;
    prefs.begin(NVS_NS, true);
    cfg.wifiSsid   = prefs.getString(KEY_WIFI_SSID, DEFAULT_WIFI_SSID);
    cfg.wifiPass   = prefs.getString(KEY_WIFI_PASS, DEFAULT_WIFI_PASS);
    cfg.mqttHost   = prefs.getString(KEY_MQTT_HOST, DEFAULT_MQTT_HOST);
    cfg.mqttPort   = prefs.getUShort(KEY_MQTT_PORT, DEFAULT_MQTT_PORT);
    cfg.mqttUser   = prefs.getString(KEY_MQTT_USER, DEFAULT_MQTT_USER);
    cfg.mqttPass   = prefs.getString(KEY_MQTT_PASS, DEFAULT_MQTT_PASS);
    cfg.mqttPrefix = prefs.getString(KEY_MQTT_PREF, DEFAULT_MQTT_PREFIX);
    prefs.end();
    if (cfg.mqttPrefix.isEmpty()) cfg.mqttPrefix = DEFAULT_MQTT_PREFIX;
    if (cfg.mqttPort == 0) cfg.mqttPort = DEFAULT_MQTT_PORT;
    return cfg;
}

void SecurityManager::saveWifiConfig(const String& ssid, const String& pass) {
    Preferences prefs;
    if (!prefs.begin(NVS_NS, false)) return;
    prefs.putString(KEY_WIFI_SSID, ssid);
    prefs.putString(KEY_WIFI_PASS, pass);
    if (prefs.getString(KEY_WIFI_SSID, String()) != ssid ||
        prefs.getString(KEY_WIFI_PASS, String()) != pass) {
        prefs.end();
        return;
    }
    prefs.end();
}

void SecurityManager::saveMqttConfig(const String& host, uint16_t port, const String& user, const String& pass, const String& prefix) {
    Preferences prefs;
    if (!prefs.begin(NVS_NS, false)) return;
    const uint16_t savedPort = port == 0 ? DEFAULT_MQTT_PORT : port;
    const String savedPrefix = prefix.isEmpty() ? String(DEFAULT_MQTT_PREFIX) : prefix;
    prefs.putString(KEY_MQTT_HOST, host);
    prefs.putUShort(KEY_MQTT_PORT, savedPort);
    prefs.putString(KEY_MQTT_USER, user);
    prefs.putString(KEY_MQTT_PASS, pass);
    prefs.putString(KEY_MQTT_PREF, savedPrefix);
    if (prefs.getString(KEY_MQTT_HOST, String()) != host ||
        prefs.getUShort(KEY_MQTT_PORT, 0) != savedPort ||
        prefs.getString(KEY_MQTT_USER, String()) != user ||
        prefs.getString(KEY_MQTT_PASS, String()) != pass ||
        prefs.getString(KEY_MQTT_PREF, String()) != savedPrefix) {
        prefs.end();
        return;
    }
    prefs.end();
}

String SecurityManager::bytesToHex(const uint8_t* data, size_t len) {
    static const char HEX_CHARS[] = "0123456789abcdef";
    String out;
    out.reserve(len * 2);
    for (size_t i = 0; i < len; ++i) {
        out += HEX_CHARS[(data[i] >> 4) & 0x0F];
        out += HEX_CHARS[data[i] & 0x0F];
    }
    return out;
}

size_t SecurityManager::hexToBytes(const String& hex, uint8_t* outBuf, size_t maxOutLen) {
    if ((hex.length() % 2) != 0) return 0;
    size_t byteLen = hex.length() / 2;
    if (byteLen == 0 || byteLen > maxOutLen) return 0;

    auto nibble = [](char c) -> int {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    };

    for (size_t i = 0; i < byteLen; ++i) {
        int hi = nibble(hex[i * 2]);
        int lo = nibble(hex[i * 2 + 1]);
        if (hi < 0 || lo < 0) return 0;
        outBuf[i] = static_cast<uint8_t>((hi << 4) | lo);
    }
    return byteLen;
}
