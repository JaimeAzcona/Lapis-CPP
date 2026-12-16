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


def run(exe, *args, ok=True):
    p = subprocess.run([str(exe), *map(str, args)], text=True, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, encoding="utf-8", errors="replace")
    if ok and p.returncode:
        raise AssertionError(f"exit {p.returncode}: {p.stdout}")
    if not ok and not p.returncode:
        raise AssertionError(f"unexpected success: {p.stdout}")
    return p


def wheel(folder, name, version, requires=()):
    dist = name.replace('-', '_')
    info = f"{dist}-{version}.dist-info"
    files = {
        f"{dist}/__init__.py": f"__version__ = {version!r}\n".encode(),
        f"{info}/METADATA": (f"Metadata-Version: 2.1\nName: {name}\nVersion: {version}\n" +
                               "".join(f"Requires-Dist: {r}\n" for r in requires) + "\n").encode(),
        f"{info}/WHEEL": b"Wheel-Version: 1.0\nGenerator: lapis-offline-test\nRoot-Is-Purelib: true\nTag: py3-none-any\n\n",
    }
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
    run(*pip1, "list", "--format=json")
    listed = run(*pip1, "list", "--format=json").stdout
    check('"pip"' in listed, "list installed packages from explicit interpreter")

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
