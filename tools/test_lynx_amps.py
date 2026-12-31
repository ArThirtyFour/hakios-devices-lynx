"""Regression tests for the Pixel 7a amp check."""
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class AmpCheck(unittest.TestCase):
    def check_log(self, text):
        script = Path(__file__).with_name("check-lynx-run.py")
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "test.log"
            log.write_text(text)
            return subprocess.run(
                [sys.executable, str(script), str(log), "amps"],
                capture_output=True, text=True,
            )

    cycle = """lynx amp: left: powered up
lynx amp: left on: PWR_CTRL1 0x1, IRQ1_STATUS 0x0 0x0 0x2 0x0 PLL locked
lynx amp: right: powered up
lynx amp: right on: PWR_CTRL1 0x1, IRQ1_STATUS 0x0 0x0 0x2 0x0 PLL locked
lynx amp: left: powered down
lynx amp: right: powered down
"""

    def test_two_complete_cycles(self):
        result = self.check_log(self.cycle * 2)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_previous_lock_cannot_cover_next_cycle(self):
        result = self.check_log(self.cycle + self.cycle.replace(" PLL locked", "", 1))
        self.assertEqual(result.returncode, 1)
        self.assertIn("amps: UNVERIFIED", result.stdout)
        self.assertIn("left", result.stdout)

    def test_lock_outside_power_window(self):
        result = self.check_log("lynx amp: left on: PLL locked\n" +
                                self.cycle.replace(" PLL locked", "", 1))
        self.assertIn("amps: UNVERIFIED", result.stdout)

    def test_fault_takes_precedence(self):
        result = self.check_log(self.cycle + "lynx amp: power-up failed\n")
        self.assertIn("amps: FAIL", result.stdout)


if __name__ == "__main__":
    unittest.main()
