"""Package the reviewable source; excludes local backend copies and user configuration."""
from pathlib import Path
import hashlib
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    names = ["README.md", "LICENSE", "THIRD_PARTY_NOTICES.md", "SOURCE_MANIFEST.json", "VERIFICATION.json", ".gitignore", ".gitattributes"]
    files = [ROOT / name for name in names]
    for directory in ["ThreeOneOSFive", "IpavitVang.xcodeproj", "backend-integration", "scripts", "tests", "docs/upstream"]:
        files.extend(path for path in (ROOT / directory).rglob("*") if path.is_file()
                     and "__pycache__" not in path.parts and path.suffix != ".pyc")
    files.append(ROOT / ".github/workflows/build-ipavitvang.yml")
    output = ROOT / "dist/IpavitVang_Source.zip"
    output.parent.mkdir(exist_ok=True)
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(set(files)):
            archive.write(path, path.relative_to(ROOT).as_posix())
    with zipfile.ZipFile(output) as archive:
        assert archive.testzip() is None
        assert not any(name.startswith(("build/", ".github/modernize/", "private-data/")) or name.endswith(".env") for name in archive.namelist())
        count = len(archive.namelist())
    digest = hashlib.sha256(output.read_bytes()).hexdigest()
    output.with_suffix(".sha256").write_text(f"{digest}  {output.name}\n", encoding="utf-8")
    print(f"Packaged {count} source files: {output.name}; SHA256 {digest}")


if __name__ == "__main__":
    main()
