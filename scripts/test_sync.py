import json
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

sync = runpy.run_path(str(Path(__file__).resolve().parents[1] / "sync"))


class SyncTests(unittest.TestCase):
    """Exercise git object parsing, schema drift, a rename, and missing or ambiguous operations."""

    def test_upstream_transitions(self):
        key = "GET /zones"
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=root, text=True).strip()
            git("init", "-q")
            mapping = root / "src/generated/forge-mcp/zones/tools.ts"
            spec = root / "src/generated/spec/spec.json.txt"
            for f in (mapping, spec):
                f.parent.mkdir(parents=True)
            def revision(name, required=False, duplicate=False, path="/zones"):
                op = {"parameters": [{"name": "page", "required": required}]}
                spec.write_text(json.dumps({"paths": {path: {"get": op}}}))
                tool = ('  {\n    name: "' + name + '",\n    [OPERATION]: {\n'
                        '      method: "GET",\n      path: "' + path + '",\n    },\n  },\n')
                mapping.write_text(tool * (2 if duplicate else 1))
                git("add", ".")
                git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
                    "-c", "commit.gpgSign=false", "commit", "-qm", "fixture")
                return git("rev-parse", "HEAD")
            start = revision("zones_list")
            initial, names = sync["read_contracts"](root, start, [key])
            first = sync["render_routes"](names)
            self.assertIn('"zones_list"', first)
            renamed = revision("zones_listV2")
            same, names = sync["read_contracts"](root, renamed, [key])
            self.assertEqual(initial, same)
            self.assertIn('"zones_listV2"', sync["render_routes"](names))
            self.assertEqual(sync["read_contracts"](root, start, [key])[0], initial)
            changed = revision("zones_listV2", required=True)
            hashes, _ = sync["read_contracts"](root, changed, [key])
            with self.assertRaisesRegex(ValueError, "GET /zones"):
                sync["check_hashes"](initial, hashes, None, changed)
            sync["check_hashes"](initial, hashes, changed, changed)
            ambiguous = revision("zones_listV2", duplicate=True)
            with self.assertRaisesRegex(ValueError, "Ambiguous"):
                sync["read_contracts"](root, ambiguous, [key])
            absent = revision("zones_listV2", path="/another")
            with self.assertRaisesRegex(ValueError, "Missing upstream operation: GET /zones"):
                sync["read_contracts"](root, absent, [key])


if __name__ == "__main__":
    unittest.main()
