#pragma once

#include <Arduino.h>
#include "config.h"

enum class AuthResult : uint8_t {
    OK = 0,
    INVALID_FORMAT,
    INVALID_HMAC,
    LOCKED_OUT
};

struct NetConfig {
    String wifiSsid;
    String wifiPass;
    String mqttHost;
    uint16_t mqttPort = DEFAULT_MQTT_PORT;
    String mqttUser;
    String mqttPass;
    String mqttPrefix = DEFAULT_MQTT_PREFIX;
};

class SecurityManager {
public:
    void begin();

    void rotateNonce();
    const uint8_t* getNonce() const { return _nonce; }
    String getNonceHex() const;

    // Verifies HMAC-SHA256(key=storedPin, msg = nonce || payload[0..payloadLen-1])
    AuthResult verifyCommand(const uint8_t* payload, size_t payloadLen, const uint8_t* providedHmac);

    bool setPin(const char* newPin, size_t len);
    bool isLockedOut() const;
    uint32_t lockoutRemainingMs() const;

    uint32_t loadUnlockHoldMs() const;
    void saveUnlockHoldMs(uint32_t holdMs);

    NetConfig loadNetConfig() const;
    void saveWifiConfig(const String& ssid, const String& pass);
    void saveMqttConfig(const String& host, uint16_t port, const String& user, const String& pass, const String& prefix);

    static String bytesToHex(const uint8_t* data, size_t len);
    static size_t hexToBytes(const String& hex, uint8_t* outBuf, size_t maxOutLen);

private:
    uint8_t _nonce[NONCE_LEN] = {0};
    String _pin;
    uint8_t _failedAttempts = 0;
    uint32_t _lockoutUntilMs = 0;

    bool computeHmac(const uint8_t* msg, size_t msgLen, uint8_t outHmac[HMAC_LEN]) const;
    static bool constantTimeEquals(const uint8_t* a, const uint8_t* b, size_t len);
};
