#include "gate_controller.h"

namespace {
void logGpio(uint8_t pin, uint8_t level, const char* signal) {
    Serial.printf("[MON] {\"type\":\"gpio\",\"gpio\":%u,\"level\":%u,\"signal\":\"%s\"}\n",
                  static_cast<unsigned>(pin), static_cast<unsigned>(level), signal);
}
}

void GateController::begin(uint32_t unlockHoldMs) {
    _unlockHoldMs = constrain(unlockHoldMs, MIN_UNLOCK_HOLD_MS, MAX_UNLOCK_HOLD_MS);

    // Safe locked state before OUTPUT config
    applyLockRelay(false);
    applyAuxRelay(false);
    digitalWrite(PIN_BUZZER, LOW);
    digitalWrite(PIN_STATUS_LED, LOW);

    pinMode(PIN_RELAY_LOCK, OUTPUT);
    pinMode(PIN_RELAY_AUX, OUTPUT);
    pinMode(PIN_BUZZER, OUTPUT);
    pinMode(PIN_STATUS_LED, OUTPUT);

    pinMode(PIN_DOOR_SENSOR, INPUT_PULLUP);
    pinMode(PIN_EXIT_BUTTON, INPUT_PULLUP);

    _doorOpen = (digitalRead(PIN_DOOR_SENSOR) != DOOR_CLOSED_STATE);
    beep(1, 90, 50);
    emitEvent("READY");
}

void GateController::applyLockRelay(bool unlock) {
    _unlocked = unlock;
#if LOCK_IS_FAIL_SAFE
    // Fail-safe maglock: energized = locked, de-energized = unlocked
    digitalWrite(PIN_RELAY_LOCK, unlock ? RELAY_OFF : RELAY_ON);
#else
    // Fail-secure electric bolt/strike: energized = unlocked, de-energized = locked
    digitalWrite(PIN_RELAY_LOCK, unlock ? RELAY_ON : RELAY_OFF);
#endif
    logGpio(PIN_RELAY_LOCK, digitalRead(PIN_RELAY_LOCK),
            unlock ? "LOCK_RELAY_UNLOCK" : "LOCK_RELAY_LOCK");
}

void GateController::applyAuxRelay(bool on) {
    _auxActive = on;
    digitalWrite(PIN_RELAY_AUX, on ? RELAY_ON : RELAY_OFF);
    logGpio(PIN_RELAY_AUX, digitalRead(PIN_RELAY_AUX), on ? "AUX_RELAY_ON" : "AUX_RELAY_OFF");
}

void GateController::applyBuzzer(bool on) {
    _beepState = on;
    digitalWrite(PIN_BUZZER, on ? HIGH : LOW);
    logGpio(PIN_BUZZER, digitalRead(PIN_BUZZER), on ? "BUZZER_ON" : "BUZZER_OFF");
}

void GateController::emitEvent(const char* evt) {
    strlcpy(_lastEvent, evt, sizeof(_lastEvent));
    if (_onStateChange) {
        _onStateChange(_lastEvent);
    }
}

void GateController::setUnlockHoldMs(uint32_t holdMs) {
    _unlockHoldMs = constrain(holdMs, MIN_UNLOCK_HOLD_MS, MAX_UNLOCK_HOLD_MS);
    emitEvent("HOLD_MS_SET");
}

void GateController::unlockPulse(const char* source) {
    _latchedOpen = false;
    _relockAtMs = millis() + _unlockHoldMs;
    applyLockRelay(true);
    triggerAuxPulse(_unlockHoldMs);
    beep(2, 65, 65);
    emitEvent(source ? source : "UNLOCKED");
}

void GateController::holdOpen(const char* source) {
    _latchedOpen = true;
    _relockAtMs = 0;
    applyLockRelay(true);
    applyAuxRelay(true);
    _auxOffAtMs = 0;
    beep(3, 60, 60);
    emitEvent(source ? source : "HOLD_OPEN");
}

void GateController::lockNow(const char* source) {
    _latchedOpen = false;
    _relockAtMs = 0;
    applyLockRelay(false);
    applyAuxRelay(false);
    _auxOffAtMs = 0;
    beep(1, 160, 50);
    emitEvent(source ? source : "LOCKED");
}

void GateController::triggerAuxPulse(uint32_t durationMs) {
    applyAuxRelay(true);
    _auxOffAtMs = millis() + durationMs;
}

void GateController::beep(uint8_t count, uint16_t onMs, uint16_t offMs) {
    if (count == 0) return;
    _beepOnMs = onMs;
    _beepOffMs = offMs;
    _beepRemaining = count * 2;
    applyBuzzer(true);
    _beepRemaining--;
    _beepNextMs = millis() + _beepOnMs;
}

void GateController::updateRelockTimer() {
    if (_unlocked && !_latchedOpen && _relockAtMs != 0 &&
        static_cast<int32_t>(millis() - _relockAtMs) >= 0) {
        _relockAtMs = 0;
        applyLockRelay(false);
        emitEvent("AUTO_RELOCK");
    }
}

void GateController::updateAuxRelay() {
    if (_auxActive && !_latchedOpen && _auxOffAtMs != 0 &&
        static_cast<int32_t>(millis() - _auxOffAtMs) >= 0) {
        _auxOffAtMs = 0;
        applyAuxRelay(false);
    }
}

void GateController::updateDoorSensor() {
    bool openNow = (digitalRead(PIN_DOOR_SENSOR) != DOOR_CLOSED_STATE);
    uint32_t now = millis();

    if (openNow != _doorOpen) {
        _doorOpen = openNow;
        logGpio(PIN_DOOR_SENSOR, digitalRead(PIN_DOOR_SENSOR),
                _doorOpen ? "DOOR_SENSOR_OPEN" : "DOOR_SENSOR_CLOSED");
        if (_doorOpen) {
            _doorOpenedAtMs = now;
            _doorAlarmActive = false;
            emitEvent("GATE_OPENED");
        } else {
            _doorOpenedAtMs = 0;
            _doorAlarmActive = false;
            emitEvent("GATE_CLOSED");
        }
    }

    if (_doorOpen && !_latchedOpen && _doorOpenedAtMs != 0 &&
        (now - _doorOpenedAtMs >= DOOR_OPEN_ALARM_MS)) {
        if (!_doorAlarmActive) {
            _doorAlarmActive = true;
            _lastAlarmBeepMs = now;
            beep(2, 90, 90);
            emitEvent("GATE_LEFT_OPEN");
        } else if (now - _lastAlarmBeepMs >= 10000) {
            _lastAlarmBeepMs = now;
            beep(2, 90, 90);
        }
    }
}

void GateController::updateExitButton() {
    bool reading = digitalRead(PIN_EXIT_BUTTON);
    uint32_t now = millis();

    if (reading != _lastBtnState) {
        _lastBtnChangeMs = now;
        _lastBtnState = reading;
        if (reading == HIGH) {
            _btnHandled = false;
        }
    } else if (reading == LOW && !_btnHandled && (now - _lastBtnChangeMs >= 50)) {
        _btnHandled = true;
        logGpio(PIN_EXIT_BUTTON, reading, "EXIT_BUTTON_PRESSED");
        unlockPulse("EXIT_BTN");
    }
}

void GateController::updateBuzzer() {
    if (_beepRemaining == 0) return;
    uint32_t now = millis();
    if (static_cast<int32_t>(now - _beepNextMs) >= 0) {
        bool next = !_beepState;
        applyBuzzer(next);
        _beepRemaining--;
        _beepNextMs = now + (next ? _beepOnMs : _beepOffMs);
    }
}

void GateController::updateStatusLed() {
    if (_unlocked) {
        if (!_ledState) {
            _ledState = true;
            digitalWrite(PIN_STATUS_LED, HIGH);
            logGpio(PIN_STATUS_LED, HIGH, "STATUS_LED_ON");
        }
        return;
    }
    uint32_t now = millis();
    uint32_t interval = _ledState ? 80 : 1500;
    if (now - _lastLedMs >= interval) {
        _lastLedMs = now;
        _ledState = !_ledState;
        digitalWrite(PIN_STATUS_LED, _ledState ? HIGH : LOW);
        logGpio(PIN_STATUS_LED, _ledState ? HIGH : LOW,
                _ledState ? "STATUS_LED_ON" : "STATUS_LED_OFF");
    }
}

void GateController::update() {
    updateRelockTimer();
    updateAuxRelay();
    updateDoorSensor();
    updateExitButton();
    updateBuzzer();
    updateStatusLed();
}
