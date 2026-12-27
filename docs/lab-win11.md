# lab-win11: malware-analysis VM (stealth Windows 11)

A Windows 11 Enterprise VM for **malware analysis** (D.'s decision, 2026-12-17, confirmed
2026-12-27). Much malware refuses to run when it notices a VM, so this one looks as much like a
physical Dell PC as Proxmox allows. It keeps internet access, so samples can reach their servers
and Claude can work in it over SSH, and it is walled off from everything else. **Treat it as
infected**: no personal accounts, passwords or files in it.

| | |
| --- | --- |
| VM | 620 `lab-win11`, 10.66.0.20 on the lab net (vmbr2), gateway 10.66.0.1 (OPNsense), public DNS |
| Poses as | Dell Precision 7920 Tower, Xeon Gold 6128 (6 cores), 16 GB, Samsung PM871b 256 GB SATA SSD |
| Windows | Computer name and user in `hosts.yml` (`lab-win11.identity`), password `LAB_WIN11_PASSWORD` in SOPS |
| Access | Proxmox console, or RDP/SSH (keys only) to 10.66.0.20 over the admin VPN |
| Network | Internet only, without the ports used to spam or spread. Home LAN, servers, VPN and firewall are blocked ([lab net](opnsense.md#lab-net)) |
| Autostart | Off: start it when you need it |

## Analysing a sample

Run these on the Proxmox host unless they say otherwise.

1. **Check the host's QEMU is current.** The `pve-qemu` workflow on main must be green. An outdated
   QEMU is how malware gets out of a VM ([update](../patches/pve-qemu/README.md)).
2. **Once: make an `analysis-ready` snapshot.** Install your tools, use the VM like a normal PC for a
   while (browser history, documents, a few programs), decide what Defender may do (it deletes
   samples and uploads them to Microsoft by default), then
   `qm shutdown 620 && qm snapshot 620 analysis-ready`. A rollback also restores the VM's settings of
   that day, so take a new snapshot after every play or QEMU args change. Don't use the old
   `clean-install` snapshot for samples: it predates the QEMU patch and turns it off.
3. **Record the traffic** from outside the VM, where malware can't see or stop it:
   `tcpdump -i tap620i0 -w /root/sample.pcap` (`fwln620i0` works too).
4. **Offline?** Pull the virtual cable, and plug it back in with `link_down=0`:
   `qm set 620 --net0 "$(qm config 620 | sed -n 's/^net0: //p' | sed 's/,link_down=[01]//'),link_down=1"`
5. **Run the sample on the Proxmox console**, not over RDP: a remote session is easy to detect.
   Move the mouse and click around, some samples wait for that.
6. **Go back:** `qm stop 620 && qm rollback 620 analysis-ready`. Never carry files out of the VM
   except as password-protected archives, and don't open them on another Windows machine.

## How it is built

1. `tofu/stacks/lab-win11` creates the VM, stopped: q35, UEFI with Microsoft Secure Boot keys,
   TPM 2.0, SATA disk, Intel e1000e NIC with a Dell MAC, Dell SMBIOS type 1, no balloon, no
   tablet, no guest agent.
2. `roles/lab_win11` (Ansible, root SSH on the host) does what the API token can't:
   - sets the QEMU `args` (`lab_win11_args`): hypervisor CPUID bit off, VT-x off, KVM signature off,
     Dell BIOS/board/CPU/RAM SMBIOS, ACPI OEM ID `DELL`/`CBX3`, disk model, serial and
     firmware, Dell NIC subsystem ID, S3/S4 sleep states, the switch for our
       [QEMU patch](../patches/pve-qemu/README.md); and turns off `vmgenid`;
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

The play stops with a message if the host doesn't run the patched QEMU this repo pins
([install it](../patches/pve-qemu/README.md)).

**Reinstall:** `qm stop 620 && qm rollback 620 clean-install`, then run the play again: the snapshot keeps the args of its day, the play brings back the current ones. For a full rebuild, destroy
and re-apply the stack, delete `/var/lib/homelab/lab-win11-620.installed` on the host and run
the play again.

**Changing the identity** (`hosts.yml` → `identity`): re-run the play. The VM gets the new
args on its next cold start (the handler shuts it down cleanly and starts it). Windows may
then see new hardware and ask to re-activate. A running program (or a "save your work?"
prompt) can block the clean shutdown; then the handler fails after 5 minutes: close it and
run `qm shutdown 620 && qm start 620` on the host.

## What is still detectable

Windows reports a Dell Precision 7920 Tower (chassis type Tower) with `HypervisorPresent=False`,
Dell BIOS 2.38.0 and board 060K5C, the Xeon Gold 6128 with its caches, a Samsung RDIMM and SSD
with part numbers and serials, an Intel 82574L NIC with a Dell MAC, a CPU fan, probes and a
thermal zone, hibernate, Secure Boot and no VirtIO/QEMU drivers, services or devices.

On 2026-12-27, with the QEMU patch, [pafish](https://github.com/a0rtega/pafish) 0.6 flagged only CPU
timing as a VM sign, and so did [al-khaser](https://github.com/ayoubfaouzi/al-khaser) 1.1.0, apart
from two checks that also fail on real PCs: "ACPI table strings" (wants five device names in every
single table) and "Hyper-V global objects" (`VDRVROOT` is part of Windows 11).

| Signal | Why |
| --- | --- |
| CPU timing (RDTSC around CPUID) | KVM must intercept CPUID; a timing check sees the extra time. Needs a patched host kernel, which would affect every VM. |
| QEMU's ACPI code by structure, not by name | Detectors written against hardened QEMU (VMAware) recognise the way its tables are built. Common malware doesn't look. |
| No real GPU ("Microsoft Basic Display Adapter") | Needs a passed-through GPU. |
| A 2007 chipset (Q35/ICH9) and 6 cores without Hyper-Threading in a 2017 Dell | Fixed by QEMU's q35 machine. Only a check for this exact model would notice. |
| TPM certificate issued by `swtpm`; boot splash and EDK II strings in the firmware | Outside QEMU: swtpm and Proxmox's OVMF build. The registry copy of the firmware name is replaced at startup. |
| Fresh-install traits (no browser history, few programs, short uptime) | Use it like a normal PC; that is the part no hypervisor can fake. |

A sample that still refuses to run is one for a spare physical PC.
