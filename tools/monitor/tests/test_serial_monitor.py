import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from serial_monitor import Monitor, parse_monitor_line


class SerialMonitorTests(unittest.TestCase):
    def test_parses_redacted_gpio_event(self):
        event = parse_monitor_line('[MON] {"type":"gpio","gpio":26,"level":0,"signal":"LOCK_RELAY_UNLOCK"}')
        self.assertEqual(event, {"type": "gpio", "gpio": 26, "level": 0, "signal": "LOCK_RELAY_UNLOCK"})

    def test_ignores_non_monitor_serial_lines(self):
        self.assertIsNone(parse_monitor_line("[SEC] Default initial PIN='123456'."))

    def test_ignores_malformed_or_unsupported_events(self):
        self.assertIsNone(parse_monitor_line('[MON] {"type":"gpio"'))
        self.assertIsNone(parse_monitor_line('[MON] {"type":"credentials","pin":"1234"}'))

    def test_tracks_gpio_and_state(self):
        monitor = Monitor()
        monitor.add_event({"type": "gpio", "gpio": 26, "level": 0, "signal": "LOCK_RELAY_UNLOCK"}, "DEMO")
        monitor.add_event({"type": "state", "unlocked": True, "latched": False, "doorOpen": False}, "DEMO")
        snapshot = monitor.snapshot()
        self.assertEqual(snapshot["gpios"]["26"]["signal"], "LOCK_RELAY_UNLOCK")
        self.assertTrue(snapshot["gateState"]["unlocked"])


if __name__ == "__main__":
    unittest.main()
