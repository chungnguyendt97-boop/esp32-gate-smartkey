#pragma once

#include <Arduino.h>
#include <WiFi.h>
#include <WebServer.h>
#include <PubSubClient.h>
#include "config.h"
#include "security.h"
#include "gate_protocol.h"

class GateNetService {
public:
    GateNetService(SecurityManager& sec, GateProtocol& proto);

    void begin();
    void update(int8_t bleRssi);
    void reloadConfig(bool reloadWifi, bool reloadMqtt);

    void publishMqttState(const char* evtName, int8_t bleRssi);
    void publishMqttChallenge();
    NetStatusSnapshot getSnapshot() const;

    using NetCommandProcessedCallback = void (*)(const char* evt);
    void setCommandProcessedCallback(NetCommandProcessedCallback cb) { _onNetCmd = cb; }

private:
    SecurityManager& _sec;
    GateProtocol& _proto;
    NetConfig _cfg;

    WebServer _http{HTTP_SERVER_PORT};
    WiFiClient _wifiClient;
    PubSubClient _mqtt{_wifiClient};

    bool _httpStarted = false;
    bool _mdnsStarted = false;
    bool _wasWifiConnected = false;
    uint32_t _lastWifiAttemptMs = 0;
    uint32_t _lastMqttAttemptMs = 0;
    int8_t _cachedBleRssi = -127;
    NetCommandProcessedCallback _onNetCmd = nullptr;

    void connectWifiIfConfigured();
    void startHttpAndMdns();
    void updateMqtt();

    static String extractJsonStringField(const String& body, const char* key);
    void handleMqttMessage(char* topic, uint8_t* payload, unsigned int length);
};
