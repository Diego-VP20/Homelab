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
     Dell BIOS/board/chassis/CPU/RAM SMBIOS, ACPI OEM ID `DELL`/`CBX3`, disk model, serial
     and firmware, Dell NIC subsystem ID; and turns off `vmgenid`;
   - on the first run, installs Windows unattended from D.'s ISO plus an answer-file CD
     (`templates/autounattend.xml.j2`, `firstlogon.ps1.j2`): local account, static IP,
     RDP + OpenSSH limited to the VPN, D.'s key (upgrades Pro to Enterprise and activates),
     then powers off. Ansible removes the CDs, deletes the answer file, takes the
     `clean-install` snapshot and starts the VM.

```bash
make plan STACK=lab-win11 && make apply STACK=lab-win11
cd ansible && LAB_WIN11_ISO=/mnt/c/Users/<you>/Downloads/<win11>.iso \
  bash ../scripts/with-secrets ansible-playbook site.yml --tags lab-win11
```

The install takes about 20 to 40 minutes. The ISO stays on the host
(`local:iso/win11-x64-en-us.iso`) for a reinstall. D.'s key is read from
`~/homelab/.secrets/win11-enterprise.key` on the machine running Ansible, never from the repo.

**Reinstall:** `qm stop 620 && qm rollback 620 clean-install`. For a full rebuild, destroy
and re-apply the stack, delete `/var/lib/homelab/lab-win11-620.installed` on the host and run
the play again.

**Changing the identity** (`hosts.yml` → `identity`): re-run the play. The VM gets the new
args on its next cold start (the handler shuts it down cleanly and starts it). Windows may
then see new hardware and ask to re-activate.

## What is still detectable

Checked from inside Windows after the install (WMI/PnP, 2026-12-17). Windows reports a Dell
Precision 7920 Tower with `HypervisorPresent=False`, Dell BIOS 2.38.0 and board 060K5C, the
Xeon Gold 6128, Samsung RDIMM and SSD with their part numbers and serials, an Intel 82574L
NIC with the Dell MAC, Secure Boot on and no VirtIO/QEMU drivers or services. No VBS
(Windows didn't enable it). Still visible, none fixable without patching QEMU/OVMF or
passing through real hardware:

| Signal | Why |
| --- | --- |
| Timing (RDTSC around CPUID, VM exits) and 6 cores without Hyper-Threading | KVM traps CPUID; a timing check sees the extra cost. Needs a patched host kernel. |
| PCI IDs of the display (`1234:1111`, subsystem `1af4`, "Microsoft Basic Display Adapter") and the PCIe root ports/bridges (`1b36:000c`, `1b36:0001`, Red Hat) | Proxmox's q35 layout and QEMU's emulated VGA. A passed-through GPU would hide the display. |
| TPM manufacturer "IBM" (`swtpm`) | Hard-coded in libtpms. Real Dells have Infineon/Nuvoton/STM chips. |
| SMBIOS chassis type 1 "Other" (a tower is 7) and missing OEM tables | QEMU can't set the type 3 chassis type; it also lacks many tables a real Dell has. |
| Boot splash, OVMF/EDK II strings in the firmware | Proxmox boot logo and the generic OVMF build. |
| ACPI device names (`QEMU0002`, fw_cfg) and missing sensors (0 thermal zones, 0 fans in WMI) | QEMU's ACPI tables; WMI thermal queries come back empty. |
| Fresh-install traits (no browser history, few programs, short uptime) | Use it like a normal PC; that is the part no hypervisor can fake. |
