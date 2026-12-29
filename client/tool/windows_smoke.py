"""Launch only owned Release QA profiles. Messages and PrintWindow target the
specific test child HWND. No real profile, global key input or clipboard."""
from __future__ import annotations

import contextlib
import ctypes
import ctypes.wintypes as wt
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import time
import uuid

from PIL import Image
import win32api
import win32con as c
import win32gui as gui
import win32process as wp
import win32ui

CLIENT = Path(__file__).resolve().parents[1]
WORK = CLIENT / "build/release"
TEMP = WORK / "tmp"
PROFILES = TEMP / "PrismNext-QA"
OUT = CLIENT / "verification/phase6"
EXE = CLIENT / "build/windows/x64/runner/Release/prism_client.exe"
ENV = {**os.environ, "TEMP": str(TEMP), "TMP": str(TEMP), "PYTHONUTF8": "1"}
for folder in (TEMP, PROFILES, OUT):
    folder.mkdir(exist_ok=True, parents=True)
u = ctypes.windll.user32
k = ctypes.windll.kernel32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
u.GetPropW.argtypes = [wt.HWND, wt.LPCWSTR]
u.GetPropW.restype = wt.HANDLE
now = time.perf_counter
sleep = time.sleep
leaks = []


def identifier():
    return 'phase6-' + uuid.uuid4().hex


def window_for(pid, corner=False):
    found = []
    def visit(h, _):
        if wp.GetWindowThreadProcessId(h)[1] != pid:
            return True
        name = gui.GetClassName(h)
        if name.startswith('Prism.Corner.') if corner else name == 'FLUTTER_RUNNER_WIN32_WINDOW':
            found.append(h)
        return True
    gui.EnumWindows(visit, None)
    return found[0] if found else None


def child_of(h):
    children = []
    gui.EnumChildWindows(h, lambda x, _: children.append(x) or True, None)
    return next(x for x in children if 'FLUTTER' in gui.GetClassName(x).upper())


def wait_for(fn, seconds=8, tick=.005):
    deadline = now() + seconds
    while now() < deadline:
        answer = fn()
        if answer:
            return answer
        sleep(tick)
    raise TimeoutError(getattr(fn, '__name__', 'condition'))


def screenshot(h, path):
    """PrintWindow captures only the owned test HWND, at physical resolution."""
    left, top, right, bottom = gui.GetWindowRect(h)
    w, height = right - left, bottom - top
    raw = gui.GetWindowDC(h)
    target = win32ui.CreateDCFromHandle(raw)
    dc = target.CreateCompatibleDC()
    bmp = win32ui.CreateBitmap()
    bmp.CreateCompatibleBitmap(target, w, height)
    old = dc.SelectObject(bmp)
    try:
        assert u.PrintWindow(h, dc.GetSafeHdc(), 2)
        im = Image.frombuffer('RGB', (w, height), bmp.GetBitmapBits(True), 'raw', 'BGRX', 0, 1)
        assert max(hi-lo for lo,hi in im.getextrema()) > 40
        im.save(path)
    finally:
        dc.SelectObject(old)
        gui.DeleteObject(bmp.GetHandle())
        dc.DeleteDC()
        target.DeleteDC()
        gui.ReleaseDC(h, raw)
    return (w, height)


class Memory(ctypes.Structure):
    _fields_ = [('size', wt.DWORD), ('faults', wt.DWORD)] + [
        (name, ctypes.c_size_t) for name in
        'peak rss pp p np n pagefile pagefilePeak private privateWorking shared'.split()]


class Entry(ctypes.Structure):
    _fields_ = [('dwSize',wt.DWORD),('cntUsage',wt.DWORD),('pid',wt.DWORD),
                ('heap',ctypes.c_size_t),('module',wt.DWORD),('threads',wt.DWORD),
                ('parent',wt.DWORD),('basePri',wt.LONG),('flags',wt.DWORD),('exe',wt.WCHAR*260)]


def children(pid):
    k.CreateToolhelp32Snapshot.restype = wt.HANDLE
    snap = k.CreateToolhelp32Snapshot(2,0)
    out = []
    def creation_time(pid):
        opened = win32api.OpenProcess(0x1000, False, pid)
        try:
            return wp.GetProcessTimes(opened)['CreationTime']
        finally:
            opened.Close()
    parent_start = creation_time(pid)
    try:
        entry = Entry()
        entry.dwSize = ctypes.sizeof(entry)
        more = k.Process32FirstW(wt.HANDLE(snap),ctypes.byref(entry))
        while more:
            if entry.parent == pid:
                # Toolhelp's parent PID can refer to a much older, exited
                # process whose identifier the kernel has already recycled.
                try:
                    if creation_time(entry.pid) >= parent_start:
                        out.append(entry.exe)
                except win32api.error as error:
                    if error.winerror not in (87, 1168):
                        raise
            more = k.Process32NextW(wt.HANDLE(snap),ctypes.byref(entry))
    finally:
        k.CloseHandle(wt.HANDLE(snap))
    return out


def memory(pid):
    h = win32api.OpenProcess(0x410, False, pid)
    try:
        counters = Memory()
        counters.size = ctypes.sizeof(counters)
        assert ctypes.windll.psapi.GetProcessMemoryInfo(wt.HANDLE(int(h)), ctypes.byref(counters), counters.size)
        modules = [Path(wp.GetModuleFileNameEx(h,x)).name.lower() for x in wp.EnumProcessModules(h)]
        assert not any(('webview2' in n or n.startswith('chrome') or n == 'node.exe') for n in modules)
        return dict(rss_KiB=counters.rss//1024, private_working_KiB=counters.privateWorking//1024,
                    private_bytes_KiB=counters.private//1024, children=children(pid),
                    flutter='flutter_windows.dll' in modules, sqlcipher='sqlcipher.dll' in modules)
    finally:
        h.Close()


def check_log(data):
    lower = data.lower()
    markers = ["这一句由我补上".encode(),b'authorization=', b'api_secret', b'api_key', b'iat-api.xfyun', b'pcm', b'manual draft',b'privatecanary',b'draftrecovery_',b'prompt-canary',b'bearer ',b'device_token',
               b'prism ui error',b'exception',b'overflowed by',b'authentication-key',
               '河边的蓝色长椅'.encode(), '沿河走了两站路'.encode()]
    if any(m in lower for m in markers):
        leaks.append(len(data))
        raise AssertionError('unexpected console data, redacted')
    return len(data)


class App:
    def __init__(self, profile, *args, exe=None, passive=True, previous=None):
        assert re.fullmatch(r'phase6-[a-z0-9]{1,48}', profile)
        self.name = profile
        self.root = PROFILES / profile
        reopening = previous is not None and previous.root == self.root and previous.p.returncode == 0
        if self.root.exists() != reopening or self.root.resolve() != self.root.absolute():
            raise RuntimeError('A new isolated profile is required')
        self.corner = '--corner' in args
        startup = None
        if passive:
            startup = subprocess.STARTUPINFO()
            startup.dwFlags = subprocess.STARTF_USESHOWWINDOW
            startup.wShowWindow = c.SW_SHOWNOACTIVATE
        self.start = now()
        self.p = subprocess.Popen([str(exe or EXE), '--qa', profile, '--benchmark', *map(str,args)],
                                  cwd=CLIENT, env=ENV, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  startupinfo=startup)
        self.h = None
        try:
            def ready():
                assert self.p.poll() is None, 'process exited before interactive'
                if not self.h:
                    self.h = window_for(self.p.pid,self.corner)
                return self.h and gui.IsWindowVisible(self.h) and (self.corner or u.GetPropW(self.h,'Prism.Interactive'))
            wait_for(ready, 16, .001)
            self.ms = round((now()-self.start)*1000,2)
            self.view = self.h if self.corner else child_of(self.h)
            self.dpi = u.GetDpiForWindow(self.h)
            self.scale = self.dpi / 96
        except Exception:
            self.abort()
            self.cleanup()
            raise

    def assert_owner(self):
        assert self.p.poll() is None and wp.GetWindowThreadProcessId(self.h)[1] == self.p.pid

    def close(self):
        if self.p.poll() is not None:
            return None
        self.assert_owner()
        start = now()
        gui.PostMessage(self.h,c.WM_CLOSE,0,0)
        self.p.wait(timeout=8)
        elapsed = round((now()-start)*1000,2)
        assert self.p.returncode == 0
        self.log_bytes = check_log(self.p.stdout.read())
        return elapsed

    def abort(self):
        if self.p.poll() is None:
            if self.h is not None and gui.IsWindow(self.h):
                with contextlib.suppress(Exception):
                    self.close()
            if self.p.poll() is None:
                self.p.kill()
                self.p.wait()

    def __enter__(self):
        return self

    def __exit__(self, ex, *_):
        try:
            if ex:
                self.abort()
            else:
                self.close()
        finally:
            if self.p.poll() is not None:
                self.cleanup()

    def cleanup(self):
        path = self.root.resolve()
        if path.exists():
            if (path.parent != PROFILES.resolve() or path.name != self.name or
                    path != self.root.absolute() or not re.fullmatch(r'phase6-[a-f0-9]{32}',path.name)):
                raise RuntimeError('Refusing to remove an unowned profile')
            refs = subprocess.run(['rg','-q','--hidden','--no-ignore','-F', self.name,
                                   '../server/core','../server/bot','../server/deploy','../server/tests','lib','tool','test',
                                   'android/app/src','windows/runner'], cwd=CLIENT)
            if refs.returncode != 1:
                raise RuntimeError('Profile reference check failed')
            size = sum(p.stat().st_size for p in path.rglob('*') if p.is_file())
            shutil.rmtree(path)
            with (OUT/'qa-cleanup.jsonl').open('a',encoding='utf8') as log:
                log.write(json.dumps(dict(path=path.relative_to(CLIENT).as_posix(),bytes=size,
                                          reason='isolated Release QA', removed=not path.exists()))+'\n')

    def snap(self, name):
        self.assert_owner()
        return screenshot(self.h, OUT / (name+'.png'))

    def click(self,x,y,hold=.025):
        self.assert_owner()
        pt = win32api.MAKELONG(round(x*self.scale),round(y*self.scale))
        for msg,flags in ((c.WM_MOUSEMOVE,0),(c.WM_LBUTTONDOWN,c.MK_LBUTTON),(c.WM_LBUTTONUP,0)):
            gui.PostMessage(self.view,msg,flags,pt)
            sleep(hold)

    def chars(self, text):
        self.assert_owner()
        for ch in text:
            gui.PostMessage(self.view,c.WM_CHAR,ord(ch),1)



def point_at_closed_loopback(app, port):
    """Pair only the just-created disposable vault to a reserved, non-listening local port."""
    import win32crypt
    root = app.root.resolve()
    if (root.parent != PROFILES.resolve() or root != app.root.absolute() or
            not re.fullmatch(r'phase6-[a-f0-9]{32}', root.name) or app.p.returncode != 0):
        raise RuntimeError('Expected a closed, owned QA profile')
    db_file, envelope = root/'prism_v2.sqlite', root/'vault.dpapi'
    for path in (db_file, envelope):
        if not path.is_file() or path.resolve() != path.absolute():
            raise RuntimeError('Expected the isolated vault')
    lib = ctypes.CDLL(str(EXE.parent/'sqlcipher.dll'))
    ptr = ctypes.c_void_p
    lib.sqlite3_open.argtypes = [ctypes.c_char_p, ctypes.POINTER(ptr)]
    lib.sqlite3_key.argtypes = [ptr, ptr, ctypes.c_int]
    lib.sqlite3_exec.argtypes = [ptr, ctypes.c_char_p, ptr, ptr, ptr]
    lib.sqlite3_close.argtypes = [ptr]
    key = win32crypt.CryptUnprotectData(envelope.read_bytes(), b'prism.next.local.v2', None, None, 1)[1]
    raw = ctypes.create_string_buffer(("x'" + key.hex() + "'").encode())
    del key
    db = ptr()
    try:
        assert lib.sqlite3_open(str(db_file).encode(), ctypes.byref(db)) == 0
        assert lib.sqlite3_key(db, raw, 67) == 0
        entries = {"server_url": "https://127.0.0.1:" + str(port), "device_token": uuid.uuid4().hex}
        for name, value in entries.items():
            stmt = "INSERT INTO sync_meta(k,v) VALUES('%s','%s')" % (name,json.dumps(value))
            assert lib.sqlite3_exec(db, stmt.encode(), None, None, None) == 0
    finally:
        ctypes.memset(raw, 0, len(raw))
        lib.sqlite3_close(db)


def smoke():
    # Coordinates are logical pixels in the runner's new, default 1220x800
    # profile. A mismatched size fails safely before dispatching any messages.
    with App(identifier(), '--voice') as app:
        sleep(1.1)
        width, height = (round(n/app.scale) for n in app.snap('voice-unconfigured'))
        assert (width, height) == (1220, 800)
        assert (app.root/'prism_v2.sqlite').is_file() and (app.root/'vault.dpapi').is_file()
        info = memory(app.p.pid)
        assert info['flutter'] and info['sqlcipher'] and not info['children']
        app.click(width/2-145, height-144)
        app.chars('这一句由我补上。')
        sleep(.52)
        app.snap('voice-manual')
        app.click(width/2+176, height-203)
        sleep(.76)
        app.snap('voice-settings')
        app.click(885, 177)
        sleep(.42)
        app.snap('voice-settings-form')
        # A second launch must activate the same profile and recover the draft.
        signal = subprocess.run([str(EXE),'--qa',app.name,'--voice'],env=ENV,cwd=CLIENT,
                                timeout=10, capture_output=True)
        assert signal.returncode == 0 and not check_log(signal.stdout+signal.stderr)
        sleep(.8)
        app.snap('voice-reopened')
    assert not app.root.exists() and not leaks and app.log_bytes == 0
    with App(identifier(), '--capture') as manual:
        sleep(.95)
        manual.snap('capture-edit')
        manual.close()
        with socket.socket() as unused:
            unused.bind(('127.0.0.1', 0))
            point_at_closed_loopback(manual,unused.getsockname()[1])
            with App(manual.name,'--voice',previous=manual) as offline:
                sleep(3.8)
                offline.snap('voice-offline')
                offline.click(width/2-110,height-139)
                offline.chars('这一句由我补上。')
                sleep(.52)
                offline.snap('voice-offline-edit')
        assert not offline.log_bytes and offline.p.returncode == 0
    assert not manual.root.exists() and not leaks and manual.log_bytes == 0
    report = dict(voice_exit=app.p.returncode, second_instance_exit=signal.returncode,
                  capture_exit=manual.p.returncode, offline_exit=offline.p.returncode, dpi=app.dpi, interactive_ms=app.ms,
                  log_bytes=app.log_bytes + manual.log_bytes, leaks=len(leaks),
                  profiles_removed=2, modules=info)
    (OUT/'windows-smoke.json').write_text(json.dumps(report,indent=2)+'\n', encoding='utf8')
    print(json.dumps(report))


if __name__=='__main__':
    smoke()
