"""Check the integration against installed backend dependencies; never starts its DB."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("backend", type=Path)
    args = parser.parse_args()
    backend = args.backend.resolve()
    subprocess.run([sys.executable, str(ROOT / "scripts/integrate_backend.py"), str(backend), "--check"], check=True, cwd=ROOT)
    subprocess.run(["node", str(backend / "node_modules/typescript/bin/tsc"), "--project", str(ROOT / "build/backend-check/tsconfig.json")], check=True, cwd=ROOT)
    env = dict(os.environ)
    env["NODE_PATH"] = os.pathsep.join([str(backend / "node_modules"), str(backend / "apps/api/node_modules")])
    result = subprocess.run(["node", "--test", str(ROOT / "tests/backend.test.cjs")], env=env, cwd=ROOT,
                            text=True, encoding="utf-8", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    (ROOT / "build/backend-tests.txt").write_text(result.stdout, encoding="utf-8")
    print(result.stdout)
    if result.returncode:
        raise SystemExit(result.returncode)
    (ROOT / "build/backend-verification.json").write_text(json.dumps({
        "typecheck": "pass", "runtime_tests": "pass", "database_access": False, "deployed": False
    }, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
