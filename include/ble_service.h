#pragma once

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <freertos/FreeRTOS.h>
#include <freertos/queue.h>
#include "config.h"
#include "security.h"
#include "gate_protocol.h"

class GateBleService : public NimBLEServerCallbacks, public NimBLECharacteristicCallbacks {
public:
    GateBleService(SecurityManager& sec, GateProtocol& proto);

    void begin(const NetStatusSnapshot& netSnap);
    void update(const NetStatusSnapshot& netSnap);
    void publishState(const char* evtName, const NetStatusSnapshot& netSnap);
    void publishChallenge();

    int8_t getRssi() const { return _bleRssi; }
    bool isConnected() const { return _connected; }

    void onConnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo) override;
    void onDisconnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo, int reason) override;
    void onWrite(NimBLECharacteristic* pCharacteristic, NimBLEConnInfo& connInfo) override;

private:
    static constexpr size_t MAX_BLE_PACKET_LEN = 128;
    struct BlePacket {
        uint8_t data[MAX_BLE_PACKET_LEN];
        size_t len;
    };

    SecurityManager& _sec;
    GateProtocol& _proto;

    NimBLEServer* _pServer = nullptr;
    NimBLECharacteristic* _pChallengeChar = nullptr;
    NimBLECharacteristic* _pCommandChar = nullptr;
    NimBLECharacteristic* _pStatusChar = nullptr;

    QueueHandle_t _queue = nullptr;
    volatile bool _connected = false;
    volatile uint16_t _connHandle = BLE_HS_CONN_HANDLE_NONE;
    int8_t _bleRssi = -127;
    uint32_t _lastRssiMs = 0;
    uint32_t _lastNotifyMs = 0;
};
