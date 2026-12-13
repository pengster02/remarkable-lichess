#!/usr/bin/env python3
"""Smoke-test the tablet's backend binary, built for aarch64, under emulation.

The router test (backend/tests/appload_router.rs) drives the host's own build
over AppLoad's socket. This runs the same wire protocol against the binary
that ships, built for the Paper Pro Move's aarch64 target with the shipped
features (transport, production). On an x86_64 machine it runs under
qemu-user, with the aarch64 loader and libraries from the cross toolchain.

It checks what can go wrong only in the cross-built binary: that it links and
starts on the target's loader, makes its settings folder, answers AppLoad's
start message, writes settings and reads them back after a restart, opens a
local port and draws a sign-in QR code, logs through the production logger
without writing a token, and exits 0 when the frontend closes and 1 when
there is no socket.

It is not a substitute for a pass on the tablet itself: it does not run the
QML frontend, the e-ink screen, AppLoad, Wi-Fi or sleep.

Offline by default. With --online it also sends a made-up token to
lichess.org and expects a refusal, which exercises TLS and certificate roots
in the target build. The made-up token is random and is never a real account's.

Setup on Debian or Ubuntu x86_64:
  sudo apt-get install gcc-aarch64-linux-gnu libc6-dev-arm64-cross qemu-user-static
  rustup target add aarch64-unknown-linux-gnu

Usage:
  scripts/arm-smoke.py --build            # build, then test
  scripts/arm-smoke.py [--binary PATH]    # test an existing build
  scripts/arm-smoke.py --build --online   # also ask lichess.org
"""

import argparse
import json
import os
import platform
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = "aarch64-unknown-linux-gnu"
DEFAULT_BINARY = ROOT / "backend" / "target" / TARGET / "release" / "backend"
SYSROOT = Path("/usr/aarch64-linux-gnu")

# AppLoad's message types (see appload_router.rs). The header is two native
# u32s; aarch64 and x86_64 are both little-endian.
FRONTEND_TO_BACKEND = 1
BACKEND_TO_FRONTEND = 2
NEW_COORDINATOR = 0xFFFFFFFE


class Failure(Exception):
    pass


def check(condition, message):
    if not condition:
        raise Failure(message)


def build():
    linker = shutil.which("aarch64-linux-gnu-gcc")
    check(linker, "aarch64-linux-gnu-gcc is missing: install gcc-aarch64-linux-gnu")
    env = dict(os.environ)
    env.pop("CARGO_TARGET_DIR", None)
    env["CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER"] = linker
    env["CC_aarch64_unknown_linux_gnu"] = linker
    print("building the backend for", TARGET, flush=True)
    subprocess.run(
        ["cargo", "build", "--locked", "--release", "--target", TARGET,
         "--features", "transport,production", "--bin", "backend"],
        cwd=ROOT / "backend", env=env, check=True)


def launcher():
    """The command prefix that runs an aarch64 binary on this machine."""
    if platform.machine() in ("aarch64", "arm64"):
        return []
    for name in ("qemu-aarch64-static", "qemu-aarch64"):
        path = shutil.which(name)
        if path:
            check(SYSROOT.is_dir(), f"{SYSROOT} is missing: install libc6-dev-arm64-cross")
            return [path, "-L", str(SYSROOT)]
    raise Failure("no qemu-aarch64 found: install qemu-user-static")


def clean_environment(config):
    """This shell's environment without the app's own settings, such as a token-only sign-in."""
    environment = {k: v for k, v in os.environ.items() if not k.startswith(("REMARKABLE_LICHESS_", "RUST_LOG"))}
    environment["REMARKABLE_LICHESS_CONFIG_DIR"] = str(config)
    return environment


class Backend:
    """One backend process and the tablet's end of its socket."""

    def __init__(self, binary, config, work, env=None):
        self.path = work / f"s{secrets.token_hex(4)}"
        self.listener = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        self.listener.bind(str(self.path))
        self.listener.listen(1)
        self.listener.settimeout(0.5)
        self.stderr = open(work / "stderr.log", "ab")
        environment = clean_environment(config)
        environment.update(env or {})
        self.child = subprocess.Popen(launcher() + [str(binary), str(self.path)],
                                      env=environment, stdout=subprocess.DEVNULL,
                                      stderr=self.stderr)
        deadline = time.monotonic() + 60
        while True:
            try:
                self.sock, _ = self.listener.accept()
                break
            except socket.timeout:
                if self.child.poll() is not None:
                    raise Failure(f"the backend exited ({self.child.returncode}) before connecting")
                if time.monotonic() > deadline:
                    self.child.kill()
                    raise Failure("the backend never connected to its socket")
        self.replies = []

    def send_raw(self, msg_type, body=b""):
        self.sock.send(struct.pack("<II", msg_type, len(body)))
        # AppLoad reads a body record after every header, even an empty one.
        self.sock.send(body)

    def send(self, message):
        self.send_raw(FRONTEND_TO_BACKEND, json.dumps(message).encode())

    def wait_for(self, what, done, timeout=60):
        """Reads replies until done(reply) holds for one; returns that reply."""
        deadline = time.monotonic() + timeout
        while True:
            for reply in self.replies:
                if done(reply):
                    self.replies.remove(reply)
                    return reply
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                seen = [reply.get("type") for reply in self.replies]
                raise Failure(f"timed out waiting for {what}; unread replies: {seen}")
            check(self.child.poll() is None,
                  f"the backend exited ({self.child.returncode}) while waiting for {what}")
            self.sock.settimeout(min(remaining, 0.5))
            try:
                header = self.sock.recv(64)
            except socket.timeout:
                continue
            check(header, f"the backend closed its socket while waiting for {what}")
            check(len(header) == 8, f"a reply header is 8 bytes, not {len(header)}")
            msg_type, length = struct.unpack("<II", header)
            check(msg_type == BACKEND_TO_FRONTEND, f"unexpected reply type {msg_type:#x}")
            body = b""
            if length:
                self.sock.settimeout(10)
                body = self.sock.recv(1 << 20)
            check(len(body) == length, "a reply body matches its header's length")
            reply = json.loads(body)
            check(isinstance(reply.get("type"), str), f"a reply names its type: {reply}")
            self.replies.append(reply)

    def close(self, timeout=30):
        """Closes the tablet's end and returns the backend's exit status."""
        self.sock.shutdown(socket.SHUT_RDWR)
        self.sock.close()
        try:
            return self.child.wait(timeout)
        except subprocess.TimeoutExpired:
            self.child.kill()
            raise Failure("the backend kept running after the frontend closed")
        finally:
            self.listener.close()
            self.stderr.close()


def of_type(name, **fields):
    return lambda reply: reply["type"] == name and all(reply.get(k) == v for k, v in fields.items())


def run(binary, online):
    version = next(line.split('"')[1] for line in (ROOT / "backend" / "Cargo.toml").read_text().splitlines()
                   if line.startswith("version"))
    work = Path(tempfile.mkdtemp(prefix="arm-smoke-"))
    config = work / "not" / "yet" / "there"
    passed = []
    try:
        backend = Backend(binary, config, work, env={"RUST_LOG": "debug"})
        backend.send_raw(NEW_COORDINATOR)
        backend.wait_for("the signed-out start", of_type("AuthenticationRequired"))
        first = backend.wait_for("the saved settings", of_type("SettingsState"))
        check(config.is_dir(), "the backend makes its settings folder")
        dark = bool(first.get("dark_mode"))
        passed.append("starts signed out on the target's loader and makes its settings folder")

        backend.send({"type": "RequestAppInfo"})
        info = backend.wait_for("the app version", of_type("AppInfo"))
        check(info["version"] == version, f"AppInfo says {info['version']}, Cargo.toml {version}")
        passed.append(f"reports version {version}")

        backend.send({"type": "SaveSettings", "request_id": 7, "dark_mode": not dark})
        saved = backend.wait_for("the saved settings' echo", of_type("SettingsState", request_id=7))
        check(saved.get("dark_mode") is (not dark), f"the save took: {saved}")

        backend.send({"type": "StartLogin", "request_id": 1})
        login = backend.wait_for("the sign-in QR code", lambda reply: reply["type"] in ("LoginChallenge", "LoginFailed")
                                 and reply.get("request_id") == 1)
        if login["type"] == "LoginChallenge":
            check(login["authorize_url"].startswith("https://lichess.org/oauth"), f"authorize URL: {login['authorize_url']}")
            check(login["qr_size"] >= 21 and len(login["qr_rows"]) == login["qr_size"], "a whole QR matrix")
            passed.append(f"opens a local port and draws a {login['qr_size']}x{login['qr_size']} sign-in QR code")
        else:
            check("Wi-Fi" in login["reason"], f"sign-in failed: {login['reason']}")
            print("note: this machine has no LAN address, so the QR sign-in start was not checked")
        backend.send({"type": "CancelLogin", "request_id": 1})

        fake = None
        if online:
            fake = "lip_" + secrets.token_urlsafe(18)
            backend.send({"type": "SaveToken", "token": fake, "request_id": 2})
            refusal = backend.wait_for(
                "lichess.org's refusal of a made-up token",
                lambda reply: reply["type"] in ("LoginFailed", "TokenInvalid", "TokenVerified"), timeout=90)
            check(refusal["type"] != "TokenVerified", "a made-up token was accepted")
            reason = refusal.get("reason", "")
            # Only Lichess's own answer shows that TLS worked: a failed connection
            # is a LoginFailed too ("Could not verify your sign-in...").
            answered = "rejected" in reason or refusal.get("retry_after_ms") is not None
            check(answered, f"lichess.org did not answer the sign-in: {reason!r}")
            passed.append(f"asks lichess.org over TLS and is refused: {reason!r}")

        status = backend.close()
        check(status == 0, f"the backend exits 0 when the frontend closes, not {status}")
        passed.append("exits 0 when the frontend closes")

        again = Backend(binary, config, work)
        again.send_raw(NEW_COORDINATOR)
        again.wait_for("the signed-out restart", of_type("AuthenticationRequired"))
        restored = again.wait_for("the settings after a restart", of_type("SettingsState"))
        check(restored.get("dark_mode") is (not dark), f"the saved setting survives a restart: {restored}")
        status = again.close()
        check(status == 0, f"the restarted backend exits 0, not {status}")
        passed.append("writes its settings and reads them back after a restart")

        log = (work / "stderr.log").read_text(errors="replace")
        check("frontend message" in log, "the production logger writes at RUST_LOG=debug")
        check(fake is None or fake not in log, "the log holds the token")
        passed.append("logs through the production logger" + (" without the token" if fake else ""))

        missing = subprocess.run(launcher() + [str(binary), str(work / "no-socket")],
                                 env=clean_environment(config),
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
        check(missing.returncode == 1, f"without a socket the backend exits 1, not {missing.returncode}")
        passed.append("exits 1 without a socket")
    except Failure:
        log = work / "stderr.log"
        tail = log.read_text(errors="replace").splitlines()[-30:] if log.is_file() else []
        if tail:
            print("backend stderr, last lines:", *tail, sep="\n  ", file=sys.stderr)
        raise
    finally:
        for line in passed:
            print("ok:", line)
        shutil.rmtree(work, ignore_errors=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--binary", type=Path, default=DEFAULT_BINARY, help="the aarch64 backend to test")
    parser.add_argument("--build", action="store_true", help="build it first with the aarch64 cross linker")
    parser.add_argument("--online", action="store_true", help="also send a made-up token to lichess.org")
    args = parser.parse_args()
    try:
        if args.build:
            build()
        check(args.binary.is_file(), f"no backend at {args.binary}: pass --build or --binary")
        check(open(args.binary, "rb").read(20)[18:20] == b"\xb7\x00", f"{args.binary} is not an aarch64 binary")
        run(args.binary, args.online)
    except Failure as failure:
        print("FAIL:", failure, file=sys.stderr)
        return 1
    print("arm smoke passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
