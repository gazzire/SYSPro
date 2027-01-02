![SYSPro](capa-syspro-animado.gif)

# SYSPro

[![Ler em Português](https://img.shields.io/badge/Ler%20em-Portugu%C3%AAs-green)](README.pt-BR.md)

Free up disk space and repair Windows from one small window. A single PowerShell script that uses only the tools Windows already has: no installer, no third-party programs, nothing sent anywhere.

The interface is in Brazilian Portuguese.

## Use

1. Download the repository (Code > Download ZIP) and extract it.
2. Double-click `Abrir SYSPro.bat` and accept the administrator prompt.

To only measure what could be freed, without deleting anything:

```powershell
powershell -ExecutionPolicy Bypass -File .\SYSPro.ps1 -SoAnalisar
```

## Free up space

Analyze first, tick what you want, then clean: temporary files, Windows Update leftovers, browser caches (Chrome, Edge, Firefox), thumbnails, graphics caches, error reports, old Windows logs, pip and npm caches and the Recycle Bin. It also lists files over 200 MB without deleting them.

## Repair

Full diagnosis, full repair (restore point, CHKDSK, DISM, SFC), disk health, recent errors, devices with problems, network reset, Windows Update reset, print queue, audio, Microsoft Store, icons, clock, Defender quick scan, memory test, old component cleanup, hibernation and battery report.

## AIs

The AIs tab lists the installed AI tools and local models, shows whether they work or slow the computer down and which projects use or mention them, and uninstalls the ones you tick.

## USB drive

The Pendrive tab saves SYSPro, the Windows drivers and the list of installed programs to a new folder on a USB drive, without formatting or deleting anything, and reinstalls them later. It also opens the Windows reset screen. It does not back up your documents and it is not a bootable rescue drive.

## Internet

The Internet tab shows the current network and saved Wi-Fi networks, shows a saved password on request, forgets a network, measures speed, tests and fixes the connection, opens the router page and the Windows hotspot settings. The speed test exchanges test data with the public Cloudflare servers.

## Tools

PC X-ray (health score with advice), security check, PC report, biggest folders and programs, duplicate files (list only), installed AI apps and local models (with a slowdown warning and the projects that used them), uninstalling AI tools with their data folders (moved to the Recycle Bin), startup apps, outdated programs and update all (winget), internet test, driver backup, Windows cleanup and System Restore.

## Safety

- Nothing is deleted without confirmation. **Deleted files cannot be recovered.**
- Folder shortcuts (junctions) are never followed.
- Files in use are left alone.
- Create a restore point before repairs.
- Provided as is, without warranty (MIT).

Windows 10 and 11.
