# lab-win11: stealth Windows 11 VM

A Windows 11 Enterprise VM that looks as much like a physical PC as Proxmox allows. It is
**not** for malware analysis (D.'s decision, 2026-12-16): it is an ordinary desktop with normal
internet access, walled off from everything else.

| | |
| --- | --- |
| VM | 620 `lab-win11`, 10.66.0.20 on the lab net (vmbr2), gateway/DNS 10.66.0.1 (OPNsense) |
| Poses as | Dell Precision 7920 Tower, Xeon Gold 6128 (6 cores), 16 GB, Samsung PM871b 256 GB SATA SSD |
| Windows | Computer name and user in `hosts.yml` (`lab-win11.identity`), password `LAB_WIN11_PASSWORD` in SOPS |
| Access | Proxmox console, or RDP/SSH (keys only) to 10.66.0.20 over the admin VPN |
| Network | Internet only. Home LAN, servers, VPN and firewall management are blocked ([lab net](opnsense.md#lab-net)) |

## How it is built

1. `tofu/stacks/lab-win11` creates the VM, stopped: q35, UEFI with Microsoft Secure Boot keys,
   TPM 2.0, SATA disk, Intel e1000e NIC with a Dell MAC, Dell SMBIOS type 1, no balloon, no
   tablet, no guest agent.
2. `roles/lab_win11` (Ansible, root SSH on the host) does what the API token can't:
   - sets the QEMU `args` (`lab_win11_args`): hypervisor CPUID bit off, KVM signature off,
     Dell BIOS/board/CPU/RAM SMBIOS, ACPI OEM ID `DELL`/`CBX3`, disk model, serial and
     firmware, Dell NIC subsystem ID, S3/S4 sleep states; and turns off `vmgenid`;
   - loads extra firmware tables a real Dell has and QEMU lacks: `files/smbios_extra.py`
     (tower chassis, CPU caches, ports and internal connectors, PCIe slots, memory mapping,
     OEM strings, CPU fan, voltage and temperature probes; over 40 SMBIOS tables in total)
     and `files/ssdt-thermal.asl` (an ACPI thermal zone reporting 41.5 °C);
   - on the first run, installs Windows unattended from D.'s ISO plus an answer-file CD
     (`templates/autounattend.xml.j2`, `firstlogon.ps1.j2`): local account, static IP,
     RDP + OpenSSH limited to the VPN, no sleep, D.'s key (upgrades Pro to Enterprise and
     activates), a startup task that removes the leftover "QEMU DVD-ROM" devices once the
     CDs are gone, then powers off. Ansible removes the CDs, deletes the answer file, takes the
     `clean-install` snapshot and starts the VM.

```bash
make plan STACK=lab-win11 && make apply STACK=lab-win11
cd ansible && LAB_WIN11_ISO=/mnt/c/Users/<you>/Downloads/<win11>.iso \
  bash ../scripts/with-secrets ansible-playbook site.yml --tags lab-win11
```

The install takes about 20 to 40 minutes. The ISO stays on the host
(`local:iso/win11-x64-en-us.iso`) for a reinstall. D.'s key is read from
`~/homelab/.secrets/win11-enterprise.key` on the machine running Ansible, never from the repo.

**Reinstall:** `qm stop 620 && qm rollback 620 clean-install`, then run the play again: the snapshot keeps the args of its day, the play brings back the current ones. For a full rebuild, destroy
and re-apply the stack, delete `/var/lib/homelab/lab-win11-620.installed` on the host and run
the play again.

**Changing the identity** (`hosts.yml` → `identity`): re-run the play. The VM gets the new
args on its next cold start (the handler shuts it down cleanly and starts it). Windows may
then see new hardware and ask to re-activate. A running program (or a "save your work?"
prompt) can block the clean shutdown; then the handler fails after 5 minutes: close it and
run `qm shutdown 620 && qm start 620` on the host.

## What is still detectable

Checked on 2026-12-17 with WMI/PnP queries, [pafish](https://github.com/a0rtega/pafish) 0.6
and [al-khaser](https://github.com/ayoubfaouzi/al-khaser) 1.1.0 (run in the logged-in desktop
session, then deleted with their Defender exception).

Windows reports a Dell Precision 7920 Tower (chassis type Tower) with `HypervisorPresent=False`,
Dell BIOS 2.38.0 and board 060K5C, the Xeon Gold 6128 with its caches, a Samsung RDIMM and SSD
with part numbers and serials, an Intel 82574L NIC with a Dell MAC, a CPU fan, probes and a
thermal zone, hibernate, Secure Boot and no VirtIO/QEMU drivers, services or devices.

- **pafish**: everything passes except "rdtsc forcing VM exit" (and the mouse/dialog tests,
  which only fail because nobody was at the desk).
- **al-khaser**: went from 25 hits on the plain install to 5 VM-related ones, plus the
  no-mouse/no-input checks and "Hyper-V global objects" (present on every Windows 11).

What remains, none fixable without patching QEMU/OVMF/KVM or passing through real hardware:

| Signal | Why |
| --- | --- |
| Timing (RDTSC around CPUID, VM exits) and 6 cores without Hyper-Threading | KVM traps CPUID; a timing check sees the extra cost. Needs a patched host kernel. |
| PCI IDs of the display (`1234:1111`, subsystem `1af4`, "Microsoft Basic Display Adapter") and the PCIe root ports/bridges (`1b36:000c`, `1b36:0001`, Red Hat) | Proxmox's q35 layout and QEMU's emulated VGA. A passed-through GPU would hide the display. |
| ACPI: a WAET table and QEMU's creator ID/device names (`BXPC`, `QEMU0002`) | Built into QEMU's ACPI tables; only the OEM IDs can be set. |
| TPM manufacturer "IBM" (`swtpm`) | Hard-coded in libtpms. Real Dells have Infineon/Nuvoton/STM chips. |
| Boot splash, OVMF/EDK II strings in the firmware | Proxmox boot logo and the generic OVMF build. |
| Fresh-install traits (no browser history, few programs, short uptime) | Use it like a normal PC; that is the part no hypervisor can fake. |
