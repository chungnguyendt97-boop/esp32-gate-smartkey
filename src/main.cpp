#include <Arduino.h>
#include "config.h"
#include "security.h"
#include "gate_controller.h"
#include "gate_protocol.h"
#include "ble_service.h"
#include "net_service.h"

SecurityManager gSecurity;
GateController  gGate;
GateProtocol    gProto(gSecurity, gGate);
GateBleService  gBle(gSecurity, gProto);
GateNetService  gNet(gSecurity, gProto);

void broadcastStatus(const char* evt) {
    NetStatusSnapshot snap = gNet.getSnapshot();
    gBle.publishChallenge();
    gBle.publishState(evt, snap);
    gNet.publishMqttChallenge();
    gNet.publishMqttState(evt, gBle.getRssi());
}

void onGateStateChanged(const char* evt) {
    Serial.printf("[GATE] Event=%s | Unlocked=%d | Latch=%d | DoorOpen=%d\n",
                  evt, gGate.isUnlocked(), gGate.isLatchedOpen(), gGate.isDoorOpen());
    Serial.printf("[MON] {\"type\":\"state\",\"event\":\"%s\",\"unlocked\":%s,\"latched\":%s,\"doorOpen\":%s}\n",
                  evt,
                  gGate.isUnlocked() ? "true" : "false",
                  gGate.isLatchedOpen() ? "true" : "false",
                  gGate.isDoorOpen() ? "true" : "false");
    broadcastStatus(evt);
}

void onNetReload(bool reloadWifi, bool reloadMqtt) {
    gNet.reloadConfig(reloadWifi, reloadMqtt);
}

void onNetCmdProcessed(const char* evt) {
    gBle.publishChallenge();
    gBle.publishState(evt, gNet.getSnapshot());
}

void setup() {
    Serial.begin(115200);
    delay(200);
    Serial.println("\n=== ESP32 GATE SMARTLOCK BOOT ===");

    gSecurity.begin();
    gGate.begin(gSecurity.loadUnlockHoldMs());
    gGate.setStateChangeCallback(onGateStateChanged);

    gProto.setNetReloadCallback(onNetReload);
    gProto.setStatusBroadcastCallback(broadcastStatus);

    gNet.setCommandProcessedCallback(onNetCmdProcessed);
    gNet.begin();
    gBle.begin(gNet.getSnapshot());

    Serial.printf("[SEC] Default initial PIN='%s'. Change it from the mobile app.\n", DEFAULT_PIN);
}

void loop() {
    gGate.update();
    gNet.update(gBle.getRssi());
    gBle.update(gNet.getSnapshot());
    delay(10);
}
