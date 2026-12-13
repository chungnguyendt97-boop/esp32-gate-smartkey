#include "net_service.h"
#include <ESPmDNS.h>

GateNetService::GateNetService(SecurityManager& sec, GateProtocol& proto)
    : _sec(sec), _proto(proto) {}

void GateNetService::begin() {
    _cfg = _sec.loadNetConfig();
    WiFi.mode(WIFI_STA);
    WiFi.setAutoReconnect(true);

    _mqtt.setBufferSize(512);
    _mqtt.setCallback([this](char* topic, uint8_t* payload, unsigned int length) {
        this->handleMqttMessage(topic, payload, length);
    });

    connectWifiIfConfigured();
}

void GateNetService::reloadConfig(bool reloadWifi, bool reloadMqtt) {
    _cfg = _sec.loadNetConfig();
    if (reloadWifi) {
        _lastWifiAttemptMs = 0;
        WiFi.disconnect(false);
        connectWifiIfConfigured();
    }
    if (reloadMqtt) {
        _lastMqttAttemptMs = 0;
        if (_mqtt.connected()) {
            _mqtt.disconnect();
        }
    }
}

void GateNetService::connectWifiIfConfigured() {
    if (_cfg.wifiSsid.isEmpty()) return;
    _lastWifiAttemptMs = millis();
    Serial.printf("[WIFI] Connecting to '%s'...\n", _cfg.wifiSsid.c_str());
    WiFi.begin(_cfg.wifiSsid.c_str(), _cfg.wifiPass.c_str());
}

String GateNetService::extractJsonStringField(const String& body, const char* key) {
    String pattern = String("\"") + key + "\"";
    int kIdx = body.indexOf(pattern);
    if (kIdx < 0) return "";
    int colon = body.indexOf(':', kIdx + pattern.length());
    if (colon < 0) return "";
    int q1 = body.indexOf('"', colon + 1);
    if (q1 < 0) return "";
    int q2 = body.indexOf('"', q1 + 1);
    if (q2 < 0) return "";
    return body.substring(q1 + 1, q2);
}

void GateNetService::startHttpAndMdns() {
    if (!_mdnsStarted) {
        if (MDNS.begin(MDNS_HOSTNAME)) {
            MDNS.addService("http", "tcp", HTTP_SERVER_PORT);
            _mdnsStarted = true;
            Serial.printf("[MDNS] http://%s.local\n", MDNS_HOSTNAME);
        }
    }
    if (_httpStarted) return;

    _http.on("/api/challenge", HTTP_GET, [this]() {
        _sec.rotateNonce();
        String resp = String("{\"nonce\":\"") + _sec.getNonceHex() + "\"}";
        _http.sendHeader("Access-Control-Allow-Origin", "*");
        _http.send(200, "application/json", resp);
    });

    _http.on("/api/status", HTTP_GET, [this]() {
        _http.sendHeader("Access-Control-Allow-Origin", "*");
        _http.send(200, "application/json", _proto.buildStatusJson(nullptr, _cachedBleRssi, getSnapshot()));
    });

    _http.on("/api/command", HTTP_POST, [this]() {
        _http.sendHeader("Access-Control-Allow-Origin", "*");
        String body = _http.arg("plain");
        String hexPacket = extractJsonStringField(body, "packet");

        uint8_t buf[160];
        size_t len = SecurityManager::hexToBytes(hexPacket, buf, sizeof(buf));
        String evt;
        bool ok = false;
        if (len > 0) {
            ok = _proto.processPacket(buf, len, "WIFI", evt);
        } else {
            evt = "BAD_HEX";
        }

        String statusJson = _proto.buildStatusJson(evt.c_str(), _cachedBleRssi, getSnapshot());
        String resp = String("{\"ok\":") + (ok ? "true" : "false") +
                      ",\"nonce\":\"" + _sec.getNonceHex() + "\"" +
                      ",\"status\":" + statusJson + "}";
        _http.send(ok ? 200 : 401, "application/json", resp);

        publishMqttChallenge();
        publishMqttState(evt.c_str(), _cachedBleRssi);
        if (_onNetCmd) _onNetCmd(evt.c_str());
    });

    _http.onNotFound([this]() {
        if (_http.method() == HTTP_OPTIONS) {
            _http.sendHeader("Access-Control-Allow-Origin", "*");
            _http.sendHeader("Access-Control-Allow-Methods", "GET,POST,OPTIONS");
            _http.sendHeader("Access-Control-Allow-Headers", "Content-Type");
            _http.send(204);
            return;
        }
        _http.send(404, "application/json", "{\"error\":\"not_found\"}");
    });

    _http.begin();
    _httpStarted = true;
    Serial.printf("[HTTP] Listening on port %u\n", HTTP_SERVER_PORT);
}

void GateNetService::handleMqttMessage(char* topic, uint8_t* payload, unsigned int length) {
    String topicStr(topic);
    String msg;
    msg.reserve(length);
    for (unsigned int i = 0; i < length; ++i) {
        msg += static_cast<char>(payload[i]);
    }
    msg.trim();

    String reqTopic = _cfg.mqttPrefix + "/req";
    String cmdTopic = _cfg.mqttPrefix + "/cmd";

    if (topicStr == reqTopic) {
        if (msg == "CHALLENGE") {
            _sec.rotateNonce();
            publishMqttChallenge();
        }
        publishMqttState(nullptr, _cachedBleRssi);
        return;
    }

    if (topicStr == cmdTopic) {
        uint8_t buf[160];
        size_t len = SecurityManager::hexToBytes(msg, buf, sizeof(buf));
        String evt;
        if (len > 0) {
            _proto.processPacket(buf, len, "MQTT", evt);
        } else {
            evt = "BAD_HEX";
        }
        publishMqttChallenge();
        publishMqttState(evt.c_str(), _cachedBleRssi);
        if (_onNetCmd) _onNetCmd(evt.c_str());
    }
}

void GateNetService::publishMqttChallenge() {
    if (!_mqtt.connected()) return;
    String topic = _cfg.mqttPrefix + "/challenge";
    _mqtt.publish(topic.c_str(), _sec.getNonceHex().c_str(), false);
}

void GateNetService::publishMqttState(const char* evtName, int8_t bleRssi) {
    if (!_mqtt.connected()) return;
    String topic = _cfg.mqttPrefix + "/status";
    String json = _proto.buildStatusJson(evtName, bleRssi, getSnapshot());
    _mqtt.publish(topic.c_str(), json.c_str(), true);
}

void GateNetService::updateMqtt() {
    if (WiFi.status() != WL_CONNECTED || _cfg.mqttHost.isEmpty()) {
        return;
    }

    if (_mqtt.connected()) {
        _mqtt.loop();
        return;
    }

    uint32_t now = millis();
    if (now - _lastMqttAttemptMs < 10000) {
        return;
    }
    _lastMqttAttemptMs = now;

    _mqtt.setServer(_cfg.mqttHost.c_str(), _cfg.mqttPort);
    String clientId = String(DEVICE_NAME) + "-" + String(static_cast<uint32_t>(ESP.getEfuseMac()), HEX);

    bool ok = false;
    if (_cfg.mqttUser.isEmpty()) {
        ok = _mqtt.connect(clientId.c_str());
    } else {
        ok = _mqtt.connect(clientId.c_str(), _cfg.mqttUser.c_str(), _cfg.mqttPass.c_str());
    }

    if (ok) {
        Serial.printf("[MQTT] Connected to %s:%u\n", _cfg.mqttHost.c_str(), _cfg.mqttPort);
        _mqtt.subscribe((_cfg.mqttPrefix + "/cmd").c_str());
        _mqtt.subscribe((_cfg.mqttPrefix + "/req").c_str());
        publishMqttChallenge();
        publishMqttState("MQTT_ONLINE", _cachedBleRssi);
    }
}

NetStatusSnapshot GateNetService::getSnapshot() const {
    NetStatusSnapshot snap;
    snap.wifiConnected = (WiFi.status() == WL_CONNECTED);
    if (snap.wifiConnected) {
        snap.wifiRssi = WiFi.RSSI();
        snap.ipAddress = WiFi.localIP().toString();
    }
    snap.mqttConnected = const_cast<PubSubClient&>(_mqtt).connected();
    return snap;
}

void GateNetService::update(int8_t bleRssi) {
    _cachedBleRssi = bleRssi;
    bool wifiUp = (WiFi.status() == WL_CONNECTED);

    if (wifiUp && !_wasWifiConnected) {
        _wasWifiConnected = true;
        Serial.printf("[WIFI] Connected, IP=%s\n", WiFi.localIP().toString().c_str());
        startHttpAndMdns();
    } else if (!wifiUp) {
        _wasWifiConnected = false;
        if (!_cfg.wifiSsid.isEmpty() && (millis() - _lastWifiAttemptMs >= 15000)) {
            connectWifiIfConfigured();
        }
    }

    if (wifiUp && _httpStarted) {
        _http.handleClient();
    }
    updateMqtt();
}
