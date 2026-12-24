#!/usr/bin/env python3
"""Recover usbmuxd after another USB client wins the reattach race.

macOS enumerates a reattached iPhone/iPad but usbmuxd tries to open the USB
device only once. If a transient USB scanner holds an exclusive client during
that instant, usbmuxd logs kIOReturnExclusiveAccess and never notices the
device again. This guard compares the IOUSB inventory with usbmuxd's list and
restarts only the system usbmuxd when a real Apple USB device stays missing.
"""

import argparse
import os
import plistlib
import re
import socket
import struct
import subprocess
import sys
import time


POLL_SECONDS = 2.0
MISSES_BEFORE_RESTART = 3
RESTART_COOLDOWN = 15.0
USB_PRESENT = re.compile(r'"UsbAppleDeviceUDID"\s*=\s*"([^"]+)"')


def log(message):
    stamp = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    print(f"{stamp} {message}", flush=True)


def physical_apple_udids():
    result = subprocess.run(
        ["/usr/sbin/ioreg", "-p", "IOUSB", "-l", "-w0"],
        check=False,
        capture_output=True,
        text=True,
        timeout=5,
    )
    if result.returncode != 0:
        raise RuntimeError(f"ioreg failed ({result.returncode}): {result.stderr.strip()}")
    return {
        match.group(1).replace("-", "").upper()
        for match in USB_PRESENT.finditer(result.stdout)
    }


def usbmux_udids():
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        sock.settimeout(2)
        sock.connect("/var/run/usbmuxd")
        payload = plistlib.dumps(
            {
                "MessageType": "ListDevices",
                "ProgName": "iSurface USB Mux Guard",
                "ClientVersionString": "1",
            },
            fmt=plistlib.FMT_XML,
        )
        sock.sendall(struct.pack("<IIII", 16 + len(payload), 1, 8, 1) + payload)

        header = b""
        while len(header) < 16:
            chunk = sock.recv(16 - len(header))
            if not chunk:
                raise RuntimeError("usbmuxd closed the socket")
            header += chunk
        total = struct.unpack("<I", header[:4])[0]
        if total < 16 or total > 1 << 20:
            raise RuntimeError(f"invalid usbmuxd reply length {total}")
        body = b""
        while len(body) < total - 16:
            chunk = sock.recv(total - 16 - len(body))
            if not chunk:
                raise RuntimeError("usbmuxd closed the reply early")
            body += chunk

        reply = plistlib.loads(body)
        return {
            str(entry.get("Properties", {}).get("SerialNumber", "")).replace("-", "").upper()
            for entry in reply.get("DeviceList", [])
            if entry.get("Properties", {}).get("ConnectionType") == "USB"
        }
    finally:
        sock.close()


def restart_usbmuxd():
    return subprocess.run(
        [
            "/usr/bin/sudo",
            "-n",
            "/usr/bin/killall",
            "usbmuxd",
        ],
        check=False,
        capture_output=True,
        text=True,
        timeout=10,
    )


def check_once():
    physical = physical_apple_udids()
    try:
        muxed = usbmux_udids()
        mux_error = None
    except Exception as error:  # socket closed/reset while usbmuxd is unhealthy
        muxed = set()
        mux_error = f"{type(error).__name__}: {error}"
    return physical, muxed, mux_error


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--once", action="store_true", help="print one inventory check and exit")
    parser.add_argument("--dry-run", action="store_true", help="never restart usbmuxd")
    args = parser.parse_args()

    if args.once:
        physical, muxed, error = check_once()
        print(f"physical={sorted(physical)}")
        print(f"usbmux={sorted(muxed)}")
        print(f"missing={sorted(physical - muxed)}")
        if error:
            print(f"usbmux_error={error}")
        return 0

    log("usbmux_guard started")
    misses = 0
    last_restart = 0.0
    last_missing = set()
    while True:
        try:
            physical, muxed, error = check_once()
            missing = physical - muxed
            if missing:
                misses += 1
                if missing != last_missing:
                    detail = f" ({error})" if error else ""
                    log(f"USB present but absent from usbmuxd: {', '.join(sorted(missing))}{detail}")
                last_missing = missing
                now = time.monotonic()
                if misses >= MISSES_BEFORE_RESTART and now - last_restart >= RESTART_COOLDOWN:
                    if args.dry_run:
                        log("dry-run: would restart usbmuxd")
                    else:
                        result = restart_usbmuxd()
                        if result.returncode == 0:
                            log("restarted usbmuxd after stale USB inventory")
                        else:
                            detail = (result.stderr or result.stdout).strip()
                            log(f"usbmuxd restart failed ({result.returncode}): {detail}")
                    last_restart = now
                    misses = 0
            else:
                if last_missing:
                    log(f"usbmuxd sees USB device again: {', '.join(sorted(last_missing))}")
                misses = 0
                last_missing = set()
        except Exception as error:
            log(f"check failed: {type(error).__name__}: {error}")
        time.sleep(POLL_SECONDS)


if __name__ == "__main__":
    sys.exit(main())
