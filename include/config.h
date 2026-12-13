#pragma once

#include <Arduino.h>

// ============================================================================
// Device Identity & BLE GATT UUIDs
// ============================================================================
#define DEVICE_NAME            "ESP32-GATE-LOCK"
#define MDNS_HOSTNAME          "esp32-gate"

#define BLE_SERVICE_UUID       "b4e10001-7a3c-4f2e-9b1d-6e5f4a3c2b10"
#define CHAR_CHALLENGE_UUID    "b4e10002-7a3c-4f2e-9b1d-6e5f4a3c2b10"
#define CHAR_COMMAND_UUID      "b4e10003-7a3c-4f2e-9b1d-6e5f4a3c2b10"
#define CHAR_STATUS_UUID       "b4e10004-7a3c-4f2e-9b1d-6e5f4a3c2b10"

// ============================================================================
// GPIO Mapping (Avoids strapping pins GPIO 0, 2, 12, 15 for critical relays)
// ============================================================================
constexpr uint8_t PIN_RELAY_LOCK   = 26;  // Relay 1: 12V Gate Electric Lock
constexpr uint8_t PIN_RELAY_AUX    = 27;  // Relay 2: Auxiliary light / strobe / chime
constexpr uint8_t PIN_BUZZER       = 25;  // Piezo buzzer
constexpr uint8_t PIN_STATUS_LED   = 2;   // On-board status LED
constexpr uint8_t PIN_DOOR_SENSOR  = 32;  // Magnetic reed switch (LOW = closed, HIGH = open)
constexpr uint8_t PIN_EXIT_BUTTON  = 33;  // Indoor physical exit button (active LOW)

// ============================================================================
// Relay & Sensor Polarity
// ============================================================================
#define RELAY_ACTIVE_LOW 1
#if RELAY_ACTIVE_LOW
  constexpr uint8_t RELAY_ON  = LOW;
  constexpr uint8_t RELAY_OFF = HIGH;
#else
  constexpr uint8_t RELAY_ON  = HIGH;
  constexpr uint8_t RELAY_OFF = LOW;
#endif

// 0 = Fail-Secure (energize relay to unlock 12V strike/bolt)
// 1 = Fail-Safe (energize relay to stay locked, cut power to unlock maglock)
#define LOCK_IS_FAIL_SAFE 0

// 1 = Magnetic reed switch pulls GPIO 32 LOW when gate is physically closed
#define DOOR_CLOSED_STATE LOW

// ============================================================================
// Security & Anti-Brute-Force
// ============================================================================
constexpr char     DEFAULT_PIN[]       = "123456";
constexpr size_t   NONCE_LEN           = 16;
constexpr size_t   HMAC_LEN            = 32;
constexpr size_t   MIN_PIN_LEN         = 4;
constexpr size_t   MAX_PIN_LEN         = 16;
constexpr uint8_t  MAX_FAILED_ATTEMPTS = 5;
constexpr uint32_t LOCKOUT_DURATION_MS = 30000;

// ============================================================================
// Gate Timing Defaults
// ============================================================================
constexpr uint32_t DEFAULT_UNLOCK_HOLD_MS = 4000;   // Default 4s unlock pulse
constexpr uint32_t MIN_UNLOCK_HOLD_MS     = 1000;
constexpr uint32_t MAX_UNLOCK_HOLD_MS     = 30000;
constexpr uint32_t DOOR_OPEN_ALARM_MS     = 45000;  // Warn if gate left open > 45s

// ============================================================================
// Optional Initial Wi-Fi & MQTT Defaults (can also be updated at runtime via BLE)
// ============================================================================
#define DEFAULT_WIFI_SSID      ""
#define DEFAULT_WIFI_PASS      ""
#define DEFAULT_MQTT_HOST      ""
constexpr uint16_t DEFAULT_MQTT_PORT = 1883;
#define DEFAULT_MQTT_USER      ""
#define DEFAULT_MQTT_PASS      ""
#define DEFAULT_MQTT_PREFIX    "motogate/esp32-gate"
constexpr uint16_t HTTP_SERVER_PORT  = 80;
