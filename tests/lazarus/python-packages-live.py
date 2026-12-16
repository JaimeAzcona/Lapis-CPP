"""Offline pip integration tests with disposable venvs and locally built wheels."""
import csv
import hashlib
import base64
import io
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile


checks = 0


def check(value, message):
    global checks
    if not value:
        raise AssertionError(message)
    checks += 1
    print(f"[PASS] {message}")


def run(exe, *args, ok=True, env=None, cwd=None):
    p = subprocess.run([str(exe), *map(str, args)], text=True, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
                       env=env, cwd=cwd)
    if ok and p.returncode:
        raise AssertionError(f"exit {p.returncode}: {p.stdout}")
    if not ok and not p.returncode:
        raise AssertionError(f"unexpected success: {p.stdout}")
    return p


def wheel(folder, name, version, requires=(), editable_root=None):
    dist = name.replace('-', '_')
    info = f"{dist}-{version}.dist-info"
    files = {
        f"{dist}/__init__.py": f"__version__ = {version!r}\n".encode(),
        f"{info}/METADATA": (f"Metadata-Version: 2.1\nName: {name}\nVersion: {version}\n" +
                               "".join(f"Requires-Dist: {r}\n" for r in requires) + "\n").encode(),
        f"{info}/WHEEL": b"Wheel-Version: 1.0\nGenerator: lapis-offline-test\nRoot-Is-Purelib: true\nTag: py3-none-any\n\n",
    }
    if editable_root is not None:
        files[f"{dist}.pth"] = f"{editable_root}\n".encode()
    record = io.StringIO(newline="")
    writer = csv.writer(record, lineterminator="\n")
    for path, content in files.items():
        digest = base64.urlsafe_b64encode(hashlib.sha256(content).digest()).decode().rstrip('=')
        writer.writerow((path, f"sha256={digest}", len(content)))
    writer.writerow((f"{info}/RECORD", "", ""))
    files[f"{info}/RECORD"] = record.getvalue().encode()
    output = folder / f"{dist}-{version}-py3-none-any.whl"
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as zf:
        for path, content in sorted(files.items()):
            info = zipfile.ZipInfo(path, date_time=(2020, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o100644 << 16
            zf.writestr(info, content)
    return output


with tempfile.TemporaryDirectory(prefix="Lapis M6 ü ") as temp:
    root = Path(temp)
    wheels = root / "wheelhouse"
    wheels.mkdir()
    wheel(wheels, "lapis-m6-fixture", "1.0", ["lapis-m6-dep==1.0"])
    wheel(wheels, "lapis-m6-fixture", "2.0", ["lapis-m6-dep==1.0"])
    wheel(wheels, "lapis-m6-dep", "1.0")
    # This package is intentionally installed with --no-deps to test `pip check`.
    wheel(wheels, "lapis-m6-broken", "1.0", ["lapis-m6-absent>=1"])
    env1, env2 = root / "env one ü", root / "env two"
    run(sys.executable, "-m", "venv", env1)
    run(sys.executable, "-m", "venv", env2)
    py1, py2 = env1 / "Scripts" / "python.exe", env2 / "Scripts" / "python.exe"
    pip1 = [py1, "-m", "pip"]
    pip2 = [py2, "-m", "pip"]
    project = root / "project"
    project.mkdir()
    (project / "pip.py").write_text("raise RuntimeError('project pip shadow executed')\n", encoding="utf-8")
    neutral = root / "neutral cwd"
    neutral.mkdir()
    run(py1, "-E", "-m", "pip", "list", "--format=json", cwd=neutral)
    listed = run(py1, "-E", "-m", "pip", "list", "--format=json", cwd=neutral).stdout
    check('"pip"' in listed, "list installed packages from explicit interpreter")

    # Reproduce pip's invalid-distribution warning after an interrupted rename.
    # Windows venv layout is stable; derive it from the fixture path instead of
    # round-tripping a Unicode path through the child process's console codec.
    site_packages = env1 / "Lib" / "site-packages"
    leftover = site_packages / "~broken-1.0.dist-info"
    leftover.mkdir()
    (leftover / "METADATA").write_text("Metadata-Version: 2.1\nName: ~broken\nVersion: 1.0\n\n", encoding="utf-8")
    noisy_list = run(py1, "-E", "-m", "pip", "list", "--format=json", cwd=neutral).stdout
    check("ignoring invalid distribution ~broken" in noisy_list.lower() and '"name"' in noisy_list,
          "leftover dist-info warning coexists with structured package JSON")

    # -E must keep normal user-site discovery. Redirect APPDATA to this disposable
    # fixture so even a user install cannot touch the developer's real profile.
    with tempfile.TemporaryDirectory(prefix="LapisM6UserSite ") as appdata_text:
        appdata = Path(appdata_text)
        user_env = os.environ.copy()
        user_env["APPDATA"] = str(appdata)
        user_site = Path(run(sys.executable, "-E", "-c", "import site; print(site.USER_SITE)", env=user_env).stdout.strip())
        if os.path.commonpath((str(user_site), str(appdata))) != str(appdata):
            raise AssertionError(f"user site did not use disposable APPDATA: {user_site}")
        wheel(wheels, "lapis-m6-user-site", "1.0")
        run(sys.executable, "-E", "-m", "pip", "install", "--user", "--no-index", "--find-links", wheels,
            "lapis-m6-user-site==1.0", env=user_env, cwd=neutral)
        user_list = run(sys.executable, "-E", "-m", "pip", "list", "--format=json", env=user_env, cwd=neutral).stdout
        check('"lapis-m6-user-site"' in user_list,
              "-E preserves user-site package discovery in a disposable APPDATA profile")

    offline = ["--no-index", "--find-links", str(wheels)]
    run(*pip1, "install", *offline, "lapis-m6-fixture==1.0")
    check("1.0" in run(py1, "-c", "import lapis_m6_fixture; print(lapis_m6_fixture.__version__)").stdout,
          "install local wheel and resolve local dependency")
    check("lapis-m6-fixture" not in run(*pip2, "list", "--format=json").stdout,
          "two virtual environments remain isolated")
    run(*pip1, "install", "--upgrade", *offline, "lapis-m6-fixture==2.0")
    check("2.0" in run(py1, "-c", "import lapis_m6_fixture; print(lapis_m6_fixture.__version__)").stdout,
          "upgrade to second local wheel version")
    run(*pip1, "uninstall", "-y", "lapis-m6-fixture")
    check("lapis-m6-fixture" not in run(*pip1, "list", "--format=json").stdout,
          "uninstall selected local package")

    reqs = root / "requirements ü.txt"
    reqs.write_text("lapis-m6-fixture==1.0\n", encoding="utf-8")
    run(*pip1, "install", *offline, "-r", str(reqs))
    check("1.0" in run(py1, "-c", "import lapis_m6_fixture; print(lapis_m6_fixture.__version__)").stdout,
          "install explicitly selected local requirements file")
    # An in-tree PEP 660 backend needs no setuptools, wheel package or index.
    # Exercise the IDE runner itself, including the working directory and flags.
    core = Path(__file__).resolve().parents[2] / "third_party/out/Core/CoreTests.exe"
    (project / "pyproject.toml").write_text(
        '[build-system]\nrequires = []\nbuild-backend = "backend"\nbackend-path = ["."]\n',
        encoding="utf-8")
    artifact = wheel(project, "lapis-m6-editable", "1.0", editable_root=project)
    (project / "backend.py").write_text(
        "import shutil\n"
        "def build_editable(wheel_directory, config_settings=None, metadata_directory=None):\n"
        f"    shutil.copy({artifact.name!r}, wheel_directory)\n"
        f"    return {artifact.name!r}\n", encoding="utf-8")
    marker = project / "lapis_editable_marker.py"
    marker.write_text("value = 41\n", encoding="utf-8")
    editable = project / "requirements ü.txt"
    editable.write_text("-e .\n", encoding="utf-8")
    offline_env = dict(os.environ, PIP_NO_INDEX="1", PIP_CONFIG_FILE=os.devnull, PIP_NO_CACHE_DIR="1")
    run(core, "--requirements-fixture", py1, editable, env=offline_env, cwd=neutral)
    marker.write_text("value = 123\n", encoding="utf-8")
    check(run(py1, "-I", "-c", "import lapis_editable_marker as m; print(m.value)",
              cwd=neutral).stdout.strip() == "123",
          "runner resolves -e . at the requirements file and ignores local pip.py")
    (project / "pip").mkdir()
    (project / "pip/__init__.py").write_text("raise RuntimeError('local pip package')\n", encoding="utf-8")
    libs = project / "libs"
    libs.mkdir()
    local = wheel(libs, "lapis-m6-relative", "1.0")
    editable.write_text(f"./libs/{local.name}\n", encoding="utf-8")
    run(core, "--requirements-fixture", py2, editable, env=offline_env, cwd=neutral)
    check("lapis-m6-relative" in run(*pip2, "list", "--format=json").stdout and
          "lapis-m6-relative" not in run(*pip1, "list", "--format=json").stdout,
          "relative wheel uses the selected venv and ignores a project pip package")
    run(*pip1, "check")
    run(*pip1, "install", "--no-deps", *offline, "lapis-m6-broken==1.0")
    health = run(*pip1, "check", ok=False)
    check("lapis-m6-absent" in health.stdout, "dependency health reports missing requirement")
    run(*pip1, "uninstall", "-y", "lapis-m6-broken")

    failed = run(*pip1, "install", "--no-index", "lapis-m6-does-not-exist", ok=False)
    check(failed.returncode != 0 and "lapis-m6-fixture" not in run(*pip2, "list", "--format=json").stdout,
          "failed install cannot modify other selected environment")
    check("https://" not in run(*pip1, "list", "--format=json").stdout,
          "package listing is local and does not require an index")

print(f"{checks} live Python package checks passed")
