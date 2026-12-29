# Credits and licenses

## In this repository

| Part | Made by | License |
|---|---|---|
| `atomic`, `tools/`, `ImmutableSlack/` (the immutable system): [slackware-atomic](https://forge.slackware.nl/rizitis/slackware-atomic) at commit `14dfb78`, with the eac profile added | Ioannis Anagnostakis (r-tz), with Claude (Anthropic) | BSD 2-Clause, `LICENSE` |
| `eac/` (the anti-cheat service adapter, `eac-check`, the boot part): [Gentoo-EAC-v2-Fortnite](https://github.com/firesand/Gentoo-EAC-v2-Fortnite) | firesand, the original project, written with the help of Claude (Anthropic), as its README says | MIT, `eac/LICENSE` |
| `eac/eac-sysvinit/` (the SysVinit adapter), in the same project | [nater1983](https://github.com/nater1983/Gentoo-EAC-v2-Fortnite) | MIT, `eac/LICENSE` |
| The Slackware port of the boot part, at commit [`44e61da`](https://github.com/rizitis/Gentoo-EAC-v2-Fortnite/commit/44e61daca186e1670a8b15fa3dff5300c9fcb950) of [rizitis/Gentoo-EAC-v2-Fortnite](https://github.com/rizitis/Gentoo-EAC-v2-Fortnite) | Ioannis Anagnostakis (r-tz) | MIT, `eac/LICENSE` |
| New in `eac/` for the image: `image.sh`, `eac-setup`, `eac-desktop`, `eac-check-image`, `packages`, `get-files`, `nvidia/README.txt`; changed: `eac-sysvinit/rc.eac`, `fortnite.sh`, `.gitignore` | Ioannis Anagnostakis (r-tz), with Claude (Anthropic) | MIT, as the rest of `eac/` |

`eac/README.md` is the guide of Gentoo-EAC-v2-Fortnite for an installed
Slackware (a second boot entry), as it was at that commit. This
repository's own guide is `README.md`.

## Downloaded while you build or play, not in this repository

| What | From | Who downloads it |
|---|---|---|
| The EAC kernel, its NVIDIA modules, systemd-boot and the CachyOS EAC CA certificate, signed by CachyOS | [CachyOS](https://cachyos.org/) package mirror. The kernel is GPL; its source is CachyOS's [linux-cachyos](https://github.com/CachyOS/linux-cachyos) | `./atomic build` (`eac/eac-boot/fetch-cachyos-eac`) |
| The NVIDIA driver (`NVIDIA-Linux-x86_64-VERSION.run`), under NVIDIA's license | [NVIDIA](https://www.nvidia.com/) | `./eac/get-files` |
| Slackware packages | your own Slackware64-current tree | `./atomic build` |
| `sbctl`, `sbsigntools`, `minisign` | built by you from [SlackBuilds.org](https://slackbuilds.org/) | you |
| Epic's anti-cheat service and the Epic Games Launcher | [Epic Games](https://www.epicgames.com/) | the stick (`eac-setup`, the Fortnite menu entry) |

Because these are downloaded by each user and never put in this
repository, an image you build contains them: keep it for yourself.

Not affiliated with Epic Games, CachyOS, NVIDIA or Slackware.
