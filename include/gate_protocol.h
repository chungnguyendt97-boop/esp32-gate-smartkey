#pragma once

#include <Arduino.h>
#include "config.h"
#include "security.h"
#include "gate_controller.h"

enum class GateCmd : uint8_t {
    UNLOCK_PULSE = 0x01,
    LOCK_NOW     = 0x02,
    HOLD_OPEN    = 0x03,
    AUX_CHIME    = 0x04,
    AUTH_PING    = 0x05,
    SET_HOLD_MS  = 0x06,
    CHANGE_PIN   = 0x07,
    SET_WIFI     = 0x08,
    SET_MQTT     = 0x09
};

struct NetStatusSnapshot {
    bool wifiConnected = false;
    int32_t wifiRssi = -127;
    String ipAddress = "";
    bool mqttConnected = false;
};

class GateProtocol {
public:
    using NetReloadCallback = void (*)(bool reloadWifi, bool reloadMqtt);
    using StatusBroadcastCallback = void (*)(const char* evt);

    GateProtocol(SecurityManager& sec, GateController& gate);

    void setNetReloadCallback(NetReloadCallback cb) { _onNetReload = cb; }
    void setStatusBroadcastCallback(StatusBroadcastCallback cb) { _onBroadcast = cb; }

    // Processes [hmac(32)][cmd(1)][extra...] from any transport ("BLE", "WIFI", "MQTT")
    bool processPacket(const uint8_t* data, size_t len, const char* transportTag, String& outEvent);

    String buildStatusJson(const char* evtName, int8_t bleRssi, const NetStatusSnapshot& net) const;

private:
    SecurityManager& _sec;
    GateController& _gate;
    NetReloadCallback _onNetReload = nullptr;
    StatusBroadcastCallback _onBroadcast = nullptr;

    static void splitLines(const String& input, String* parts, size_t maxParts, size_t& count);
};
