#!/usr/bin/env python3
"""Local, read-only web monitor for ESP32 [MON] serial events."""

from __future__ import annotations

import argparse
import json
import threading
import time
from collections import deque
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

WEB_ROOT = Path(__file__).with_name("web")
MAX_EVENTS = 250


def parse_monitor_line(line: str) -> dict[str, Any] | None:
    """Parse only the redacted machine-readable firmware channel."""
    marker = "[MON] "
    if not line.startswith(marker):
        return None
    try:
        event = json.loads(line[len(marker):])
    except (json.JSONDecodeError, TypeError):
        return None
    if not isinstance(event, dict) or event.get("type") not in {"gpio", "command", "auth", "state"}:
        return None
    return event


class Monitor:
    def __init__(self) -> None:
        self.lock = threading.RLock()
        self.events: deque[dict[str, Any]] = deque(maxlen=MAX_EVENTS)
        self.gpios: dict[str, dict[str, Any]] = {}
        self.gate_state: dict[str, Any] = {"unlocked": False, "latched": False, "doorOpen": False}
        self.port: str | None = None
        self.demo = False
        self.serial_obj: Any = None
        self.reader: threading.Thread | None = None
        self._serial_lock = threading.RLock()
        self.demo_stop = threading.Event()

    def add_event(self, event: dict[str, Any], source: str = "USB SERIAL") -> None:
        item = dict(event)
        item["time"] = datetime.now().astimezone().strftime("%H:%M:%S.%f")[:-3]
        item["source"] = source
        with self.lock:
            if item.get("type") == "gpio" and "gpio" in item:
                self.gpios[str(item["gpio"])] = item
            elif item.get("type") == "state":
                self.gate_state.update({k: item[k] for k in ("unlocked", "latched", "doorOpen") if k in item})
            self.events.appendleft(item)

    def snapshot(self) -> dict[str, Any]:
        with self.lock:
            return {"port": self.port, "demo": self.demo, "gpios": self.gpios,
                    "gateState": self.gate_state, "events": list(self.events)}

    def connect(self, port: str) -> None:
        if not port or len(port) > 64:
            raise ValueError("Cổng COM không hợp lệ.")
        if self.demo:
            self.stop_demo()
        self.disconnect()
        try:
            import serial  # type: ignore[import-not-found]
        except ImportError as exc:
            raise RuntimeError("Chưa cài pyserial. Chạy: py -m pip install -r tools/monitor/requirements.txt") from exc
        serial_obj = serial.Serial(port=port, baudrate=115200, timeout=0.25)
        reader = threading.Thread(target=self._read_serial, args=(serial_obj,), daemon=True)
        with self._serial_lock:
            self.serial_obj = serial_obj
            self.port = port
            self.reader = reader
        reader.start()

    def _read_serial(self, serial_obj: Any) -> None:
        while True:
            with self._serial_lock:
                if self.serial_obj is not serial_obj:
                    break
            try:
                raw = serial_obj.readline()
                if raw:
                    event = parse_monitor_line(raw.decode("utf-8", errors="replace").strip())
                    if event:
                        self.add_event(event)
            except Exception as exc:  # Serial cable removal or driver error.
                with self._serial_lock:
                    is_current = self.serial_obj is serial_obj
                    if is_current:
                        self.serial_obj = None
                        self.port = None
                        self.reader = None
                if is_current:
                    self.add_event({"type": "system", "message": f"Mất kết nối Serial: {exc}"})
                    try:
                        serial_obj.close()
                    except Exception:
                        pass
                break

    def disconnect(self) -> None:
        with self._serial_lock:
            serial_obj, reader = self.serial_obj, self.reader
            self.serial_obj = None
            self.reader = None
            self.port = None
        if serial_obj is not None:
            try:
                cancel_read = getattr(serial_obj, "cancel_read", None)
                if cancel_read is not None:
                    cancel_read()
            except Exception:
                pass
            try:
                serial_obj.close()
            except Exception:
                pass
        if reader is not None and reader is not threading.current_thread():
            reader.join(timeout=1)

    def start_demo(self) -> None:
        self.disconnect()
        self.demo_stop.clear()
        self.demo = True
        threading.Thread(target=self._demo_loop, daemon=True).start()

    def stop_demo(self) -> None:
        self.demo_stop.set()
        self.demo = False

    def _demo_loop(self) -> None:
        cycle = 0
        while not self.demo_stop.is_set():
            cycle += 1
            self.add_event({"type": "command", "transport": "BLE", "command": "UNLOCK_PULSE", "result": "AUTH_OK"}, "DEMO")
            self.add_event({"type": "gpio", "gpio": 26, "level": 0, "signal": "LOCK_RELAY_UNLOCK"}, "DEMO")
            self.add_event({"type": "gpio", "gpio": 27, "level": 0, "signal": "AUX_RELAY_ON"}, "DEMO")
            self.add_event({"type": "gpio", "gpio": 25, "level": 1, "signal": "BUZZER_ON"}, "DEMO")
            self.add_event({"type": "gpio", "gpio": 2, "level": 1, "signal": "STATUS_LED_ON"}, "DEMO")
            self.add_event({"type": "state", "event": "BLE_UNLOCK", "unlocked": True, "latched": False, "doorOpen": False}, "DEMO")
            if self.demo_stop.wait(0.18):
                break
            self.add_event({"type": "gpio", "gpio": 25, "level": 0, "signal": "BUZZER_OFF"}, "DEMO")
            if self.demo_stop.wait(2.2):
                break
            self.add_event({"type": "gpio", "gpio": 26, "level": 1, "signal": "LOCK_RELAY_LOCK"}, "DEMO")
            self.add_event({"type": "gpio", "gpio": 27, "level": 1, "signal": "AUX_RELAY_OFF"}, "DEMO")
            self.add_event({"type": "state", "event": "AUTO_RELOCK", "unlocked": False, "latched": False, "doorOpen": False}, "DEMO")
            if self.demo_stop.wait(2.8):
                break


monitor = Monitor()


class Handler(BaseHTTPRequestHandler):
    server_version = "GateMonitor/1.0"

    def log_message(self, fmt: str, *args: Any) -> None:
        print(f"[WEB] {self.address_string()} {fmt % args}")

    def _json(self, payload: Any, status: int = 200) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _body(self) -> dict[str, Any]:
        size = min(int(self.headers.get("Content-Length", "0")), 4096)
        return json.loads(self.rfile.read(size) or b"{}")

    def do_GET(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        if path == "/api/state":
            return self._json(monitor.snapshot())
        if path == "/api/ports":
            try:
                from serial.tools import list_ports  # type: ignore[import-not-found]
                ports = [{"device": p.device, "description": p.description} for p in list_ports.comports()]
            except ImportError:
                ports = []
            return self._json({"ports": ports})
        if path in {"/", "/index.html"}:
            page = (WEB_ROOT / "index.html").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            return self.wfile.write(page)
        return self._json({"error": "not_found"}, 404)

    def do_POST(self) -> None:  # noqa: N802
        path = urlparse(self.path).path
        try:
            if path == "/api/connect":
                monitor.connect(str(self._body().get("port", "")))
                return self._json({"ok": True, "port": monitor.port})
            if path == "/api/disconnect":
                monitor.disconnect()
                return self._json({"ok": True, "port": monitor.port, "demo": monitor.demo})
            if path == "/api/demo/start":
                monitor.start_demo()
                return self._json({"ok": True, "demo": True})
            if path == "/api/demo/stop":
                monitor.stop_demo()
                return self._json({"ok": True, "demo": False})
            return self._json({"error": "not_found"}, 404)
        except (ValueError, RuntimeError, OSError, json.JSONDecodeError) as exc:
            return self._json({"error": str(exc)}, 400)


def main() -> None:
    parser = argparse.ArgumentParser(description="Web monitor for ESP32 smart gate GPIO and app events")
    parser.add_argument("--port", type=int, default=8765, help="Local web port (default: 8765)")
    parser.add_argument("--demo", action="store_true", help="Start the GPIO simulation automatically")
    args = parser.parse_args()
    if args.demo:
        monitor.start_demo()
        print("GPIO demo mode started.")
    server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    print(f"ESP32 Gate Monitor: http://127.0.0.1:{args.port}")
    print("Listening locally. Press Ctrl+C to exit.")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopping monitor...")
    finally:
        monitor.stop_demo()
        monitor.disconnect()
        server.server_close()


if __name__ == "__main__":
    main()
