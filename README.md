# SecureDiscord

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

## Credits

Built on the work of others — please support them:
- [zapret](https://github.com/bol-van/zapret) by bol-van
- [GoodbyeDPI](https://github.com/ValdikSS/GoodbyeDPI) by ValdikSS
- [WinDivert](https://github.com/basil00/WinDivert) by basil00
- [cloudflared](https://github.com/cloudflare/cloudflared) by Cloudflare

## License

MIT (scripts only) — see [LICENSE](LICENSE). Third-party tools keep their own licenses.
