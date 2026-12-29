"""Verify the locked native assets and the actual debug packages, offline by default."""
import argparse
import ctypes
import hashlib
import json
import pathlib
import re
import struct
import subprocess
import urllib.parse
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
FILES = {
    "sqlcipher.x64.windows.dll": "windows-x64",
    "libsqlcipher.arm.android.so": "armeabi-v7a",
    "libsqlcipher.arm64.android.so": "arm64-v8a",
    "libsqlcipher.x64.android.so": "x86_64",
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def verify_windows(dll):
    """Run the packaged DLL directly, independent of the Dart test VM."""
    lib = ctypes.CDLL(str(dll))
    pointer = ctypes.c_void_p
    db = pointer()
    lib.sqlite3_open.argtypes = [ctypes.c_char_p, ctypes.POINTER(pointer)]
    lib.sqlite3_libversion.restype = ctypes.c_char_p
    lib.sqlite3_close.argtypes = [pointer]
    lib.sqlite3_exec.argtypes = [pointer, ctypes.c_char_p, pointer, pointer, pointer]
    lib.sqlite3_key.argtypes = [pointer, pointer, ctypes.c_int]
    strings = ctypes.POINTER(ctypes.c_char_p)
    result = []

    @ctypes.CFUNCTYPE(ctypes.c_int, pointer, ctypes.c_int, strings, strings)
    def collect(_, count, values, names):
        result.extend(values[i].decode("utf-8") for i in range(count) if values[i])
        return 0

    assert lib.sqlite3_open(b":memory:", ctypes.byref(db)) == 0
    try:
        import secrets
        key = ctypes.create_string_buffer(secrets.token_bytes(32))
        try:
            assert lib.sqlite3_key(db, key, 32) == 0
        finally:
            ctypes.memset(key, 0, ctypes.sizeof(key))
        sql = (b"CREATE VIRTUAL TABLE test USING fts5(body, tokenize='trigram');"
               b"PRAGMA cipher_version; PRAGMA cipher_provider_version; PRAGMA cipher_settings;")
        assert lib.sqlite3_exec(db, sql, collect, None, None) == 0
        assert any("HMAC_SHA512" in row for row in result)
        assert any(row.startswith("4.18.0") for row in result)
        print("Windows DLL SQLite", lib.sqlite3_libversion().decode("ascii"), "FTS5 trigram OK")
        for line in result:
            print(line)
    finally:
        lib.sqlite3_close(db)


def manifest():
    cfg = ROOT / ".dart_tool/package_config.json"
    packages = json.loads(cfg.read_text(encoding="utf-8"))["packages"]
    uri = next(p["rootUri"] for p in packages if p["name"] == "sqlite3")
    pkg = pathlib.Path(urllib.request.url2pathname(urllib.parse.urlsplit(
        urllib.parse.urljoin(cfg.as_uri(), uri)).path))
    hashes = (pkg / "lib/src/hook/asset_hashes.dart").read_text(encoding="utf-8")
    version = re.search(r"(?m)^version: (\S+)", (pkg / "pubspec.yaml").read_text(encoding="utf-8"))[1]
    return version, dict(re.findall(r"'([^']+)': '([0-9a-f]{64})'", hashes))


def code_sections(data):
    """Compare executable sections. A load segment can include the ELF header
    whose section count and offsets change when Gradle strips debug symbols.
    """
    assert data[:4] == b"\x7fELF" and data[5] == 1
    wide = data[4] == 2
    fmt = "<IIQQQQIIQQ" if wide else "<IIIIIIIIII"
    start = struct.unpack_from("<Q" if wide else "<I", data, 40 if wide else 32)[0]
    size, count = struct.unpack_from("<HH", data, 58 if wide else 46)
    for i in range(count):
        fields = struct.unpack_from(fmt, data, start + i * size)
        flags, off, length = fields[2], fields[4], fields[5]
        if fields[1] == 1 and flags & 4:
            yield fields[3], length, sha(data[off:off + length])


def main(prefetch):
    version, hashes = manifest()
    print("sqlite3", version)
    if not prefetch:
        for license_file in sorted((ROOT / "assets/native_licenses").glob("*.txt")):
            path = license_file.relative_to(ROOT).as_posix()
            win = ROOT / "build/windows/x64/runner/Debug/data/flutter_assets" / path
            with zipfile.ZipFile(ROOT / "build/app/outputs/flutter-apk/app-qa-debug.apk") as apk:
                assert apk.read("assets/flutter_assets/" + path) == win.read_bytes() == license_file.read_bytes()
            print("license", path, "OK")
    for source, abi in FILES.items():
        digest = hashes[source]
        base = "sqlcipher.dll" if abi == "windows-x64" else "libsqlcipher.so"
        cache = ROOT / ".dart_tool/hooks_runner/shared/sqlite3/build" / (
            "download-" + digest[:8]) / base
        if prefetch and (not cache.exists() or sha(cache.read_bytes()) != digest):
            cache.parent.mkdir(parents=True, exist_ok=True)
            tmp = cache.with_suffix(".download")
            url = f"https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-{version}/{source}"
            subprocess.run(["curl", "--fail", "-sSL", "--retry", "3", "--max-time", "120",
                            "--output", str(tmp), url], check=True)
            assert sha(tmp.read_bytes()) == digest, source
            tmp.replace(cache)
        native = cache.read_bytes()
        assert sha(native) == digest, source
        if prefetch:
            print(abi, digest)
            continue
        if abi == "windows-x64":
            bundle = ROOT / "build/windows/x64/runner/Debug"
            dll = list(bundle.rglob(base))
            assert len(dll) == 1, dll
            data = dll[0].read_bytes()
            assert sha(data) == digest
            assert not list(bundle.rglob("node.exe"))
            verify_windows(dll[0])
        else:
            with zipfile.ZipFile(ROOT / "build/app/outputs/flutter-apk/app-qa-debug.apk") as apk:
                data = apk.read(f"lib/{abi}/{base}")
                code = list(code_sections(native))
                assert code and code == list(code_sections(data)), abi
        assert b"sqlite3_key\0" in data and b"cipher_version" in data and b"trigram" in data, abi
        assert b"OpenSSL 3.6.3 " in data, abi
        print(abi, len(data), sha(data), "OK")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--prefetch", action="store_true",
                        help="Pre-warm the package hook from the same release with verified checksums")
    main(parser.parse_args().prefetch)
