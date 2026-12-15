"""Fail-closed profile parsing without a container or network."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class CryptoProfilesTests(unittest.TestCase):
    def run_policy(self, profile="hybrid-pq", mutation=None, legacy="off", dump=""):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            profiles = root / "profiles"
            profiles.mkdir()
            for path in (ROOT / "container/crypto-profiles").glob("*.profile"):
                value = path.read_text()
                if mutation:
                    value = mutation(value)
                (profiles / path.name).write_text(value)
            script = (ROOT / "container/entrypoint.sh").read_text().replace(
                "/etc/nginx/crypto-profiles", str(profiles)
            ).replace("/tmp/nginx-crypto", str(root / "rendered")).replace("/tmp/nginx-client-body", str(root / "body"))
            (root / "entrypoint").write_text(script)
            # Stand in for the native library/configuration validation only.
            (root / "nginx").write_text("#!/bin/sh\ncat <<'DUMP'\n" + dump + "\nDUMP\n")
            (root / "nginx").chmod(0o755)
            result = subprocess.run(
                ["bash", str(root / "entrypoint")],
                env=os.environ | {"PATH": f"{root}:{os.environ['PATH']}",
                                  "NGINX_CRYPTO_PROFILE": profile,
                                  "NGINX_LEGACY_TLS12": legacy},
                text=True, capture_output=True, check=False,
            )
            files = {p.name: p.read_text() for p in (root / "rendered").glob("*.conf")}
            return result, files

    def test_supported_profiles_render_all_directions(self):
        for profile in ("hybrid-pq", "classical-compat"):
            result, files = self.run_policy(profile)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(f"profile={profile}", result.stderr)
            self.assertIn("sha256=", result.stderr)
            for prefix in ("ssl", "proxy_ssl", "grpc_ssl"):
                self.assertIn(f"{prefix}_protocols TLSv1.3;", files["http.conf"])
                self.assertIn(f"{prefix}_conf_command Ciphersuites ", files["http.conf"])
            self.assertEqual("X25519MLKEM768" in files["http.conf"], profile == "hybrid-pq")
            self.assertEqual(files["legacy.conf"], "")

    def test_legacy_opt_in_never_changes_internal_policy(self):
        result, files = self.run_policy(legacy="on")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ssl_protocols TLSv1.2 TLSv1.3;", files["legacy.conf"])
        self.assertNotIn("TLSv1.2", files["http.conf"])
        self.assertNotIn("proxy_ssl", files["legacy.conf"])
        self.assertNotIn("grpc_ssl", files["legacy.conf"])

    def test_unknown_unavailable_empty_profiles_and_bad_opt_in_fail(self):
        for profile in ("", "unknown", "cnsa2", "../hybrid-pq"):
            self.assertNotEqual(self.run_policy(profile)[0].returncode, 0)
        self.assertNotEqual(self.run_policy(legacy="yes")[0].returncode, 0)

    def test_malformed_and_weak_profile_data_fail(self):
        mutations = (
            lambda s: s + "unknown=value\n",
            lambda s: s + "groups=X25519\n",
            lambda s: s.replace("version=1", "version=2"),
            lambda s: s.replace("protocols=TLSv1.3", "protocols=TLSv1.2 TLSv1.3"),
            lambda s: s.replace("groups=X25519MLKEM768:X25519:secp256r1", "groups="),
            lambda s: s.replace("X25519:secp256r1", "X25519:X25519"),
            lambda s: s.replace("secp256r1", "unknown-group"),
            lambda s: s.replace("secp256r1", "secp192r1"),
            lambda s: s.replace("TLS_AES_256_GCM_SHA384", "unknown-suite"),
            lambda s: s.replace("ECDHE-RSA-AES128-GCM-SHA256", "AES128-SHA"),
            lambda s: s.replace("groups=X25519MLKEM768:X25519:secp256r1", "groups=X25519"),
        )
        for mutation in mutations:
            result, _ = self.run_policy(mutation=mutation)
            self.assertNotEqual(result.returncode, 0, result.stderr)

    def test_mounted_config_cannot_override_crypto_policy(self):
        for directive in ("ssl_ecdh_curve secp192r1;", "ssl_protocols TLSv1.2;",
                          "proxy_ssl_ciphers DEFAULT;", "grpc_ssl_conf_command Groups auto;"):
            result, _ = self.run_policy(dump="# configuration file /etc/nginx/nginx.conf:\n" + directive)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("policy override", result.stderr)

    def test_tls_config_without_policy_include_fails(self):
        result, _ = self.run_policy(dump="# configuration file /etc/nginx/nginx.conf:\nssl_certificate /tls/server.crt;")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must include", result.stderr)

    def test_all_shipped_profiles_consume_rendered_policy(self):
        for path in (ROOT / "examples/profiles").glob("*/nginx.conf"):
            self.assertIn("include /tmp/nginx-crypto/http.conf;", path.read_text(), str(path))


if __name__ == "__main__":
    unittest.main()
