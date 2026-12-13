#include "ble_service.h"

GateBleService::GateBleService(SecurityManager& sec, GateProtocol& proto)
    : _sec(sec), _proto(proto) {}

void GateBleService::begin(const NetStatusSnapshot& netSnap) {
    _queue = xQueueCreate(8, sizeof(BlePacket));

    NimBLEDevice::init(DEVICE_NAME);
    NimBLEDevice::setPower(ESP_PWR_LVL_P9);
    NimBLEDevice::setMTU(247);

    _pServer = NimBLEDevice::createServer();
    _pServer->setCallbacks(this, false);
    _pServer->advertiseOnDisconnect(true);

    NimBLEService* pService = _pServer->createService(BLE_SERVICE_UUID);

    _pChallengeChar = pService->createCharacteristic(
        CHAR_CHALLENGE_UUID,
        NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY
    );

    _pCommandChar = pService->createCharacteristic(
        CHAR_COMMAND_UUID,
        NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR
    );
    _pCommandChar->setCallbacks(this);

    _pStatusChar = pService->createCharacteristic(
        CHAR_STATUS_UUID,
        NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::NOTIFY
    );

    publishChallenge();
    _pStatusChar->setValue(_proto.buildStatusJson(nullptr, _bleRssi, netSnap).c_str());

    pService->start();

    NimBLEAdvertising* pAdv = NimBLEDevice::getAdvertising();
    pAdv->addServiceUUID(BLE_SERVICE_UUID);
    pAdv->setName(DEVICE_NAME);
    pAdv->enableScanResponse(true);
    pAdv->start();

    Serial.printf("[BLE] Advertising as '%s'\n", DEVICE_NAME);
}

void GateBleService::onConnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo) {
    (void)pServer;
    _connected = true;
    _connHandle = connInfo.getConnHandle();
    _sec.rotateNonce();
    publishChallenge();
    Serial.printf("[BLE] Client connected, handle=%u\n", _connHandle);
}

void GateBleService::onDisconnect(NimBLEServer* pServer, NimBLEConnInfo& connInfo, int reason) {
    (void)pServer;
    (void)connInfo;
    _connected = false;
    _connHandle = BLE_HS_CONN_HANDLE_NONE;
    _bleRssi = -127;
    Serial.printf("[BLE] Client disconnected, reason=%d\n", reason);
}

void GateBleService::onWrite(NimBLECharacteristic* pCharacteristic, NimBLEConnInfo& connInfo) {
    (void)connInfo;
    if (pCharacteristic != _pCommandChar || !_queue) return;

    NimBLEAttValue val = pCharacteristic->getValue();
    size_t len = val.size();
    if (len == 0 || len > MAX_BLE_PACKET_LEN) return;

    BlePacket pkt{};
    pkt.len = len;
    memcpy(pkt.data, val.data(), len);
    xQueueSend(_queue, &pkt, 0);
}

void GateBleService::publishChallenge() {
    if (!_pChallengeChar) return;
    _pChallengeChar->setValue(_sec.getNonce(), NONCE_LEN);
    if (_connected) {
        _pChallengeChar->notify();
    }
}

void GateBleService::publishState(const char* evtName, const NetStatusSnapshot& netSnap) {
    if (!_pStatusChar) return;
    String json = _proto.buildStatusJson(evtName, _bleRssi, netSnap);
    _pStatusChar->setValue(json.c_str());
    if (_connected) {
        _pStatusChar->notify();
    }
}

void GateBleService::update(const NetStatusSnapshot& netSnap) {
    if (_queue) {
        BlePacket pkt{};
        while (xQueueReceive(_queue, &pkt, 0) == pdTRUE) {
            String evt;
            _proto.processPacket(pkt.data, pkt.len, "BLE", evt);
            publishChallenge();
            publishState(evt.c_str(), netSnap);
        }
    }

    uint32_t now = millis();
    if (_connected && _connHandle != BLE_HS_CONN_HANDLE_NONE && (now - _lastRssiMs >= 1500)) {
        _lastRssiMs = now;
        int8_t rssi = -127;
        if (ble_gap_conn_rssi(_connHandle, &rssi) == 0) {
            _bleRssi = rssi;
        }
    }

    if (_connected && (now - _lastNotifyMs >= 2000)) {
        _lastNotifyMs = now;
        publishState(nullptr, netSnap);
    }
}
