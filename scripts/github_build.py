"""Build this source on the explicitly selected GitHub repository.

Uses the user's existing Git credential helper; never prints or stores its token.
Source is committed to a new branch, without modifying the default branch.
"""
from __future__ import annotations
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import urllib.error
import urllib.request
from urllib.parse import urlparse
import zipfile

ROOT = Path(__file__).resolve().parents[1]
REPO = "duckkvitt/ipavitvang"


class SafeRedirects(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, request, fp, code, msg, headers, new_url):
        if urlparse(new_url).scheme != "https":
            raise RuntimeError("Refusing a non-HTTPS download redirect")
        redirected = super().redirect_request(request, fp, code, msg, headers, new_url)
        if redirected is not None and urlparse(new_url).hostname != "api.github.com":
            redirected.remove_header("Authorization")
        return redirected


class GitHub:
    def __init__(self):
        env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never")
        result = subprocess.run(["git", "-c", "credential.interactive=never", "credential", "fill"],
            input="protocol=https\nhost=github.com\nusername=duckkvitt\n\n", text=True,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
        values = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
        self.token = values.get("password")
        if result.returncode or not self.token:
            raise RuntimeError("Cannot access existing GitHub credentials; interactive login may be required.")

    def call(self, method, path, data=None, raw=False):
        url = "https://api.github.com" + path
        payload = None if data is None else json.dumps(data).encode("utf-8")
        request = urllib.request.Request(url, data=payload, method=method, headers={
            "Authorization": "Bearer " + self.token, "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "ipavitvang-build",
            "Content-Type": "application/json"})
        try:
            with urllib.request.build_opener(SafeRedirects()).open(request, timeout=60) as response:
                content = response.read()
                return content if raw else (json.loads(content) if content else None)
        except urllib.error.HTTPError as error:
            detail = error.read().decode("utf-8", errors="replace")
            try: detail = json.loads(detail).get("message", "API request failed")
            except (ValueError, AttributeError): detail = "API request failed"
            raise RuntimeError(f"GitHub {method} {path}: HTTP {error.code}: {detail}") from None


def inspect(api):
    user = api.call("GET", "/user")
    if user["login"].lower() != "duckkvitt":
        raise RuntimeError("GitHub credential belongs to a different account")
    repo = api.call("GET", f"/repos/{REPO}")
    if not repo.get("permissions", {}).get("push"):
        raise RuntimeError("GitHub account does not have write access to the selected repository")
    return {"repo": REPO, "private": repo["private"], "default_branch": repo["default_branch"],
            "size": repo["size"], "can_push": True, "actions_url": repo["html_url"] + "/actions"}


def upload(api):
    metadata = inspect(api)
    subprocess.run(["python", str(ROOT / "scripts/verify_project.py")], check=True, cwd=ROOT)
    subprocess.run(["python", str(ROOT / "scripts/package_source.py")], check=True, cwd=ROOT)
    branch = "codex/ipavitvang-build-" + datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    with zipfile.ZipFile(ROOT / "dist/IpavitVang_Source.zip") as archive:
        files = {name: archive.read(name) for name in archive.namelist()}
    workflow = files[".github/workflows/build-ipavitvang.yml"].decode("utf-8")
    workflow = workflow.replace("on:\n  workflow_dispatch:\n", "on:\n  workflow_dispatch:\n  push:\n    branches:\n      - 'codex/ipavitvang-build-*'\n")
    if "  push:" not in workflow:
        raise RuntimeError("Workflow trigger could not be prepared")
    files[".github/workflows/build-ipavitvang.yml"] = workflow.encode("utf-8")
    # Use an isolated checkout and a normal push so GitHub runs the push workflow.
    checkout = ROOT / "build/github-upload" / branch.rsplit("/", 1)[-1]
    checkout.mkdir(parents=True)
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never")
    def git(*arguments):
        return subprocess.run(["git", "-C", str(checkout), *arguments], check=True, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True).stdout.strip()
    git("init", "-b", metadata["default_branch"])
    git("config", "user.name", "duckkvitt")
    git("config", "user.email", "duckkvitt@users.noreply.github.com")
    git("remote", "add", "origin", "https://github.com/" + REPO + ".git")
    if metadata["size"] == 0:
        (checkout / "README.md").write_bytes(files["README.md"])
        git("add", "--", "README.md")
        git("commit", "-m", "Initialize ipavitvang build repository")
        git("push", "origin", metadata["default_branch"])
        git("checkout", "-b", branch)
    else:
        git("fetch", "--depth=1", "origin", metadata["default_branch"])
        git("checkout", "-b", branch, "FETCH_HEAD")
    for name, content in files.items():
        path = (checkout / name).resolve()
        if not path.is_relative_to(checkout.resolve()):
            raise RuntimeError("Unexpected archive path")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    git("--literal-pathspecs", "add", "--", *sorted(files))
    git("commit", "-m", "Build ipavitvang R8 with user-selected folder access")
    sha = git("rev-parse", "HEAD")
    git("push", "origin", "HEAD:refs/heads/" + branch)
    state = {**metadata, "branch": branch, "commit": sha, "files": len(files), "checkout": str(checkout)}
    (ROOT / "build/github-build-state.json").write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(state))


def status(api):
    state = json.loads((ROOT / "build/github-build-state.json").read_text(encoding="utf-8"))
    runs = api.call("GET", f'/repos/{REPO}/actions/runs?head_sha={state["commit"]}&per_page=10')
    summary = [{key: run[key] for key in ["id", "status", "conclusion", "html_url", "head_sha"]} for run in runs["workflow_runs"]]
    print(json.dumps({"branch": state["branch"], "runs": summary}))


def latest_run(api):
    state = json.loads((ROOT / "build/github-build-state.json").read_text(encoding="utf-8"))
    runs = api.call("GET", f'/repos/{REPO}/actions/runs?head_sha={state["commit"]}&per_page=10')["workflow_runs"]
    if not runs:
        raise RuntimeError("No workflow run is available yet")
    return runs[0]


def sync(api):
    inspect(api)
    state_path = ROOT / "build/github-build-state.json"
    state = json.loads(state_path.read_text(encoding="utf-8"))
    checkout = Path(state["checkout"]).resolve()
    if not checkout.is_relative_to((ROOT / "build/github-upload").resolve()):
        raise RuntimeError("Unexpected source checkout")
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GCM_INTERACTIVE="never")
    def git(*arguments):
        return subprocess.run(["git", "-C", str(checkout), *arguments], check=True, env=env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True).stdout.strip()
    if git("rev-parse", "HEAD") != state["commit"] or git("status", "--porcelain"):
        raise RuntimeError("Build checkout was changed; refusing to overwrite it")
    subprocess.run(["python", str(ROOT / "scripts/verify_project.py")], check=True, cwd=ROOT)
    subprocess.run(["python", str(ROOT / "scripts/package_source.py")], check=True, cwd=ROOT)
    with zipfile.ZipFile(ROOT / "dist/IpavitVang_Source.zip") as archive:
        files = {name: archive.read(name) for name in archive.namelist()}
    workflow = files[".github/workflows/build-ipavitvang.yml"].decode("utf-8").replace(
        "on:\n  workflow_dispatch:\n", "on:\n  workflow_dispatch:\n  push:\n    branches:\n      - 'codex/ipavitvang-build-*'\n")
    files[".github/workflows/build-ipavitvang.yml"] = workflow.encode("utf-8")
    for name, content in files.items():
        path = (checkout / name).resolve()
        if not path.is_relative_to(checkout):
            raise RuntimeError("Unexpected source path")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    git("--literal-pathspecs", "add", "--", *sorted(files))
    obsolete = "ThreeOneOSFive/Vitvang/WebKeyClient.swift"
    if obsolete not in files and git("ls-files", "--", obsolete):
        git("rm", "--", obsolete)
    git("commit", "-m", "Leave key verification to R8 and preserve game sessions during restore")
    state["commit"] = git("rev-parse", "HEAD")
    git("push", "origin", "HEAD:refs/heads/" + state["branch"])
    state_path.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(state))


def logs(api):
    run = latest_run(api)
    jobs = api.call("GET", f'/repos/{REPO}/actions/runs/{run["id"]}/jobs')["jobs"]
    print(json.dumps({"run_id": run["id"], "url": run["html_url"], "jobs": [
        {"id": job["id"], "name": job["name"], "status": job["status"], "conclusion": job["conclusion"],
         "steps": [{"name": step["name"], "conclusion": step["conclusion"]} for step in job.get("steps", [])]} for job in jobs]}))
    for job in jobs:
        if job["status"] != "completed":
            continue
        try:
            content = api.call("GET", f'/repos/{REPO}/actions/jobs/{job["id"]}/logs', raw=True)
            text = content.decode("utf-8", errors="replace")
            (ROOT / f'build/actions-job-{job["id"]}.log').write_text(text, encoding="utf-8")
            print("\n".join(text.splitlines()[-100:]))
        except RuntimeError as error:
            print(str(error))
        if job.get("check_run_url"):
            path = urlparse(job["check_run_url"]).path + "/annotations"
            notes = api.call("GET", path)
            print(json.dumps({"annotations": [{"message": note["message"], "path": note.get("path")} for note in notes]}))


def download(api):
    run = latest_run(api)
    if run["conclusion"] != "success":
        raise RuntimeError("Workflow has not succeeded; not reporting an IPA as built")
    artifacts = api.call("GET", f'/repos/{REPO}/actions/runs/{run["id"]}/artifacts')["artifacts"]
    for artifact in artifacts:
        if artifact["name"] != "ipavitvang-R8-folder-access" or artifact["expired"]:
            continue
        content = api.call("GET", f'/repos/{REPO}/actions/artifacts/{artifact["id"]}/zip', raw=True)
        target = ROOT / "dist/GitHubBuildArtifacts.zip"
        target.write_bytes(content)
        destination = ROOT / "build/downloaded-artifacts" / str(run["id"])
        destination.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(target) as archive:
            for name in archive.namelist():
                path = (destination / name).resolve()
                if not path.is_relative_to(destination.resolve()):
                    raise RuntimeError("Unexpected artifact path")
                if not name.endswith("/"):
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(archive.read(name))
        from build_ipa import validate_ipa
        import shutil
        reports = []
        for ipa in destination.rglob("*.ipa"):
            report = validate_ipa(ipa)
            output = ROOT / "dist" / ipa.name
            shutil.copyfile(ipa, output)
            reports.append({**report, "local_path": str(output)})
        if not reports:
            raise RuntimeError("Successful workflow artifact does not contain an IPA")
        result = {"run_id": run["id"], "url": run["html_url"], "reports": reports}
        (ROOT / "build/github-build-result.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(result))
        return
    raise RuntimeError("Expected workflow artifact is not available")


def diagnose(api):
    import io
    import hashlib
    import plistlib
    run = latest_run(api)
    artifacts = api.call("GET", f'/repos/{REPO}/actions/runs/{run["id"]}/artifacts')["artifacts"]
    for artifact in artifacts:
        if artifact["name"] != "ipavitvang-R8-folder-access":
            continue
        content = api.call("GET", f'/repos/{REPO}/actions/artifacts/{artifact["id"]}/zip', raw=True)
        (ROOT / f'build/diagnostic-{run["id"]}.zip').write_bytes(content)
        with zipfile.ZipFile(io.BytesIO(content)) as archive:
            for name in archive.namelist():
                if name.endswith("xcodebuild.log"):
                    log = archive.read(name).decode("utf-8", errors="replace")
                    print("\n".join(line for line in log.splitlines() if "VitvangR8" in line))
                if name.endswith(".ipa"):
                    with zipfile.ZipFile(io.BytesIO(archive.read(name))) as ipa:
                        raw = ipa.read("Payload/ipavitvang.app/VitvangR8.payload")
                    source = (ROOT / "ThreeOneOSFive/Vitvang/VitvangR8.payload").read_bytes()
                    before, after = plistlib.loads(source), plistlib.loads(raw)
                    print(json.dumps({"source_bytes": len(source), "ipa_bytes": len(raw),
                        "source_hash": hashlib.sha256(source).hexdigest(), "ipa_hash": hashlib.sha256(raw).hexdigest(),
                        "equivalent_plist": before == after,
                        "all_seven_payload_bytes_identical": all(a["replacementData"] == b["replacementData"] for a, b in zip(before["rules"], after["rules"]))}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["inspect", "upload", "sync", "status", "logs", "download", "diagnose"])
    args = parser.parse_args()
    api = GitHub()
    if args.action == "inspect": print(json.dumps(inspect(api)))
    elif args.action == "upload": upload(api)
    elif args.action == "status": status(api)
    elif args.action == "sync": sync(api)
    elif args.action == "logs": logs(api)
    elif args.action == "diagnose": diagnose(api)
    else: download(api)


if __name__ == "__main__":
    try: main()
    except (RuntimeError, urllib.error.URLError, subprocess.CalledProcessError) as error:
        print(str(error))
        raise SystemExit(1)
