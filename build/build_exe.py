#!/usr/bin/env python3
"""Python非同梱の単一ファイル PoB-JP.exe をビルドする。

Python/Pillowはビルド時のみ使う。生成済みのフォントアトラスと
ゲーム辞書を個別の.NETリソースとして埋め込み、利用者PCでは
C#インストーラだけが動作する。
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
OUT_NAME = "PoB-JP.exe"

ASSET_DIR = HERE / "generated_assets"
ASSET_BUILD_DIR = HERE / ".asset-build"
PYTHON_VERSION = "3.12.10"
PYTHON_URL = (
    f"https://www.python.org/ftp/python/{PYTHON_VERSION}/"
    f"python-{PYTHON_VERSION}-embed-amd64.zip"
)
PYTHON_SHA256 = "4acbed6dd1c744b0376e3b1cf57ce906f9dc9e95e68824584c8099a63025a3c3"
PILLOW_URL = (
    "https://files.pythonhosted.org/packages/08/5c/"
    "2104299949b9d504baf3f4d35f73dbd14ef31bbd1ddc2c1b66a5b7dfda44/"
    "pillow-11.1.0-cp312-cp312-win_amd64.whl"
)
PILLOW_SHA256 = "a697cd8ba0383bba3d2d3ada02b34ed268cb548b369943cd349007730c92bddf"

STATIC_PAYLOAD = [
    ROOT / "installer" / "patch_manifest.json",
    ROOT / "src" / "runtime" / "JPHook.lua",
    ROOT / "src" / "runtime" / "JPHookDict.lua",
    ROOT / "src" / "runtime" / "JPHookUnicode.lua",
    ROOT / "src" / "runtime" / "JPHookFont.lua",
    ROOT / "src" / "runtime" / "JPHookDraw.lua",
    ROOT / "src" / "runtime" / "JPHookUI.lua",
    ROOT / "src" / "runtime" / "JPHookDiagnostics.lua",
    ROOT / "src" / "runtime" / "JPTranslate.lua",
    ROOT / "src" / "runtime" / "JPReverse.lua",
    ROOT / "src" / "dictionaries" / "JPDict.lua",
    ROOT / "src" / "dictionaries" / "JPWords.lua",
    ROOT / "licenses" / "THIRD-PARTY-NOTICES.txt",
]

GENERATED_NAMES = [
    "JPGameDict.lua",
    "JPGlyphs.lua",
    "charset.txt",
    "JPFont.png",
    "JPFont_12.png",
    "JPFont_14.png",
    "JPFont_16.png",
    "JPFont_18.png",
    "JPFont_20.png",
    "JPFont_22.png",
    "JPFont_24.png",
]


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_verified(url: str, destination: Path, expected_sha256: str) -> None:
    if not url.lower().startswith("https://"):
        raise SystemExit(f"HTTPS以外の取得元は拒否しました: {url}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.is_file() and sha256_file(destination) == expected_sha256:
        return
    request = urllib.request.Request(url, headers={"User-Agent": "PoB-JP-release-builder"})
    fd, tmp_name = tempfile.mkstemp(prefix=destination.name + ".", suffix=".download",
                                    dir=str(destination.parent))
    os.close(fd)
    tmp = Path(tmp_name)
    try:
        print(f"ダウンロード: {url}")
        with urllib.request.urlopen(request, timeout=180) as response, tmp.open("wb") as out:
            shutil.copyfileobj(response, out)
        actual = sha256_file(tmp)
        if actual != expected_sha256:
            raise SystemExit(
                f"SHA-256検証失敗: {destination.name} "
                f"期待={expected_sha256} 実際={actual}")
        os.replace(tmp, destination)
    finally:
        tmp.unlink(missing_ok=True)


def ensure_asset_python() -> Path:
    """ピン留めしたPython/Pillowをビルドキャッシュへ準備する。"""
    if os.name != "nt":
        check = subprocess.run([sys.executable, "-c", "import PIL"], capture_output=True)
        if check.returncode != 0:
            raise SystemExit("Windows以外でのビルドにはPillowが必要です")
        return Path(sys.executable)

    downloads = ASSET_BUILD_DIR / "downloads"
    runtime = ASSET_BUILD_DIR / "python"
    python_exe = runtime / "python.exe"
    if python_exe.is_file():
        check = subprocess.run([str(python_exe), "-c", "import PIL"], capture_output=True)
        if check.returncode == 0:
            return python_exe

    py_zip = downloads / f"python-{PYTHON_VERSION}-embed-amd64.zip"
    pillow_wheel = downloads / "pillow-11.1.0-cp312-cp312-win_amd64.whl"
    download_verified(PYTHON_URL, py_zip, PYTHON_SHA256)
    download_verified(PILLOW_URL, pillow_wheel, PILLOW_SHA256)

    runtime_resolved = runtime.resolve()
    build_resolved = ASSET_BUILD_DIR.resolve()
    if runtime_resolved != build_resolved and build_resolved not in runtime_resolved.parents:
        raise SystemExit(f"不正なビルドキャッシュ先です: {runtime_resolved}")
    if runtime.exists():
        shutil.rmtree(runtime)
    runtime.mkdir(parents=True)
    with zipfile.ZipFile(py_zip) as archive:
        archive.extractall(runtime)

    site_packages = runtime / "Lib" / "site-packages"
    site_packages.mkdir(parents=True)
    with zipfile.ZipFile(pillow_wheel) as archive:
        archive.extractall(site_packages)

    pth_files = list(runtime.glob("python3*._pth"))
    if not pth_files:
        raise SystemExit("Python embeddable package の ._pth が見つかりません")
    pth = pth_files[0]
    lines = pth.read_text(encoding="utf-8").splitlines()
    if r"Lib\site-packages" not in lines:
        lines.append(r"Lib\site-packages")
    lines = ["import site" if line.strip() == "#import site" else line for line in lines]
    pth.write_text("\n".join(lines) + "\n", encoding="utf-8")

    check = subprocess.run([str(python_exe), "-c", "import PIL"], capture_output=True)
    if check.returncode != 0:
        raise SystemExit("Pillow付きビルド用Pythonの準備に失敗しました")
    return python_exe


def assets_ready() -> bool:
    return all((ASSET_DIR / name).is_file() and (ASSET_DIR / name).stat().st_size > 0
               for name in GENERATED_NAMES)


def prepare_assets() -> list[Path]:
    force = os.environ.get("POBJP_REBUILD_ASSETS", "").lower() in ("1", "true", "yes")
    if assets_ready() and not force:
        print("生成済みリリースアセットを再利用します")
    else:
        asset_python = ensure_asset_python()
        cmd = [
            str(asset_python),
            str(ROOT / "tools" / "build_release_assets.py"),
            "--out", str(ASSET_DIR),
            "--cache", str(ASSET_BUILD_DIR / "cache"),
        ]
        if force:
            cmd.append("--force")
        result = subprocess.run(cmd, cwd=str(ROOT))
        if result.returncode != 0:
            raise SystemExit("リリースアセットの生成に失敗しました")
    if not assets_ready():
        raise SystemExit("リリースアセットが不足しています")
    return [ASSET_DIR / name for name in GENERATED_NAMES]


def find_compiler() -> str:
    for name in ("csc", "mcs"):
        found = shutil.which(name)
        if found:
            return found
    for root in (r"C:\Windows\Microsoft.NET\Framework64",
                 r"C:\Windows\Microsoft.NET\Framework"):
        base = Path(root)
        if base.is_dir():
            for version in sorted(base.glob("v4*"), reverse=True):
                compiler = version / "csc.exe"
                if compiler.is_file():
                    return str(compiler)
    raise SystemExit("C#コンパイラ(csc/mcs)が見つかりません")


def find_signtool():
    configured = os.environ.get("POBJP_SIGNTOOL")
    if configured:
        path = Path(configured)
        if path.is_file():
            return str(path)
        raise SystemExit(f"POBJP_SIGNTOOL が見つかりません: {path}")
    on_path = shutil.which("signtool")
    if on_path:
        return on_path
    kits = (Path(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")) /
            "Windows Kits" / "10" / "bin")
    if kits.is_dir():
        candidates = sorted(kits.glob("*/x64/signtool.exe"), reverse=True)
        if candidates:
            return str(candidates[0])
    return None


def sign_exe(exe: Path) -> bool:
    thumbprint = "".join(os.environ.get("POBJP_SIGN_CERT_SHA1", "").split())
    required = os.environ.get("POBJP_REQUIRE_SIGNING", "").lower() in ("1", "true", "yes")
    if not thumbprint:
        if required:
            raise SystemExit("署名必須ビルドで POBJP_SIGN_CERT_SHA1 が未設定です")
        print("警告: Authenticode未署名のEXEを生成します。")
        return False
    signtool = find_signtool()
    if not signtool:
        raise SystemExit("signtool.exe が見つかりません")
    timestamp = os.environ.get("POBJP_TIMESTAMP_URL", "http://timestamp.digicert.com")
    result = subprocess.run([
        signtool, "sign", "/sha1", thumbprint, "/fd", "SHA256",
        "/tr", timestamp, "/td", "SHA256", str(exe),
    ], capture_output=True, text=True)
    if result.returncode != 0:
        print(result.stdout + result.stderr)
        raise SystemExit("Authenticode署名に失敗しました")
    verify = subprocess.run([signtool, "verify", "/pa", str(exe)], capture_output=True)
    if verify.returncode != 0:
        raise SystemExit("Authenticode署名の検証に失敗しました")
    print("Authenticode署名: 検証済み")
    return True


def main() -> None:
    required = os.environ.get("POBJP_REQUIRE_SIGNING", "").lower() in ("1", "true", "yes")
    if required and not os.environ.get("POBJP_SIGN_CERT_SHA1", "").strip():
        raise SystemExit("署名必須ビルドで POBJP_SIGN_CERT_SHA1 が未設定です")

    payload = STATIC_PAYLOAD + prepare_assets()
    missing = [str(path) for path in payload if not path.is_file()]
    if missing:
        raise SystemExit("埋め込み対象が見つかりません: " + ", ".join(missing))
    names = [path.name for path in payload]
    duplicates = sorted({name for name in names if names.count(name) > 1})
    if duplicates:
        raise SystemExit("埋め込みファイル名が重複しています: " + ", ".join(duplicates))

    payload_list = HERE / "payload_files.txt"
    payload_list.write_text("\n".join(names) + "\n", encoding="utf-8")
    try:
        compiler = find_compiler()
        is_csc = Path(compiler).stem.lower() == "csc"
        cmd = [
            compiler,
            "-target:winexe",
            "-r:System.Windows.Forms.dll",
            "-r:System.Drawing.dll",
            "-r:System.Web.Extensions.dll",
            f"-resource:{payload_list},payload.files",
            f"-out:{ROOT / OUT_NAME}",
            str(HERE / "launcher.cs"),
        ]
        for path in payload:
            cmd.insert(-2, f"-resource:{path},payload.{path.name}")
        icon = HERE / "setup_icon.ico"
        if icon.is_file():
            cmd.insert(2, f"-win32icon:{icon}")
        manifest = HERE / "app.manifest"
        if manifest.is_file() and is_csc:
            cmd.insert(2, f"-win32manifest:{manifest}")

        result = subprocess.run(cmd, cwd=str(HERE), capture_output=True, text=True)
        if result.returncode != 0:
            print(result.stdout + result.stderr)
            raise SystemExit("ビルドに失敗しました")
    finally:
        payload_list.unlink(missing_ok=True)

    exe = ROOT / OUT_NAME
    sign_exe(exe)
    print(f"PoB-JP.exe: {exe.stat().st_size:,} bytes")
    print(f"SHA-256: {sha256_file(exe)}")
    print(f"埋め込み: {len(payload)} ファイル (Python/Pillow/PowerShellなし)")


if __name__ == "__main__":
    main()
