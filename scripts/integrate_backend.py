"""Stage or install the native controller into the existing WebKey backend.

Default is read-only with respect to the supplied backend: --check writes a
reviewable copy under this project's build/. --apply is an explicit source edit,
never a deployment. No .env, database or private-data files are copied.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]


def integrate(source: Path) -> None:
    module = source / "app.module.ts"
    text = module.read_text(encoding="utf-8")
    destination = source / "auth/native-auth.controller.ts"
    controller = ROOT / "backend-integration/native-auth.controller.ts"
    if destination.exists() and destination.read_bytes() != controller.read_bytes():
        raise RuntimeError("Existing native controller differs; review it before replacing.")
    if "NativeAuthController" not in text:
        marker = "controllers: ["
        if text.count(marker) != 1:
            raise RuntimeError("AppModule layout changed. Register NativeAuthController manually.")
        text = 'import { NativeAuthController } from "./auth/native-auth.controller";\n' + text.replace(
            marker, marker + "NativeAuthController, ", 1)
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(controller, destination)
    module.write_text(text, encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("backend", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    backend = args.backend.resolve()
    source = backend / "apps/api/src"
    if not (source / "app.module.ts").is_file():
        parser.error("Not a WebKey code-first backend root")
    if args.check:
        source = ROOT / "build/backend-check/src"
        shutil.copytree(backend / "apps/api/src", source, dirs_exist_ok=True)
        tsconfig = json.loads((backend / "apps/api/tsconfig.json").read_text(encoding="utf-8"))
        options = tsconfig["compilerOptions"]
        options.update(baseUrl=backend.as_posix(), outDir="dist", sourceMap=False,
                       paths={"*": ["node_modules/*", "apps/api/node_modules/*"]},
                       typeRoots=[(backend / "node_modules/@types").as_posix(),
                                  (backend / "apps/api/node_modules/@types").as_posix()])
        tsconfig["include"] = ["src/**/*.ts"]
        (source.parent / "tsconfig.json").write_text(json.dumps(tsconfig, indent=2), encoding="utf-8")
    integrate(source)
    print(json.dumps({"mode": "apply" if args.apply else "check", "source": str(source),
                      "controller_sha256": hashlib.sha256((source / "auth/native-auth.controller.ts").read_bytes()).hexdigest(),
                      "deployed": False}))


if __name__ == "__main__":
    main()
