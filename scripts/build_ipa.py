"""Build an unsigned IPA with Xcode on macOS. Never signs or publishes it."""
from __future__ import annotations
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def validate_ipa(ipa: Path) -> dict:
    manifest = json.loads((ROOT / "SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
    with zipfile.ZipFile(ipa) as archive:
        if archive.testzip():
            raise RuntimeError("Invalid IPA CRC")
        info = plistlib.loads(archive.read("Payload/ipavitvang.app/Info.plist"))
        if info["CFBundleIdentifier"] != "com.vitduck.ipavitvang":
            raise RuntimeError("Unexpected bundle identity")
        binary = archive.read("Payload/ipavitvang.app/" + info["CFBundleExecutable"])
        if info.get("CFBundleShortVersionString") != "1.2.0":
            raise RuntimeError("Unexpected IPA version")
        if any(item in binary for item in (b"WebKeyClient", b"/auth/login", b"/auth/game-session",
                                           b"/keys/me", b"vitvang_webkey_session_v2.json")):
            raise RuntimeError("Native login or session handling still present")
        if binary[:4] != bytes.fromhex("cffaedfe"):
            raise RuntimeError("Expected arm64 Mach-O executable")
        project = archive.read("Payload/ipavitvang.app/VitvangR8.payload")
        if hashlib.sha256(project).hexdigest() != manifest["bundled_project_sha256"]:
            raise RuntimeError("IPA does not contain the original R8 resource")
    return {"ipa": ipa.name, "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
            "bytes": ipa.stat().st_size, "signed": False, "device_tested": False,
            "access_mode": "user-selected-security-scoped-folder", "rule_count": 7}


def main() -> None:
    if sys.platform != "darwin":
        raise SystemExit("macOS + Xcode required. Use .github/workflows/build-ipavitvang.yml from Windows.")
    subprocess.run([sys.executable, str(ROOT / "scripts/verify_project.py")], check=True)
    artifacts = ROOT / "build/artifacts"
    artifacts.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ipavitvang-build-") as temp:
        products = Path(temp) / "products"
        command = ["xcodebuild", "-project", str(ROOT / "IpavitVang.xcodeproj"), "-scheme", "ipavitvang",
                   "-configuration", "Release", "-sdk", "iphoneos", "-arch", "arm64",
                   f"CONFIGURATION_BUILD_DIR={products}", "CODE_SIGNING_ALLOWED=NO",
                   "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=", "build"]
        with (artifacts / "xcodebuild.log").open("w", encoding="utf-8") as output:
            process = subprocess.run(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT)
        if process.returncode:
            raise SystemExit("Xcode build failed. See build/artifacts/xcodebuild.log; no IPA created.")
        app = products / "ipavitvang.app"
        binary = app / "ipavitvang"
        subprocess.run(["lipo", str(binary), "-verify_arch", "arm64"], check=True)
        payload = Path(temp) / "Payload"
        payload.mkdir()
        subprocess.run(["ditto", str(app), str(payload / app.name)], check=True)
        ipa = artifacts / "ipavitvang_R8_FolderAccess_1.2_chua_ky.ipa"
        subprocess.run(["ditto", "-c", "-k", "--keepParent", str(payload), str(ipa)], check=True)
        report = validate_ipa(ipa)
        (artifacts / "build_report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        (artifacts / "SHA256SUMS.txt").write_text(f'{report["sha256"]}  {ipa.name}\n', encoding="utf-8")
        print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
