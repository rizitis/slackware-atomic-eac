# slackware-atomic-eac

Build your own Slackware USB stick that plays Fortnite (Easy Anti-Cheat
Linux v2), as an immutable system. Nothing is installed on the PC you play
on: you boot the stick, play, and take it with you.

This repository holds only scripts. It contains no kernel, no driver and no
game files: you download them yourself, from the people who publish them,
while you build. No image is published here, and none should be shared:
every user builds their own.

Not affiliated with Epic Games, CachyOS or NVIDIA. Nothing is spoofed or
bypassed: the system boots with Secure Boot on, with the kernel and boot
manager that CachyOS signs for Easy Anti-Cheat. Epic can change its
requirements at any time, and does not list Slackware as supported. Use an
account you can afford to lose.


## What it is based on

| Part | From |
|---|---|
| The immutable system (A/B slots, `/persist`, the `atomic` tools) | [slackware-atomic](https://forge.slackware.nl/rizitis/slackware-atomic), at commit [`14dfb78`](https://forge.slackware.nl/rizitis/slackware-atomic/src/commit/14dfb78babe5f309f244e908dee6b29a382a781a) |
| The anti-cheat parts (`eac/`) | [Gentoo-EAC-v2-Fortnite](https://github.com/rizitis/Gentoo-EAC-v2-Fortnite), at commit [`44e61da`](https://github.com/rizitis/Gentoo-EAC-v2-Fortnite/commit/44e61daca186e1670a8b15fa3dff5300c9fcb950) |

It is a snapshot: later changes of slackware-atomic are not in it. See
`CREDITS.md` for who made what, and the licenses.


## How it works

```
 build host (Slackware64-current)          USB stick, 128 GB or more
 ---------------------------------         ------------------------------------------
 ./eac/get-files   NVIDIA driver           +-----+---------+---------+--------------+
 ./atomic build    profile eac      --->   | EFI | slot A  | slot B  | /persist     |
 ./atomic usb      writes the stick        |     | system, | the     | home, game,  |
                                           |     | read-   | next    | settings,    |
                                           |     | only    | update  | Epic service |
                                           +-----+---------+---------+--------------+
```

- **EFI:** CachyOS's signed systemd-boot, and the kernel and initrd of
  each slot.
- **Slot A:** the system (Slackware packages from `eac/packages`, Xfce on
  Wayland, CachyOS's signed EAC kernel and NVIDIA modules, NVIDIA's own
  libraries). It cannot change while it runs.
- **Slot B:** the next update is written here, while A keeps running.
- **/persist:** everything that changes: your home, the game, the Epic
  service, the Secure Boot keys that this stick makes.

The same stick works with NVIDIA (GTX 16, RTX 20 or newer) and AMD
graphics: on AMD the NVIDIA modules are simply not loaded.


## What you need

**The build host:**

- Slackware64-current, and a local copy of the Slackware64-current tree
  (the directory with `PACKAGES.TXT`).
- Root, free space for the build (the work folder and the image take
  tens of GB), and these tools: `curl`, `bsdtar` (libarchive), `openssl`,
  `modinfo`, `python3`, `parted`, `sgdisk`, and `sbverify` from
  `sbsigntools` (SlackBuilds.org). The builder checks the rest and says
  what is missing.
- Three packages built from [SlackBuilds.org](https://slackbuilds.org/),
  for the image: `sbctl`, `sbsigntools` and `minisign`. On -current,
  `google-go-lang` and `pcsc-lite`, which `sbctl` needs, are part of the
  system.

**The USB stick:** 128 GB or more. A fast one (USB 3, better a USB SSD):
the game is about 32 GB and a slow stick takes hours to fill.

**The PC you play on:**

| Graphics | |
|---|---|
| NVIDIA GTX 16, RTX 20 or newer | yes |
| NVIDIA GTX 10, MX or older | no: CachyOS signs only the open modules, which do not support it |
| AMD Radeon | should work, untested as the main card |
| Intel only | unknown |

It also needs 64-bit UEFI, TPM 2.0, the IOMMU switched on (Intel VT-d,
AMD-Vi) and a firmware that can clear and restore its Secure Boot keys.
Epic suggests 16 GB of memory.


## 1. Get the repository and the files it needs

As your normal user:

```sh
git clone https://forge.slackware.nl/rizitis/slackware-atomic-eac.git
cd slackware-atomic-eac
./eac/get-files
```

`get-files` asks CachyOS for which NVIDIA driver its signed modules are
built, downloads exactly that `NVIDIA-Linux-x86_64-VERSION.run` from
NVIDIA into `eac/nvidia/` and checks it with NVIDIA's sha256. Then it
checks that `ImmutableSlack/custom_pkgs/` has the three packages from
SlackBuilds.org. Copy them there if it says they are missing:

```sh
cp /tmp/sbctl-*_SBo.t?z /tmp/sbsigntools-*_SBo.t?z /tmp/minisign-*_SBo.t?z ImmutableSlack/custom_pkgs/
./eac/get-files
```

It ends with `Ready.` when nothing is missing. CachyOS's kernel, modules
and boot manager are downloaded and checked by `./atomic build` itself.

**Run `./eac/get-files` again when CachyOS publishes a new EAC kernel:**
the kernel, its NVIDIA modules and NVIDIA's driver must always be the
same versions. `./atomic build` stops if they are not.


## 2. Your settings

```sh
cp slackware-atomic.conf.example slackware-atomic.conf
```

In `slackware-atomic.conf` (it is not in git, and it is yours: do not
share it):

| Setting | Set it to | Why |
|---|---|---|
| `LOCAL_REPO` | your Slackware64-current tree | where the packages come from |
| `ROOT_PASS` | a password | for `su -` on the stick, needed by `eac-setup` |
| `USER_PASS` | a password | the desktop user (`slackuser`), for the console login |
| `SLOT_MB_DESKTOP` | `12288` | 12 GB for each slot, the rest of the stick is `/persist` |
| `SSH_ROOT_PASSWORD` | leave `no` | see below |

There are no default passwords: `./atomic build` stops until you set
them. The desktop logs `slackuser` in without asking, so the passwords
are for `su -`, the console (Ctrl-Alt-F6) and ssh.

- **Use new passwords**, not ones you use elsewhere. They are in the image
  (hashed, in `/etc/shadow`), and a short password can be found from its
  hash in minutes.
- **`SSH_ROOT_PASSWORD="yes"`** lets root log in over ssh with the
  password. The stick runs sshd, so anyone on the same network (a friend's
  wifi, a café) who knows or guesses the password could log in as root.
  To update the stick over ssh (section 7), set `ROOT_AUTHORIZED_KEYS` to
  your public key instead.
- **`EAC_SLOT_B_MB`:** leave it unset. A small slot B gives 12 GB more for
  `/persist`, but then the stick cannot get updates: it can only be written
  again, and that erases the game and your settings.

To change a password later, on the stick as root: `passwd` and
`passwd slackuser`. That is kept on `/persist`.


## 3. Build (about 6 minutes)

As root, at the top of the repository:

```sh
su -c "./atomic build"
```

| Question | Answer |
|---|---|
| Full build or update image? | **1** full build |
| Architecture? (only if `LOCAL_REPO_I686` is set) | **1** x86_64 |
| Profile? | **3** eac |
| Start? | **yes**, after you checked the summary |

In the summary, `Slot size` must say `12288 MB`, and must not say
`slot B only`. At the end you want `COMPLETED SUCCESSFULLY`. A list of
missing libraries (Qt, opencv, netsnmp, zint, `libmoz*`) is normal: those
programs are not in the image.

If CachyOS's server cannot be reached, it asks `Build with them?` for the
files it fetched before. **yes** builds with those.


## 4. Write the stick (half an hour or more)

**This erases the whole stick.** Look at the disks first, every time:

```sh
lsblk -o NAME,SIZE,MODEL,MOUNTPOINTS
su -c "./atomic usb"
```

1. Pick the newest image whose folder ends in `eac`.
2. `Grow /persist`: **1** (yes). Otherwise the game does not fit.
3. Check that the disk it shows is the stick, and type its name, e.g.
   `sdb`.

It offers only USB disks. At the end it seems to hang for a while: it is
writing what is still in memory. **Do not pull the stick out before it
says `Done`.**

Optional, 1% of the stick instead of 5% kept for root (your disk name
instead of `sdb`):

```sh
su -c "tune2fs -m 1 /dev/sdb4"
```


## 5. First start: Secure Boot keys and the Epic service

Keep this page on your phone: you cannot read it while you are in the
firmware settings.

**What happens with the keys.** Secure Boot is a list in the firmware of
the signatures it trusts. The stick boots with CachyOS's signature, which
is not in that list. So the list is cleared and written again, with
Microsoft's keys (for Windows, most Linux and the firmware of graphics
cards), the firmware's own (not on ASUS and Gigabyte boards, where CachyOS
reports that they cause a violation), CachyOS's, and a set of keys that
`eac-setup` makes on the stick:

```
 before                after eac-setup        after a restore (section 8)
 Microsoft    yes      Microsoft    yes       Microsoft    yes
 CachyOS      no       CachyOS      yes       CachyOS      no
```

This is done once on each PC. The keys stay in that PC's firmware.

**Before you start, in the firmware settings** (F2, F10, Del or Esc):

1. Take photos of the Security, Boot and Secure Boot pages.
2. Write down whether Secure Boot was **Enabled** or **Disabled**.
3. Find both a way to **clear** the keys (Reset to Setup Mode, Clear
   Secure Boot Keys, Delete All Keys) and a way to **restore** them
   (Restore Factory Keys, Install Default Secure Boot Keys). **If there is
   no restore, stop here.**
4. **A PC with Windows: do not use it**, unless you know that it has no
   BitLocker, or you have its BitLocker recovery key. When the Secure Boot
   keys change, Windows with BitLocker asks for that key at its next
   start, and without it the owner loses their files. Fortnite runs on
   Windows anyway, without the stick.

**Test first, without touching the keys:**

1. Secure Boot **Disabled**, save.
2. Start from the stick (boot menu: F12, F9, F8 or Esc). Xfce opens by
   itself.
3. Open a terminal:

```sh
su -
lspci | grep -Ei 'vga|3d|display'
eac-check
```

`eac-check` changes nothing. At this point the FAILs about **Secure
Boot**, the **certificate** and the **CachyOS EAC CA** are expected. For
others:

| Other FAIL | What to do |
|---|---|
| No TPM 2.0 found | firmware: Intel PTT or AMD fTPM, Enabled |
| The IOMMU is off | firmware: Intel VT-d or AMD IOMMU (SVM, AMD-Vi), Enabled |
| The NVIDIA module is not loaded | the card is too old: this PC cannot play |
| The Epic service | the next step, `eac-setup` option 1 |

A black screen, or a FAIL you cannot fix: **stop here.** Nothing was
changed: set Secure Boot back as it was.

**The keys:**

1. Firmware: **clear the keys**. Secure Boot stays **Disabled**. Save.
2. Start from the stick, terminal, `su -`, then `eac-setup` and **2**.
   To `Enroll them?` answer **yes**.
3. It must end with `Good. Now restart, enter the firmware settings...`.
4. Firmware: Secure Boot **Enabled**. If it offers factory or default
   keys: **No**, they would replace the new ones. Some firmware switches
   Secure Boot on by itself as soon as the keys are written: then it is
   already Enabled, and that is fine. A system of the PC whose boot loader
   is not signed (for example a Slackware with its own GRUB) then stops
   with "invalid signature" until you set Secure Boot back (section 8).
   Windows and most Linux (Mint, Ubuntu, Fedora) are signed and start.
5. Start from the stick, `su -`, `eac-check`: no FAIL about Secure Boot
   now.

| What it says | What to do |
|---|---|
| `The firmware is not in Setup Mode` | the keys were not cleared: back to step 1 |
| `Try without them (Microsoft's stay)?` | **no**, and restore the PC (section 8) |
| a warning about Option ROMs or "brick" | **do not override it**: restore the PC (section 8) |
| `CA is NOT in the list` | do not switch Secure Boot on: restore the PC (section 8) |

**The keys on the stick.** `eac-setup` keeps the private part of the keys
it made on the stick (`/var/lib/sbctl` and `/root/sbctl-backup`). With
them anyone could sign a boot program that the PCs which keep these keys
would start. Do not lend the stick to people you do not trust, and
restore the keys of a PC you will not play on again (section 8). If you
do not need them, `eac-setup` option **4** deletes them from the stick:
the PCs keep them and the stick still starts there, but a change to the
key list of such a PC then needs Setup Mode and option 2 again. On a USB
stick a deleted file is not always gone for good, so the advice above
still holds.

**The Epic service,** once on each stick, with the network on (cable, or
the network icon top right):

```sh
su -
eac-setup
```

Pick **1**, then **Enter** for `slackuser`. You want
`verify-installation as slackuser: exit code 0` at the end. If it fails,
run it once more.

**The clock.** Epic refuses a wrong clock. If `date` is wrong, as root,
take the time from Epic's own server:

```sh
date -s "$(curl -sI https://www.epicgames.com | grep -i '^date:' | cut -d' ' -f2- | tr -d '\r')"
```

If it is wrong again at the next start, the PC keeps its hardware clock in
local time (Windows does that) or in UTC, and the stick reads it the other
way. Tell the stick which, then set the time again:

```sh
echo localtime > /etc/hardwareclock     # a PC with Windows
echo UTC > /etc/hardwareclock           # a PC with Linux only
```


## 6. Fortnite

1. Menu, Games, **Fortnite**. One click, and wait: the first time it
   downloads Epic's launcher to the Desktop.
2. **Sign in**. Firefox opens for the login, then back to the launcher.
3. **Library**, Fortnite, **Install** (about 32 GB to the stick; no High
   Resolution Textures).
4. **Play**. In the game: Settings, Video, **Window Mode: Fullscreen**.
5. When you finish: close the game, then the launcher, then **Shut Down**
   from the menu, and take the stick out.

Always start it from the menu: it picks the NVIDIA card when there are
two. Do not open the disks of the PC that show on the desktop.

The sign-in stays on the stick, and the stick opens without a password.
Sign out in the launcher before you give it to someone else.

On the next visit to the same PC: firmware, Secure Boot **Enabled**,
start from the stick. The keys are already there.


## 7. Updates

The game updates itself, from the launcher. The system (kernel, driver,
packages) changes only when you build a new image. Do this when
`eac-check` or the game asks for a newer kernel, or when you change
something.

Only a stick written with two equal slots (`EAC_SLOT_B_MB` not set) can
get updates. It keeps the game, the sign-in and the settings.

```
 runs from A  -->  the update is written to B  -->  restart, runs from B
                   (if B does not start, it goes back to A by itself)
```

1. On the build host: `./eac/get-files`, then `su -c "./atomic build"`
   with **2** update image and **3** eac, and the **same**
   `SLOT_MB_DESKTOP` as the stick.
2. Start a PC from the stick, connected to the same network as the build
   host, and get its address with `hostname -I`.
3. On the build host, as your user (root on the stick must accept your
   ssh key, `ROOT_AUTHORIZED_KEYS`):

```sh
./atomic send root@192.168.1.20
```

Pick the newest, `Send it?` **yes**, and at the end `Reboot` **yes**.
After the restart, on the stick as root:

```sh
slack-atomic status
eac-check
```

If the new one has a problem: `slack-atomic rollback` goes back to the
other slot.


## 8. Leave the PC as you found it

Not needed if you will play on this PC again: then set only Secure Boot as
it was, for its own system.

1. Shut Down the stick and take it out.
2. Firmware: **Restore Factory Keys** (skip it if you never cleared the
   keys).
3. Secure Boot as you wrote it down. Check it after the restore: some
   firmware changes it by itself.
4. TPM, IOMMU and boot order as in your photos. Save.
5. Start the PC's own system twice. Same screen resolution, everything as
   before: done.


## 9. When something does not work

**On the PC:**

| What you see | What to do |
|---|---|
| The stick does not start: a signature error, "Security violation" | the PC does not have the keys: section 5 |
| The stick is not in the boot menu | another USB port; firmware: USB Boot Enabled |
| Afterwards the PC's own Linux does not start | firmware: Secure Boot Disabled, or restore (section 8) |
| Its own Linux has a low screen resolution | Secure Boot was left on: set it as it was |

**On the stick:**

| What you see | What to do |
|---|---|
| Black screen | switch the monitor input; with an external NVIDIA card, switch it on before the PC |
| Xfce does not open | Ctrl-Alt-F6, log in as root, `cat /home/slackuser/.cache/eac-desktop.log` |
| The launcher does not open | a terminal, as `slackuser` (not root): `fortnite`, and read the error |
| Anti-cheat errors | as root: `eac-check`, `/etc/rc.d/rc.eac status`, `tail -n 30 /var/log/easyanticheat_eos.log` |
| `rc.eac status` says stopped | as root: `/etc/rc.d/rc.eac start`; if it says `already in use`, first `pkill -f eac-activate` |
| No sound | `ps ax \| grep pipewire`: pipewire, wireplumber and pipewire-pulse should run |
| Which disk does it run from? | `findmnt -no SOURCE /` and `lsblk -o NAME,SIZE,TRAN,MOUNTPOINTS` |


## Never

- Do not update the NVIDIA driver by hand. `./eac/get-files` takes the one
  CachyOS built for.
- Do not sign CachyOS's files with `sbctl`. A second signature makes Easy
  Anti-Cheat refuse them.
- Do not run `sbctl enroll-keys` with `--yes-this-might-brick-my-machine`.
- Do not share `slackware-atomic.conf`, an image you built, or
  `/root/sbctl-backup` of a stick.


## What was tested

- Booting the stick with Secure Boot on, on two UEFI PCs, and enrolling
  the keys on one of them.
- Matches of Fortnite on a PC with an AMD Ryzen CPU and an NVIDIA RTX 3090
  Ti, with the return to the lobby.
- Updates from slot A to B and back, on an internal disk.

**Untested yet:** a PC with AMD graphics only, Intel graphics, laptops
with two graphics cards, restoring factory keys, an update of a stick (only
of an internal disk), long sessions, `eac-setup` option 4 (forget).


## Extra packages

Packages (`.txz`, `.tgz`) in `ImmutableSlack/custom_pkgs/` are installed
into the image after the Slackware packages: `sbctl`, `sbsigntools` and
`minisign` must be there for the eac profile, and you can add your own.
See `ImmutableSlack/custom_pkgs/README.txt`. The Slackware packages of the
image are listed in `eac/packages`.


## The other profiles

`./atomic build` also offers the `minimal` and `desktop` profiles of
slackware-atomic, as they were at commit `14dfb78`: a small server, and a
full Slackware desktop with Plasma. They have nothing of the anti-cheat
parts. The eac profile is the `desktop` builder with its own package list
(`eac/packages`), Xfce on Wayland instead of Plasma, and the parts of
`eac/image.sh`. The documentation of the other two profiles is in
[slackware-atomic](https://forge.slackware.nl/rizitis/slackware-atomic/src/commit/14dfb78babe5f309f244e908dee6b29a382a781a).


## License

BSD 2-Clause for the slackware-atomic parts (`LICENSE`), MIT for `eac/`
(`eac/LICENSE`). See `CREDITS.md`.
