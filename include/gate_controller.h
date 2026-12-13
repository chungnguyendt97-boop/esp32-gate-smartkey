#pragma once

#include <Arduino.h>
#include "config.h"

class GateController {
public:
    void begin(uint32_t unlockHoldMs);
    void update();

    void unlockPulse(const char* source = "CMD");
    void holdOpen(const char* source = "CMD");
    void lockNow(const char* source = "CMD");
    void triggerAuxPulse(uint32_t durationMs = 1200);
    void beep(uint8_t count, uint16_t onMs = 70, uint16_t offMs = 70);

    void setUnlockHoldMs(uint32_t holdMs);
    uint32_t getUnlockHoldMs() const { return _unlockHoldMs; }

    bool isUnlocked() const { return _unlocked; }
    bool isLatchedOpen() const { return _latchedOpen; }
    bool isDoorOpen() const { return _doorOpen; }
    bool isDoorLeftOpenAlarm() const { return _doorAlarmActive; }
    const char* getLastEvent() const { return _lastEvent; }

    using StateChangeCallback = void (*)(const char* eventName);
    void setStateChangeCallback(StateChangeCallback cb) { _onStateChange = cb; }

private:
    bool _unlocked = false;
    bool _latchedOpen = false;
    uint32_t _unlockHoldMs = DEFAULT_UNLOCK_HOLD_MS;
    uint32_t _relockAtMs = 0;

    bool _auxActive = false;
    uint32_t _auxOffAtMs = 0;

    bool _doorOpen = false;
    uint32_t _doorOpenedAtMs = 0;
    bool _doorAlarmActive = false;
    uint32_t _lastAlarmBeepMs = 0;

    // Exit button debounce
    bool _lastBtnState = HIGH;
    uint32_t _lastBtnChangeMs = 0;
    bool _btnHandled = false;

    // Non-blocking buzzer
    uint8_t _beepRemaining = 0;
    bool _beepState = false;
    uint16_t _beepOnMs = 70;
    uint16_t _beepOffMs = 70;
    uint32_t _beepNextMs = 0;

    uint32_t _lastLedMs = 0;
    bool _ledState = false;
    char _lastEvent[32] = "BOOT";
    StateChangeCallback _onStateChange = nullptr;

    void applyLockRelay(bool unlock);
    void applyAuxRelay(bool on);
    void applyBuzzer(bool on);
    void emitEvent(const char* evt);

    void updateRelockTimer();
    void updateAuxRelay();
    void updateDoorSensor();
    void updateExitButton();
    void updateBuzzer();
    void updateStatusLed();
};
