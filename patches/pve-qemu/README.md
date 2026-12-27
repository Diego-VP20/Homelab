# pve-qemu anti-detection (malware-analysis VM)

A locally rebuilt `pve-qemu-kvm` without the QEMU fingerprints that evasive malware looks for, so
samples run in the analysis VM (VM 620, [lab-win11](../../docs/lab-win11.md)) as they would on a
real PC. This is defensive sandbox hardening for a private homelab.

## Off by default, only VM 620 opts in
Every change depends on one switch in the VM's `args`:

```
-fw_cfg name=opt/org.homelab/stealth,string=on
```

`roles/lab_win11` sets it for VM 620. Without it, every other VM gets stock QEMU behaviour.

## What the patch changes (under the switch)

| Where | Stock QEMU | With the switch |
| --- | --- | --- |
| ACPI tables | WAET table, `BOCHS`/`BXPC` IDs, "unspecified" power profile | no WAET, Dell IDs, "workstation" |
| ACPI devices | `FWCF`/`QEMU0002`, `PNP0A06` with "... Hotplug resources" names | no fw_cfg device, plain `PNP0C02` motherboard resources |
| PCIe root ports, PCI bridges | Red Hat `1b36:000c`, `1b36:0001` | Intel ICH9 `8086:2940`-`2946`, Intel 21154 `8086:b154` |
| Subsystem ID of the emulated Intel devices | `1af4:1100` | Dell `1028:073a` |
| Display | `1234:1111` | ATI ES1000 `1002:515e`, Dell subsystem |
| Sound chip | `1af4:0022` | SigmaTel STAC9221 `8384:7680`, Dell subsystem |
| TPM | "IBM", "SW TPM" | Infineon SLB9670 |

The display keeps QEMU's own ID until the OS takes over ACPI and gets it back on every reset: the
UEFI firmware finds the card by that ID, and without it there is no picture at all.

Not covered: CPU timing (needs a patched host kernel) and the structure of QEMU's ACPI code, which
detectors written against hardened QEMU (such as VMAware) recognise.

## Build
CI builds `pve-qemu-kvm_<VERSION>+homelab1_amd64.deb` on every push that touches this folder
(`.github/workflows/pve-qemu.yml`), with `build-pve-qemu.sh` in a Debian 13 container. `VERSION`
pins the Proxmox version.

A daily job compares `VERSION` with Proxmox's repository. When Proxmox releases a newer version, the
job builds it with our patch and **stays red until `VERSION` is bumped**. Don't ignore it: the
package is held on the host, so no VM gets QEMU security fixes until ours is updated.

## Install or update
On a machine with `gh` and root SSH to the host, with the run ID of the build on main:

```bash
gh run download <run-id> -R Diego-VP20/Homelab -n pve-qemu-kvm-deb -D /tmp/pve-qemu
scp /tmp/pve-qemu/pve-qemu-kvm_*.deb root@192.168.0.3:/root/
ssh root@192.168.0.3 'apt-mark unhold pve-qemu-kvm; apt install /root/pve-qemu-kvm_*+homelab1_amd64.deb && apt-mark hold pve-qemu-kvm'
```

Then shut down and start **every** VM: a running VM keeps the old QEMU, holes included.

## Back to stock

```bash
apt-mark unhold pve-qemu-kvm && apt install --reinstall --allow-downgrades pve-qemu-kvm=<version>
```
