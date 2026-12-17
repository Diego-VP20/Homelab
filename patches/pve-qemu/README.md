# pve-qemu anti-detection (lab analysis VM)

A locally-rebuilt `pve-qemu-kvm` that removes the QEMU fingerprints an evasive malware sample
checks for, so the analysis VM (VM 620, `lab-win11`) is not trivially detectable as a VM. This
is defensive sandbox hardening for a private homelab.

## Off by default — only VM 620 opts in
Every change is gated on a fw_cfg sentinel. A VM gets the stealth behaviour only if it passes:

```
-fw_cfg name=opt/org.homelab/stealth,string=on
```

in its `args` (VM 620 does, set by root over SSH). With the sentinel absent — every other VM —
the binary behaves byte-for-byte like stock QEMU. See `0001-homelab-stealth.patch`.

## What the patch changes (under the switch)
- drops the ACPI **WAET** table
- Dell-like ACPI **OEM**/**creator** IDs instead of `BOCHS`/`BXPC`
- fw_cfg ACPI `_HID` `DELL0002` instead of `QEMU0002`
- Intel-style PCI IDs on the PCIe root ports (instead of Red Hat `1b36`)
- a non-QEMU display device ID (instead of `1234:1111`)

The RDTSC/CPU-timing check is intentionally out of scope (would need a custom kernel).

## Build
`build-pve-qemu.sh 11.1.3-4` (in a Debian 13 container / CI, not on the host). It fetches the
pinned pve-qemu source, applies the patch, and builds `pve-qemu-kvm_11.1.3-4+homelab1_amd64.deb`.
The pinned version is in `VERSION`.

## CI (`.github/workflows/pve-qemu.yml`)
- **build**: on every push touching this dir, builds the `.deb` — this is what first proves the
  patch applies and compiles.
- **watch**: daily, checks Proxmox for a newer `pve-qemu-kvm`; if found, rebases the patch,
  rebuilds, and opens a PR. It goes **red** and says so if the patch no longer applies, so a
  held package that is missing security fixes gets human attention within ~a day.

## Install / revert (Ansible, with `apt-mark hold pve-qemu-kvm`)
Revert to stock at any time:

```
apt-mark unhold pve-qemu-kvm && apt install --reinstall pve-qemu-kvm
```
