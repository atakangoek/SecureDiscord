# SecureDiscord

*Language / Dil: **English** · [Türkçe](README.tr.md)*

Regain access to Discord on networks that block it, on Windows — **without a VPN**.
SecureDiscord diagnoses *how* Discord is being blocked and applies the matching
local fix: encrypted DNS for DNS-level blocks, or local DPI-desync (packet
reshaping) for SNI/DPI-level blocks. Nothing is tunneled through a remote server;
your traffic still goes out over your own network connection.

> [!IMPORTANT]
> **Use responsibly.** This tool is for people who are authorized to use it on the
> network in question (e.g. you own the network, or network/IT staff permit
> non-VPN circumvention), and for education and research. Censorship-circumvention
> may be regulated where you live, and bypassing a network's rules can violate its
> acceptable-use policy. **You are responsible for knowing and following the laws
> and policies that apply to you.** Provided as-is, with no warranty (see LICENSE).
> It loads a kernel packet-filter driver (WinDivert); on a managed/organization PC,
> confirm that's acceptable first.

## The app (GUI)

The easiest way to use SecureDiscord is the portable GUI:

- **`SecureDiscord.exe`** (from a [Release](../../releases)) — double-click; it
  self-elevates (UAC) and opens the window. Or, to run from source without
  compiling, double-click **`SecureDiscord.cmd`**.
- **One toggle** turns the bypass on/off.
- **"Always on (start with Windows)"** registers a boot task so it comes back
  after every reboot.
- It **auto-detects a working strategy** the first time you turn it on, and
  **"Re-detect strategy"** finds a new one if the network's filtering changes.
- It's scoped to Discord domains (`discord-hostlist.txt`), so it leaves your
  other traffic alone.

**Portable:** copy the whole folder (including `zapret\`) anywhere — a USB stick,
another PC — and run it. It finds its own folder, so paths with spaces are fine.
It still needs **administrator** rights on the target machine (to load the
WinDivert driver), and the bundled `.exe`/driver are unsigned, so SmartScreen or
antivirus may warn on first run.

## How blocking works (and how this helps)

| Block type | Symptom | Fix SecureDiscord uses |
|---|---|---|
| **DNS** | `discord.com` won't resolve, or resolves to a wrong/garbage IP | Encrypted DNS (DoH) so lookups can't be seen or forged |
| **SNI / DPI** | DNS resolves fine, but the TLS handshake is **reset** by hostname | `winws` (zapret) reshapes/fakes the TLS ClientHello locally so the DPI can't match the name |
| **IP** | The server IP itself is unreachable | Not solvable without a relay/VPN — out of scope |

Run the diagnostics and the scripts tell you which case you're in.

## Methods included

- **zapret / `winws`** — strongest DPI-desync; the fix for modern SNI-based blocks
  (incl. Discord in Turkey/Russia-style filtering). *Recommended.*
- **GoodbyeDPI** — a lighter DPI-desync tool; works on simpler filters.
- **Encrypted DNS (DoH via cloudflared)** — for DNS-level blocks only.

## Quick start

> Requires Windows 10/11 and PowerShell. The DPI methods need **administrator**
> rights (to load the WinDivert driver).

```powershell
# 1. Fetch + checksum-verify the third-party tools (not stored in this repo)
.\Fetch-Tools.ps1

# 2. In an ELEVATED PowerShell: find a working zapret strategy for your network
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
.\Test-Zapret.ps1

# 3. Make the winning strategy permanent (paste the exact args Test-Zapret printed)
.\Install-Zapret.ps1 -WinwsArgs "<the --wf-tcp=... line from step 2>"
```

Then open Discord. To undo: `.\Uninstall-Zapret.ps1` (elevated).

Prefer the lighter tool or have a DNS-only block? Use `Test-GoodbyeDPI.ps1` /
`Install-GoodbyeDPI.ps1`, or `Setup-SecureDNS.ps1` respectively.

## Security & trust

SecureDiscord is scripts only — the actual network binaries are **downloaded from
their official sources and verified at fetch time**, so you can audit what runs:

- **zapret** binaries are checked against **bol-van's official published SHA-256**.
- **GoodbyeDPI** is checked against a **pinned SHA-256**.
- The binaries are **git-ignored** and never committed. (A kernel driver committed
  to a repo tends to trip GitHub/antivirus scanners; fetch-and-verify avoids that.)
- Note: antivirus may flag DPI tools / WinDivert as "hacktool/PUA" false-positives.
  Review the code and checksums; add an exclusion only if you're comfortable.

## Scripts

| Script | Purpose |
|---|---|
| `Fetch-Tools.ps1` | Download + checksum-verify + stage the tools |
| `Test-Zapret.ps1` | Try documented Discord DPI-desync strategies, report a winner |
| `Install-Zapret.ps1` / `Uninstall-Zapret.ps1` | Install winning strategy as an auto-start task / remove it |
| `Test-GoodbyeDPI.ps1` | Try GoodbyeDPI presets |
| `Install-GoodbyeDPI.ps1` / `Uninstall-GoodbyeDPI.ps1` | GoodbyeDPI as a service / remove |
| `Setup-SecureDNS.ps1` / `Remove-SecureDNS.ps1` | Encrypted DNS (DoH) for DNS-level blocks |
| `SecureDiscord-GUI.ps1` / `SecureDiscord.cmd` | The GUI app and its source launcher |

## Building a release

A GitHub Actions workflow (`.github/workflows/release.yml`) builds the portable
package automatically:

1. Fetches + checksum-verifies the zapret binaries (`Fetch-Tools.ps1`).
2. Compiles `SecureDiscord-GUI.ps1` into `SecureDiscord.exe` with **PS2EXE**
   (`-requireAdmin`, so it prompts for UAC).
3. Bundles the exe + verified binaries + hostlist into
   `SecureDiscord-portable-v<x>.zip`.
4. On a version tag it publishes a **GitHub Release** with that zip attached.

To cut a release:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

Or run the workflow manually from the **Actions** tab (uploads the zip as a build
artifact without creating a release).

## Credits

Built on the work of others — please support them:
- [zapret](https://github.com/bol-van/zapret) by bol-van
- [GoodbyeDPI](https://github.com/ValdikSS/GoodbyeDPI) by ValdikSS
- [WinDivert](https://github.com/basil00/WinDivert) by basil00
- [cloudflared](https://github.com/cloudflare/cloudflared) by Cloudflare

## License

MIT (scripts only) — see [LICENSE](LICENSE). Third-party tools keep their own licenses.
