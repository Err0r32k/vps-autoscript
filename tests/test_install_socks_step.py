#!/usr/bin/env python3
"""Regression checks for installer step 14 (authenticated SOCKS5)."""
from pathlib import Path
import hashlib
import re
import unittest

ROOT = Path(__file__).resolve().parent.parent
INSTALL = (ROOT / "install.sh").read_text(encoding="utf-8")
MANAGE = ROOT / "manage.py"


class SocksInstallStep(unittest.TestCase):
    def test_manage_component_pin_matches_file(self):
        match = re.search(r'(?m)^MANAGE_SHA256="([0-9a-f]{64})"$', INSTALL)
        self.assertIsNotNone(match)
        actual = hashlib.sha256(MANAGE.read_bytes()).hexdigest()
        self.assertEqual(match.group(1), actual)

    def test_dante_uses_default_route_interface_not_public_ip(self):
        self.assertIn("external: $IFACE", INSTALL)
        self.assertNotIn("external: $SERVER_IPV4", INSTALL)

    def test_dante_validation_has_python_fallback(self):
        self.assertIn('if DANTE_CHECK_OUTPUT="$(danted -V -f /etc/danted.conf 2>&1)"; then',
                      INSTALL)
        self.assertIn("use_python_dante", INSTALL)
        self.assertIn('DANTE_BACKEND="python"', INSTALL)

    def test_runtime_failure_falls_back_before_verification(self):
        self.assertIn('[[ "$DANTE_BACKEND" == "dante" ]] && ! systemctl is-active --quiet danted',
                      INSTALL)
        self.assertIn('check_cmd "socks5 proxy"', INSTALL)
        self.assertIn('check_cmd "danted config"', INSTALL)

    def test_socks5_stays_authenticated(self):
        self.assertIn("auth required pam_succeed_if.so user ingroup vps-tunnel",
                      INSTALL)
        self.assertIn("socksmethod: pam.username", INSTALL)
        self.assertIn("command: connect udpassociate", INSTALL)


if __name__ == "__main__":
    unittest.main()
