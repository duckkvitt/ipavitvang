"""Offline integrity checks for the bundled R8 data and app project."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]


def verify() -> dict:
    manifest = json.loads((ROOT / "SOURCE_MANIFEST.json").read_text(encoding="utf-8"))
    resource = ROOT / "ThreeOneOSFive/Vitvang/VitvangR8.payload"
    raw = resource.read_bytes()
    assert hashlib.sha256(raw).hexdigest() == manifest["bundled_project_sha256"], "R8 resource changed"
    project = plistlib.loads(raw)
    assert project["bundleIdentifiers"] == ["com.garena.game.kgvn"]
    assert len(project["rules"]) == 7
    for rule, expected in zip(project["rules"], manifest["rules"]):
        path = PurePosixPath(rule["relativePath"])
        assert not path.is_absolute() and ".." not in path.parts and "\\" not in str(path)
        assert rule["relativePath"] == expected["path"]
        assert hashlib.sha256(rule["replacementData"]).hexdigest() == expected["sha256"]
        assert len(rule["replacementData"]) == expected["bytes"]
    config = (ROOT / "IpavitVang.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    references = re.findall(r'path = "(ThreeOneOSFive/[^"\n]+)";', config)
    assert references and all((ROOT / path).is_file() for path in references), "Missing build inputs"
    assert set(references) == {p.relative_to(ROOT).as_posix() for p in (ROOT / "ThreeOneOSFive").rglob("*.swift")} | {resource.relative_to(ROOT).as_posix()}
    assert "com.apple.mobile.MobileHouseArrest" not in config
    for source in (ROOT / "ThreeOneOSFive").rglob("*.swift"):
        text = source.read_text(encoding="utf-8")
        assert not any(marker in text for marker in ["WebKeyClient", "URLSession", "SecureField(", "wk_user_refresh", "vitvang_webkey_session_v2.json"]), source
        assert not any(marker in text for marker in ["KernelExploit.run", "MCMActivateContainerPath", "DevicePatchService", "sandbox_extension_consume"]), source
        assert not re.search(r'"[^"\n]*[A-Za-z]\?[A-Za-z][^"\n]*"', text), f"Damaged UTF-8: {source}"
    info = plistlib.loads((ROOT / "ThreeOneOSFive/Info.plist").read_bytes())
    assert info["VitvangProjectSHA256"] == manifest["bundled_project_sha256"]
    return {"payload_integrity": "pass", "rules": 7, "access": "selected-folder-only",
            "project_references": "pass", "native_login": False, "device_tested": False}


if __name__ == "__main__":
    report = verify()
    target = ROOT / "build/offline-verification.json"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))
