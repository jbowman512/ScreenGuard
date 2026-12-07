<div align="center">

<img src="assets/icons/256x256/screenguard.png" alt="ScreenGuard logo" width="96"/>

# ScreenGuard — Digital Wellbeing for Linux 🛡️
**Screen Time Tracking, Daily App Limits, Focus Mode & a tamper-evident Content Filter**

*A fork of [ScreenGuard](https://github.com/adityakrishnan005-a11y/ScreenGuard) adding a local, per-machine **Content Filter**.*

[![License](https://img.shields.io/github/license/adityakrishnan005-a11y/ScreenGuard?color=teal)](LICENSE)
![Platform](https://img.shields.io/badge/platform-Linux%20%C2%B7%20Wayland%20%C2%B7%20X11-teal)
![Local](https://img.shields.io/badge/data-local%20only-teal)

</div>

**ScreenGuard** is an open-source, privacy-first desktop application built in Flutter for Linux. It brings active **Android-style Digital Wellbeing**, **Daily App Limit Lockouts**, and **Focus Mode** to the Linux desktop.

**This fork** adds a **Content Filter**: a per-machine, tamper-evident blocklist that detects explicit content in browser window titles and enforces a full-screen block. It is **disabled by default**.

> **Desktop Environment & Display Server Support**
> * **X11 Desktops**: Fully supported out-of-the-box across **ALL X11 desktop environments** (GNOME X11, KDE X11, XFCE, MATE, Cinnamon, LXQt, i3, Openbox, etc.).
> * **Wayland Desktops**: Currently supported natively on **GNOME Wayland** (Fedora, Ubuntu, Debian, Arch GNOME) via the native ScreenGuard GNOME Shell Extension. *(Support for KDE Plasma Wayland and Hyprland/Sway is planned for upcoming releases).*

---

## The Content Filter

The headline feature of this fork. It runs entirely on your machine — no DNS server, no forward proxy, no always-on box.

* **Local, per-machine filtering** — blocks visits to known-bad domains and explicit search terms directly on your machine.
* **Two bundled blocklists** — a pornstar-name list (exact + fuzzy match, so "riley re id" / "rilei reid" / "riley-reid" all match) and a known-bad-domain list, plus tunable category word-sets and a whitelist.
* **Kiosk block screen** — when a match is detected in a browser window, the window is minimized and a full-screen "Site Blocked" overlay is shown (no "add time" escape hatch). Navigate away and it stops returning.
* **Tamper-evident history** — every block, integrity check, and decommission is written to a hash-chained log. Deleting or rewriting history breaks the chain; list files are checksum-verified at startup and every 2 hours.
* **Deliberate decommission** — the Settings → Filter danger zone disables the filter only through a typed-confirmation flow that writes a permanent record to the local history.
* **Disabled by default** — turn it on in Settings → Filter.

![Content Filter — Site Blocked](docs/assets/content_filter_block.png)

*The kiosk block screen shown when a match is detected.*

> Detection works from browser window titles (the only signal available on Wayland/X11 without a browser extension): search queries are read from search-engine title formats, domains when the title carries one, and category words from page titles. A browser companion extension (real tab URLs) is planned as a fidelity upgrade.

*Full details: [docs/content-filter.md](docs/content-filter.md).*

---

## The rest of ScreenGuard

Everything else is the upstream project, unchanged:

* **Digital Wellbeing Dashboard** — today's screen time, 30-day totals, an interactive weekly bar chart, and a per-app breakdown.
* **History, Reports & Per-App Detail** — week-by-week history, 30-day trends, and per-app pages.
* **Daily App Time Limits & Lockout** — per-app daily quotas with a 90% warning and a 100% lockout screen.
* **Focus Mode** — a Pomodoro timer with a distraction blocker.
* **100% Private & Local Storage** — all data stays in a local SQLite database.

![ScreenGuard Dashboard](docs/assets/dashboard.png)

*Dashboard overview. Full feature details live in the [upstream project](https://github.com/adityakrishnan005-a11y/ScreenGuard).*

---

## Installation

The base app installs from the upstream package repositories. **The Content Filter is in this fork and is not in those repositories** — to get it, [build from source](#building-from-source-developers).

### Ubuntu / Debian / Zorin OS / Linux Mint / Pop!_OS

**Option A — APT repository (recommended, receives updates):**
```bash
sudo wget -O /usr/share/keyrings/screenguard.asc https://adityakrishnan005-a11y.github.io/ScreenGuard/apt/key.asc
echo "deb [signed-by=/usr/share/keyrings/screenguard.asc] https://adityakrishnan005-a11y.github.io/ScreenGuard/apt apt main" | sudo tee /etc/apt/sources.list.d/screenguard.list
sudo apt update && sudo apt install screenguard
```

**Option B — standalone `.deb`:**
```bash
wget https://github.com/adityakrishnan005-a11y/ScreenGuard/releases/download/v1.1.2/screenguard_1.1.2_amd64.deb && sudo apt install ./screenguard_1.1.2_amd64.deb -y
```

### Fedora / RHEL / Rocky Linux (Copr)
```bash
sudo dnf copr enable the-amibivert/screenguard
sudo dnf install screenguard
```

### openSUSE (Tumbleweed / Leap 15.6 / Leap 16.0)

One-click install (pick your release on the page):
[software.opensuse.org → screenguard](https://software.opensuse.org/download.html?project=home%3AAditya_K295&package=screenguard)

Or via the terminal (Tumbleweed shown — swap `openSUSE_Tumbleweed` for `openSUSE_Leap_16.0` or `openSUSE_Leap_15.6` on Leap):
```bash
sudo zypper addrepo https://download.opensuse.org/repositories/home:/Aditya_K295/openSUSE_Tumbleweed/home:Aditya_K295.repo
sudo zypper refresh && sudo zypper install screenguard
```
> Package builds are hosted on the [Open Build Service](https://build.opensuse.org/package/show/home:Aditya_K295/screenguard); a move into the official openSUSE distribution is planned.

### NixOS / Nix (nixpkgs)

ScreenGuard is officially submitted to upstream nixpkgs ([PR #584824](https://github.com/NixOS/nixpkgs/pull/584824)). Until it merges, Nix users can test the package directly from the PR branch:
```bash
nix-shell -E 'let pkgs = import (fetchTarball "https://github.com/adityakrishnan005-a11y/nixpkgs/archive/screenguard.tar.gz") {}; in pkgs.screenguard'
```
After merge: `nix profile install nixpkgs#screenguard` or `environment.systemPackages = [ pkgs.screenguard ];`.

### Arch Linux / Manjaro (custom repository)

> The AUR package is coming soon (AUR account registration is temporarily suspended). Until then, use our signed custom repository:

```bash
# 1. Import & locally trust the signing key
curl -fsSL https://adityakrishnan005-a11y.github.io/ScreenGuard/arch/key.asc -o /tmp/screenguard.asc
sudo pacman-key --add /tmp/screenguard.asc
sudo pacman-key --lsign-key 5E851C89E39A8FD573BF40EAEC671823CA28A37E

# 2. Append the repository to /etc/pacman.conf:
#    [screenguard]
#    Server = https://adityakrishnan005-a11y.github.io/ScreenGuard/arch/$arch
#    SigLevel = Required DatabaseRequired TrustedOnly

# 3. Install
sudo pacman -Sy && sudo pacman -S screenguard
```

---

## Getting Started

1. **Launch ScreenGuard** from your applications menu (or run `screenguard` in a terminal).
2. **Start the tracking daemon** (runs in the background and auto-starts on login):
   ```bash
   systemctl --user enable --now screenguard
   systemctl --user status screenguard   # verify it is active
   ```
3. **GNOME Wayland — enable the Shell extension** so ScreenGuard can read the active window:
   ```bash
   gnome-extensions enable screenguard@screenguard.app
   ```
   - On **Debian/Ubuntu/Fedora** the package post-install step enables AT-SPI accessibility and copies the extension for you.
   - On **Arch**, run `sudo /usr/share/screenguard/enable_fedora_a11y.sh` once, then enable the extension.
4. Open the dashboard to set **daily app limits** and start a **Focus Mode** session.
5. **Enable the Content Filter** in **Settings → Filter** (disabled by default).

> **X11 sessions (KDE X11, XFCE, etc.)**: tracking works out-of-the-box via `xprop`/`xdotool` (install `xdotool`, `xorg-xprop`, and optionally `xprintidle` for idle detection). Native Wayland on non-GNOME compositors is not yet supported — use an X11 session there.

---

## Data & Privacy

* All session data is stored **locally** in a SQLite database at `~/.local/share/screenguard/usage.db` (WAL mode). Screen-time data, app names, window titles, and URLs never leave your machine.
* **Anonymous diagnostics are on by default and can be turned off.** ScreenGuard sends crash traces and one "active install" ping per day to Sentry. The ping contains a random install ID, the ScreenGuard version, distribution/desktop environment, display server, and build channel. The payload contains no screen-time data, app names, window titles, URLs, file names, usernames, machine identifiers, or IP address. Disable in **Settings → Diagnostics → Send Anonymous Diagnostics**.

---

## About this fork

**ScreenGuard** is created and maintained by **Aditya Krishnan**. This fork, by **John Bowman**, adds the Content Filter described above; the upstream codebase is otherwise unchanged.

*The Content Filter in this fork was developed with AI assistance. The upstream ScreenGuard codebase is unchanged.*

---

## Building from Source (Developers)

If you prefer to clone the repository and build the binaries yourself:

```bash
# 1. Clone the repository
git clone https://github.com/adityakrishnan005-a11y/ScreenGuard.git
cd ScreenGuard

# 2. Install dependencies & build release bundle
flutter pub get
flutter build linux --release

# 3. Compile the background tracking daemon
dart compile exe bin/daemon.dart -o build/linux/x64/release/bundle/screenguard-daemon

# 4. (Optional) Compile the small C helpers
cc -O2 -Wall -Wextra -std=c99 -o build/linux/x64/release/bundle/screenguard-sd-notify src/sd_notify.c

# 5. (Optional) Fetch the Content Filter list binaries (public data repo)
tools/fetch_lists.sh

# 6. (Optional) Create .deb and .rpm packages
nfpm package -f packaging/nfpm.deb.yaml -t dist/screenguard_1.1.2_amd64.deb
nfpm package -f packaging/nfpm.rpm.yaml -t dist/screenguard-1.1.2-1.x86_64.rpm
```

---

## Roadmap

**Shipped: Content Filter.** Explicit-content blocking is implemented and documented in [docs/content-filter.md](docs/content-filter.md). It is disabled by default — enable it in Settings → Filter.

Next for this fork:

- **Browser companion extension** — read real tab URLs (not just window titles) for higher-fidelity detection.
- **List updates & distribution** — a public `screenguard-lists` data repo with checksummed blocklist updates.

The upstream project's own roadmap (UI refresh, C daemon port, and more) continues in the [upstream repository](https://github.com/adityakrishnan005-a11y/ScreenGuard).

---

## FAQ

**Tracking shows "unknown" on GNOME / Wayland?**
Ensure the ScreenGuard GNOME Shell extension is enabled (`gnome-extensions enable screenguard@screenguard.app`) and toolkit-accessibility is on. For sandboxed **Flatpak** apps, AT-SPI access must be granted — the Debian/Ubuntu/Fedora post-install script does this automatically, but if you installed via a method that skips post-install (e.g. Arch) or use user Flatpaks, re-run `sudo /usr/share/screenguard/enable_fedora_a11y.sh`.

**Nothing is tracked on KDE Plasma Wayland / Sway / Hyprland?**
Native Wayland tracking is currently only available on **GNOME Wayland**. For KDE and other compositors, log into an **X11 session** (e.g. Plasma X11), where ScreenGuard tracks via `xprop`/`xdotool`.

**The daemon isn't running.**
Check `systemctl --user status screenguard`. If inactive, run `systemctl --user enable --now screenguard`. Note it requires an active graphical session (`graphical-session.target`), so it only starts once you're logged in.

**How do I reset or move my data?**
Stop the daemon (`systemctl --user stop screenguard`), then delete `~/.local/share/screenguard/usage.db*` and relaunch to start fresh.

**How do I update ScreenGuard?**
Use your package manager — APT, DNF (Copr), and the Arch repo all deliver updates. Or download the latest release asset from the [releases page](https://github.com/adityakrishnan005-a11y/ScreenGuard/releases).

**Where do I report bugs?**
Open a [GitHub Issue](https://github.com/adityakrishnan005-a11y/ScreenGuard/issues). For **X11** problems, please attach a screenshot/video and your desktop environment + version so we can reproduce it.

---

## Contributing

Contributions are warmly welcomed! ScreenGuard is built by and for the Linux community.

Whether you want to:
* **Report a bug** or suggest a feature via GitHub Issues *(for X11 issue reports, please attach screenshot or video proof along with your DE name and version)*.
* **Help package ScreenGuard** for more distributions — openSUSE (OBS), NixOS (nixpkgs), or Gentoo (GURU).
* **Translate ScreenGuard** into new languages.
* **Submit Code / PRs**: Check out open issues and submit a Pull Request!

### How to Contribute
1. Fork the repository.
2. Create a new feature branch (`git checkout -b feature/amazing-feature`).
3. Commit your changes (`git commit -m 'Add amazing feature'`).
4. Push to the branch (`git push origin feature/amazing-feature`).
5. Open a Pull Request!

---

## License & Author

**ScreenGuard** is created and maintained by **Aditya Krishnan** ([aditya.krishnan005@gmail.com](mailto:aditya.krishnan005@gmail.com)).
This fork and its Content Filter are by **John Bowman**.

Distributed under the [GNU General Public License v3.0 (GPLv3)](LICENSE).
