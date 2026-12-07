# README Rebrand Design (Content Filter Fork)

## Goal

Restructure the ScreenGuard README to:

1. **Rebrand it as a fork** — "ScreenGuard by Aditya Krishnan, extended by John Bowman to add the Content Filter" — with the fork's contribution as the headline.
2. **Declutter** it (currently 403 lines).
3. **Make it end-user friendly** — a clear what-it-is → install → use path.

## Context

- This is a fork of `adityakrishnan005-a11y/ScreenGuard` (GPLv3), maintained as `jbowman512/ScreenGuard`.
- The fork's contribution is the **Content Filter** (shipped in PR #2, branch `feat/content-filter`).
- The current README is the upstream's: it leads with an "AI Transparency & Development Disclosure" section, buries the Content Filter as section 5 of 7, and carries the upstream's "ScreenGuard Suite" (Android/TV) vision and v1.2/v1.5 roadmap.

## Confirmed decisions

- **Authorship:** Fork positioning — "ScreenGuard (by Aditya Krishnan), forked & extended by John Bowman — adds the Content Filter." Upstream credited clearly; the fork's contribution is the headline. GPLv3: retain Aditya's copyright in the License section; add John's.
- **AI section:** Remove the big "AI Transparency & Development Disclosure" section. Replace with **one honest line** in an "About this fork" note: the fork's Content Filter was developed with AI assistance; the upstream codebase is unchanged.
- **Screenshots:** Keep **2** — the dashboard hero (`docs/assets/dashboard.png`, exists) and the Content Filter block screen. **Note:** no Content Filter block-screen image exists in the repo yet, so it must be **generated** — render `SiteBlockedScreen` via a Flutter widget/golden test to a PNG (`docs/assets/content_filter_block.png`). Remove the other ~8 existing screenshots.
- **Structure:** Approach A (fork-first restructure).
- **Install:** Option (a) — keep the upstream's per-distro instructions for the base app; add a clear note that the Content Filter is in this fork (build from source) and is not in the upstream package repos.
- **Badges:** Drop version, stars, and LaunchNest badges (they reference the original's releases). Keep License, Platform, and "data-local-only".
- **Roadmap:** Make it the **fork's** roadmap (Content Filter shipped → next: browser companion extension for real tab URLs, list updates/distribution), not the upstream's v1.2/v1.5.
- **ScreenGuard Suite (Android/TV) vision:** Remove from the README; **move to the GitHub wiki** so it is preserved, not deleted.

## Target structure (top → bottom)

1. **Header** — logo + "ScreenGuard — Digital Wellbeing for Linux 🛡️" + a one-line fork tag (e.g. "Fork adding a local, tamper-evident Content Filter."). Badges: License, Platform, data-local-only only.
2. **Intro** — 2–3 sentences: what ScreenGuard is (upstream: Android-style digital wellbeing for Linux) + what this fork adds (the Content Filter).
3. **The Content Filter** (headline) — the fork's contribution. Bullets: local/per-machine (no DNS/proxy/box); two blocklists (pornstar names exact + fuzzy, known-bad domains) plus category word-sets and a whitelist; kiosk block screen (no escape hatch); tamper-evident hash-chained log + checksum-verified lists; deliberate typed decommission; disabled by default. Block-screen screenshot (`docs/assets/content_filter_block.png`, generated). Link to `docs/content-filter.md`.
4. **The rest of ScreenGuard** — a compact list of the upstream features (dashboard & charts, week-by-week history/reports, daily limits & lockout, Focus Mode/Pomodoro, 100% local storage). Dashboard hero screenshot. One line pointing to the upstream project for full details.
5. **Install** — the upstream's per-distro instructions (APT, Copr, openSUSE, Nix, Arch) for the base app, plus a note: the Content Filter is in this fork and is not in the upstream package repos — build from source (below) to get it.
6. **Get Started** — launch → `systemctl --user enable --now screenguard` → enable the GNOME Shell extension (Wayland) → set daily limits / start Focus Mode → enable the Content Filter in Settings → Filter.
7. **Data & Privacy** — local SQLite; opt-out anonymous diagnostics. Tightened.
8. **About this fork** — attribution (ScreenGuard by Aditya Krishnan; this fork by John Bowman adds the Content Filter) + the one AI line.
9. **Building from source** — kept (this is how you get the fork's Content Filter today).
10. **Roadmap** — the fork's roadmap: Content Filter shipped (link to `docs/content-filter.md`); next: browser companion extension (real tab URLs), list updates/distribution.
11. **FAQ** — keep the end-user entries (GNOME/Wayland "unknown", non-GNOME Wayland, daemon not running, reset/move data, updates, report bugs).
12. **Contributing** — adapted for the fork.
13. **License & Author** — GPLv3; retain Aditya's copyright and add John's.

## Cut / moved

- **ScreenGuard Suite (Android/TV) vision** → moved to the GitHub wiki (preserved, not deleted).
- Big AI-disclosure section → one line in "About this fork".
- 8 of ~10 screenshots → removed.
- Version / stars / LaunchNest badges → removed.
- Upstream roadmap (v1.2 UI refresh, v1.5 C port) → replaced with the fork's roadmap.

## Out of scope

- No changes to app code or to the content of `docs/content-filter.md`.
- No new package repos / distribution for the fork (install still points to the upstream repos for the base app).
- Not building the browser companion extension (roadmap item only).
- Wiki edits are limited to adding the moved "ScreenGuard Suite" section.

**In scope (clarification):** generating `docs/assets/content_filter_block.png` by rendering `SiteBlockedScreen` in a Flutter widget/golden test is part of this work (a test asset, not app code).

## Success criteria

- The README is fork-forward: a reader sees in the first screen that this is a fork adding the Content Filter.
- A new user can go what-it-is → install → get started without wading through upstream-only content.
- No misleading claims: the AI line is honest; the install note is accurate (Content Filter not in upstream repos); authorship credits both Aditya and John.
- GPLv3 attribution is intact (Aditya's copyright retained).
- Shorter than the current 403 lines (target ~150–200).
- The ScreenGuard Suite content is preserved in the wiki.
