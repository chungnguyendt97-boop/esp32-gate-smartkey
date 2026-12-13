#include "gate_protocol.h"

GateProtocol::GateProtocol(SecurityManager& sec, GateController& gate)
    : _sec(sec), _gate(gate) {}

void GateProtocol::splitLines(const String& input, String* parts, size_t maxParts, size_t& count) {
    count = 0;
    int start = 0;
    while (count < maxParts) {
        int idx = input.indexOf('\n', start);
        if (idx < 0) {
            parts[count++] = input.substring(start);
            break;
        }
        parts[count++] = input.substring(start, idx);
        start = idx + 1;
    }
}

bool GateProtocol::processPacket(const uint8_t* data, size_t len, const char* transportTag, String& outEvent) {
    if (!data || len < HMAC_LEN + 1) {
        outEvent = "BAD_PACKET";
        return false;
    }

    const uint8_t* providedHmac = data;
    const uint8_t* signedMsg = data + HMAC_LEN;
    size_t signedLen = len - HMAC_LEN;

    AuthResult auth = _sec.verifyCommand(signedMsg, signedLen, providedHmac);
    if (auth == AuthResult::LOCKED_OUT) {
        _gate.beep(3, 120, 60);
        outEvent = "AUTH_LOCKOUT";
        return false;
    }
    if (auth != AuthResult::OK) {
        _gate.beep(2, 120, 60);
        outEvent = "AUTH_FAIL";
        return false;
    }

    GateCmd cmd = static_cast<GateCmd>(signedMsg[0]);
    const uint8_t* extra = signedMsg + 1;
    size_t extraLen = signedLen - 1;

    switch (cmd) {
        case GateCmd::UNLOCK_PULSE: {
            outEvent = String(transportTag) + "_UNLOCK";
            _gate.unlockPulse(outEvent.c_str());
            return true;
        }
        case GateCmd::LOCK_NOW: {
            outEvent = String(transportTag) + "_LOCK";
            _gate.lockNow(outEvent.c_str());
            return true;
        }
        case GateCmd::HOLD_OPEN: {
            outEvent = String(transportTag) + "_HOLD";
            _gate.holdOpen(outEvent.c_str());
            return true;
        }
        case GateCmd::AUX_CHIME: {
            _gate.triggerAuxPulse(1200);
            _gate.beep(2, 80, 80);
            outEvent = String(transportTag) + "_CHIME";
            if (_onBroadcast) _onBroadcast(outEvent.c_str());
            return true;
        }
        case GateCmd::AUTH_PING: {
            outEvent = String(transportTag) + "_AUTH_OK";
            if (_onBroadcast) _onBroadcast(outEvent.c_str());
            return true;
        }
        case GateCmd::SET_HOLD_MS: {
            if (extraLen != 2) {
                outEvent = "BAD_HOLD_MS";
                return false;
            }
            uint32_t ms = (static_cast<uint32_t>(extra[0]) << 8) | extra[1];
            _sec.saveUnlockHoldMs(ms);
            _gate.setUnlockHoldMs(_sec.loadUnlockHoldMs());
            outEvent = "HOLD_MS_SAVED";
            if (_onBroadcast) _onBroadcast(outEvent.c_str());
            return true;
        }
        case GateCmd::CHANGE_PIN: {
            if (_sec.setPin(reinterpret_cast<const char*>(extra), extraLen)) {
                _gate.beep(3, 50, 50);
                outEvent = "PIN_CHANGED";
                if (_onBroadcast) _onBroadcast(outEvent.c_str());
                return true;
            }
            outEvent = "PIN_INVALID";
            return false;
        }
        case GateCmd::SET_WIFI: {
            String raw;
            raw.reserve(extraLen);
            for (size_t i = 0; i < extraLen; ++i) raw += static_cast<char>(extra[i]);
            String parts[2];
            size_t cnt = 0;
            splitLines(raw, parts, 2, cnt);
            if (cnt < 2 || parts[0].isEmpty()) {
                outEvent = "BAD_WIFI_CFG";
                return false;
            }
            _sec.saveWifiConfig(parts[0], parts[1]);
            outEvent = "WIFI_SAVED";
            if (_onNetReload) _onNetReload(true, false);
            if (_onBroadcast) _onBroadcast(outEvent.c_str());
            return true;
        }
        case GateCmd::SET_MQTT: {
            String raw;
            raw.reserve(extraLen);
            for (size_t i = 0; i < extraLen; ++i) raw += static_cast<char>(extra[i]);
            String parts[5];
            size_t cnt = 0;
            splitLines(raw, parts, 5, cnt);
            if (cnt < 1) {
                outEvent = "BAD_MQTT_CFG";
                return false;
            }
            uint16_t port = (cnt >= 2 && parts[1].toInt() > 0)
                                ? static_cast<uint16_t>(parts[1].toInt())
                                : DEFAULT_MQTT_PORT;
            String user = (cnt >= 3) ? parts[2] : "";
            String pass = (cnt >= 4) ? parts[3] : "";
            String pref = (cnt >= 5 && !parts[4].isEmpty()) ? parts[4] : String(DEFAULT_MQTT_PREFIX);
            _sec.saveMqttConfig(parts[0], port, user, pass, pref);
            outEvent = "MQTT_SAVED";
            if (_onNetReload) _onNetReload(false, true);
            if (_onBroadcast) _onBroadcast(outEvent.c_str());
            return true;
        }
        default:
            outEvent = "UNKNOWN_CMD";
            return false;
    }
}

String GateProtocol::buildStatusJson(const char* evtName, int8_t bleRssi, const NetStatusSnapshot& net) const {
    char buf[256];
    const char* evt = (evtName && evtName[0]) ? evtName : _gate.getLastEvent();
    const char* ip = net.ipAddress.isEmpty() ? "" : net.ipAddress.c_str();
    snprintf(
        buf, sizeof(buf),
        "{\"locked\":%d,\"latch\":%d,\"door\":%d,\"alarm\":%d,\"holdMs\":%lu,\"bleRssi\":%d,\"wifi\":%d,\"ip\":\"%s\",\"wifiRssi\":%ld,\"mqtt\":%d,\"evt\":\"%s\"}",
        _gate.isUnlocked() ? 0 : 1,
        _gate.isLatchedOpen() ? 1 : 0,
        _gate.isDoorOpen() ? 1 : 0,
        _gate.isDoorLeftOpenAlarm() ? 1 : 0,
        static_cast<unsigned long>(_gate.getUnlockHoldMs()),
        static_cast<int>(bleRssi),
        net.wifiConnected ? 1 : 0,
        ip,
        static_cast<long>(net.wifiRssi),
        net.mqttConnected ? 1 : 0,
        evt
    );
    return String(buf);
}
