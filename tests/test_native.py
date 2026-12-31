import json
import re
import unittest
from pathlib import Path
from unittest.mock import patch
import native

class NativeGuardTest(unittest.TestCase):
    def check(self, endpoints, expect_pass, status="running", arch="amd64", machine=None, runner=None):
        host, arch_name = native.NATIVE[arch]
        parts = ["Driver: docker-container"]
        for ep in endpoints:
            parts += ["Endpoint: " + ep, "Status: " + status, "Platforms: linux/" + arch]
        out = ["default", native.SOCKET, "linux/" + host, "\n".join(parts)]
        with patch.dict(native.os.environ, {"RUNNER_ARCH": runner or arch_name,
                                            "DOCKER_HOST": "", "DOCKER_CONTEXT": ""}, clear=True), \
             patch.object(native.platform, "machine", return_value=machine or host), \
             patch.object(native, "capture", side_effect=out):
            if expect_pass:
                self.assertTrue(native.check_native(arch, "local-builder")["native"])
            else:
                with self.assertRaises(ValueError):
                    native.check_native(arch, "local-builder")

    def test_local_socket(self):
        self.check([native.SOCKET], True)
        self.check([native.SOCKET], True, arch="arm64")

    def test_default_context(self):
        self.check(["default"], True)

    def test_remote_and_other_local_socket(self):
        for endpoint in ("tcp://localhost:2375", "ssh://host", "unix:///other/socket"):
            self.check([endpoint], False)

    def test_multiple_nodes(self):
        self.check(["default", native.SOCKET], False)

    def test_stopped(self):
        self.check([native.SOCKET], False, status="stopped")

    def test_wrong_host_arch(self):
        self.check([native.SOCKET], False, machine="aarch64")

class BinaryPinTest(unittest.TestCase):
    def test_exact_binary_digest_shapes_and_documented_identity(self):
        root = Path(__file__).resolve().parents[1]
        dockerfile = (root / "Dockerfile").read_text(encoding="utf-8")
        provenance = (root / "PROVENANCE.md").read_text(encoding="utf-8")
        record = json.loads((root / "docs/release-verification.json").read_text(encoding="utf-8"))
        pins = dict(re.findall(r"(amd64|arm64)\) echo '([0-9a-f]+)  /out/bao'", dockerfile))
        self.assertEqual(set(pins), {"amd64", "arm64"})
        for artifact in record["artifacts"]:
            arch = artifact["platform"].split("/")[1]
            digest = artifact["binary_sha256"]
            self.assertRegex(digest, r"^[0-9a-f]{64}$")
            self.assertEqual(pins[arch], digest)
            self.assertIn(digest, provenance)

    def test_exact_owner_dispatch_scope(self):
        repo = "hhftechnology/hhf-image-secrets-service"
        env = {"GITHUB_REPOSITORY": repo, "GITHUB_EVENT_NAME": "workflow_dispatch"}
        for ref in ("refs/heads/main", "refs/heads/fix/arm64-binary-pin"):
            native.check_owner_dispatch(repo, dict(env, GITHUB_REF=ref))
        for ref in ("refs/heads/dev", "refs/tags/v1", "refs/pull/1/merge"):
            with self.assertRaises(ValueError):
                native.check_owner_dispatch(repo, dict(env, GITHUB_REF=ref))
        for bad in (dict(env, GITHUB_REF="refs/heads/main", GITHUB_EVENT_NAME="pull_request"),
                    dict(env, GITHUB_REF="refs/heads/main", GITHUB_REPOSITORY="other/fork")):
            with self.assertRaises(ValueError):
                native.check_owner_dispatch(repo, bad)


if __name__ == "__main__":
    unittest.main()
