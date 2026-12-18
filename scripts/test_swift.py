"""Run the Swift policy and local transaction tests on macOS, retaining CI logs."""
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    artifacts = ROOT / "build/artifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    commands = [["swiftc", "ThreeOneOSFive/Vitvang/VitvangPolicy.swift",
                 "ThreeOneOSFive/helpers/PatchProjectModels.swift", "ThreeOneOSFive/helpers/PatchTransaction.swift",
                 "tests/PolicyTests.swift", "-o", "build/policy-tests"], ["build/policy-tests"]]
    with (artifacts / "swift-tests.log").open("w", encoding="utf-8") as output:
        for command in commands:
            process = subprocess.Popen(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       text=True, encoding="utf-8", errors="replace")
            for line in process.stdout:
                print(line, end="", flush=True)
                output.write(line)
            code = process.wait()
            if code:
                return code
    return 0


if __name__ == "__main__":
    sys.exit(main())
