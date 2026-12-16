#!/usr/bin/env python3
"""First boot of the OPNsense VM: answer the config importer on the serial console.

    bootstrap_console.py VMID DEVICE EXPECT LOG

Starts the VM, presses a key at "Press any key to start the configuration importer",
picks DEVICE (the bootstrap ISO, e.g. cd0), then waits until the console shows EXPECT
(the WAN address from our config) and a login prompt. Exits 1 on timeout or if OPNsense
falls back to interface assignment (= our config was not imported).
"""
import os
import socket
import subprocess
import sys
import time

vmid, device, expect, log_path = sys.argv[1:5]
sock_path = f"/var/run/qemu-server/{vmid}.serial0"
deadline = time.time() + 900

subprocess.run(["qm", "start", vmid], check=True)
while not os.path.exists(sock_path):
    time.sleep(0.2)
s = socket.socket(socket.AF_UNIX)
s.connect(sock_path)
s.settimeout(1)

buf = ""
pressed = picked = False
with open(log_path, "w") as log:
    while time.time() < deadline:
        try:
            chunk = s.recv(4096).decode(errors="replace")
        except socket.timeout:
            continue
        log.write(chunk)
        log.flush()
        buf = (buf + chunk)[-20000:]
        if not pressed and "start the configuration importer" in buf:
            s.sendall(b"\r")
            pressed = True
        elif pressed and not picked and "Select device to import from" in buf:
            s.sendall(device.encode() + b"\r")
            picked = True
        elif "interface assignment" in buf or "Enter the WAN interface" in buf:
            sys.exit("config not imported: OPNsense asks for interface assignment")
        elif picked and expect in buf and "login:" in buf.split(expect)[-1]:
            print("bootstrapped")
            sys.exit(0)
sys.exit(f"timeout (importer prompt seen: {pressed}, device picked: {picked}), see {log_path}")
