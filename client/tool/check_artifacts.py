"""Verify the Windows and Android debug bundles against the local font assets."""

from hashlib import sha256
from json import loads
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
WINDOWS = ROOT / "build/windows/x64/runner/Debug"
ANDROID = ROOT / "build/app/outputs/flutter-apk/app-qa-debug.apk"


def check():
    # CMake incremental installs leave DLLs of removed plugins on disk.
    # Refuse stale builds without deleting anything from the developer's tree.
    legacy = {"window_manager_plugin.dll", "screen_retriever_windows_plugin.dll",
              "speech_to_text_windows_plugin.dll", "flutter_secure_storage_windows_plugin.dll",
              "dartjni.dll"}
    obsolete = legacy.intersection(p.name.lower() for p in WINDOWS.glob("*.dll"))
    if obsolete:
        raise ValueError("Obsolete debug libraries present: " + ", ".join(sorted(obsolete)))
    files = sorted((ROOT / "assets/fonts").glob("*.ttf"))
    licenses = sorted((ROOT / "assets/fonts/LICENSES").glob("*.txt"))
    if len(files) != 6 or len(licenses) != 3:
        raise ValueError("Six faces and three OFL files required")
    with ZipFile(ANDROID) as apk:
        def bundled(path):
            desktop = (WINDOWS / "data/flutter_assets" / path).read_bytes()
            mobile = apk.read("assets/flutter_assets/" + path)
            if desktop != mobile:
                raise ValueError(f"Platform mismatch for {path}")
            return mobile

        manifest = loads(bundled("FontManifest.json"))
        faces = [(family["family"], face["weight"], face.get("style", "normal"))
                 for family in manifest for face in family["fonts"]]
        expected = [("Gelasio", 400, "italic"),
                    ("Noto Serif SC", 500, "normal"), ("Noto Serif SC", 600, "normal"),
                    ("Noto Sans SC", 400, "normal"), ("Noto Sans SC", 500, "normal"),
                    ("Noto Sans SC", 600, "normal")]
        if sorted(faces) != sorted(expected):
            raise ValueError("Unexpected Flutter font manifest")
        paths = {face["asset"] for family in manifest for face in family["fonts"]}
        if paths != {f.relative_to(ROOT).as_posix() for f in files}:
            raise ValueError("Unexpected face asset paths")
        for file in files + licenses + [ROOT / "assets/icons/prism.svg"]:
            name = file.relative_to(ROOT).as_posix()
            data = bundled(name)
            if file.read_bytes() != data:
                raise ValueError(f"Asset differs from source: {name}")
            print(f"OK  {name}  {len(data)} bytes")
        for license_file in licenses:
            if license_file.read_bytes() != (ROOT.parent / "app/fonts" / license_file.name).read_bytes():
                raise ValueError(f"License differs from OFL original: {license_file.name}")
        print("Both Flutter manifests, six TTFs, three original OFLs and SVG verified.")
    for path in [WINDOWS / "prism_client.exe", ANDROID]:
        with path.open("rb") as binary:
            digest = sha256()
            while chunk := binary.read(1024 * 1024):
                digest.update(chunk)
        print(f"{digest.hexdigest()}  {path.relative_to(ROOT).as_posix()}")


if __name__ == "__main__":
    check()
