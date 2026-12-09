# Content Filter

The Content Filter blocks visits to known-bad domains and explicit search terms, enforced locally on your machine. It is a per-machine, self-contained feature: no DNS server, no forward proxy, no always-on box, and nothing leaves your computer. It is **disabled by default** — you opt in from **Settings → Filter**.

> **Design note.** This is a personal accountability tool, not a network appliance. It works from the signals a desktop app can actually see on Wayland/X11 (browser window titles), it is deliberately hard to *quietly* disable, and it keeps a tamper-evident record of what it blocked.

## How detection works

On Wayland and X11 a desktop app cannot read a browser's active URL without a browser extension. ScreenGuard therefore works from **window titles**, which the tracking daemon already captures every 3 seconds. Each title is parsed into three signals:

- **Domain** — when the title carries one (e.g. `Welcome — bad.example`). File-name lookalikes (`report-2024.pdf`) and version numbers are rejected.
- **Search query** — read from search-engine title formats (`riley re id - Google Search`, `… - Startpage`).
- **Title text** — the cleaned title, used for category-word matching.

A browser companion extension (real tab URLs) is planned as a fidelity upgrade; title-based detection is what ships in Phase 1.

## What it blocks

Matching runs in a fixed priority order; the first rule that fires wins and is recorded in the history log.

| Priority | Signal | Rule |
| --- | --- | --- |
| 1 | Domain is in the known-bad-domain list | `domain_block` |
| 2 | Search query matches a pornstar name (exact) | `pornstar_exact` |
| 3 | Search query matches a pornstar name (fuzzy) | `pornstar_fuzzy` |
| 4 | Query or title hits the explicit word-set | `category_explicit` |
| 5 | Nudity + person words together | `category_nudity_person` |
| 6 | Sexual-intent + person words together | `category_sexual_person` |
| 7 | Nudity + sexual-intent words together | `category_nudity_sexual` |

- **Domain list** — a blocklist of known-bad domains, consulted only when a domain is present in the title.
- **Pornstar names** — compared after normalization (lowercased, non-alphanumerics stripped), so `riley re id`, `Riley-Reid`, and `rilei reid` all resolve to the same entry. Fuzzy matching tolerates a single-character edit (Levenshtein distance ≤ 1) behind a length prefilter.
- **Category word-sets** — four tunable sets (`EXPLICIT`, `NUDITY`, `PERSON`, `SEXUAL_INTENT`). A single explicit word blocks on its own; the other sets require a combination (for example nudity + person) to avoid false positives on innocent titles.
- **Whitelist** — normalized exact-match terms that short-circuit every rule (for example `nakedeye`, `hotcoffee`, `sexeducation`).

The matching core is pure — no I/O in the decision functions — so the entire decision logic is unit-testable offline.

## Enforcement

When a match is detected in a browser window:

1. The active window is **minimized**.
2. A critical **"Site Blocked"** desktop notification is shown.
3. ScreenGuard relaunches itself as a full-screen **kiosk overlay** (`--site-blocked=`) that names the matched term and the rule that fired.

The overlay has **no "add time" escape hatch** and no close-app action. The only ways out are to navigate away in the browser — the daemon stops relaunching once the title stops matching, at most once per 5 seconds per app — or to return to the dashboard.

## Tamper-evident history

Every filter action is written to a **hash-chained, append-only** `filter_events` table in the local database. Each row carries the SHA-256 hash of the previous row (the first row chains from a fixed genesis value). Because verification anchors at the oldest retained row, the chain detects edits to any retained row, and deletions or reordering of any row after the head — but not head-truncation (deleting the oldest rows) or a full wipe of the table. That is the inherent trade-off of keeping the chain intact across log pruning.

| Kind | Meaning |
| --- | --- |
| `block` | A site or search was blocked (app, domain, rule, matched term, title). |
| `list_check` | Lists were loaded at startup (name and domain counts). |
| `tamper` | A list checksum mismatch or a broken chain was detected. |
| `decommission` | The filter was deliberately decommissioned. **Permanent** — never pruned. |

- **Chain verification** runs at daemon startup. A broken chain records a `tamper` row and is surfaced in **Settings → Filter** as `History chain: BROKEN`.
- **Integrity checksums.** The list files are SHA-256 checksummed at load and re-verified every 2 hours. A mismatch records a `tamper` row and is surfaced as `Integrity: FAILED`.
- **Retention.** `block`, `list_check`, and `tamper` rows are kept for 90 days; `decommission` rows are permanent.
- **Storage twin.** The C store worker (`src/store.c`) mirrors the table and the write path byte-for-byte — same hash — so the chain stays intact no matter which writer appends a row.

The goal is not to make tampering impossible; it is to make *quiet* tampering detectable. Killing the daemon to stop the filter leaves no record that the filter was stopped; decommissioning it the proper way leaves a permanent record.

## List files & distribution

The filter reads four artifacts from its lists directory (package installs use `/usr/share/screenguard/lists`):

| File | Format | Source |
| --- | --- | --- |
| `categories.json` | JSON word-sets | In-repo (`lists/`), committed |
| `whitelist.txt` | One normalized term per line | In-repo (`lists/`), committed |
| `pornstars.db` | SQLite | Fetched at build time |
| `domains.db` | SQLite | Fetched at build time |

The small curated files live in the repository. `lists/domains.seed.txt` is the committed seed for the domain blocklist. The two large `.db` files are **gitignored** and fetched at build time from the public `screenguard-lists` data repository by `tools/fetch_lists.sh`, which verifies each file's SHA-256 against a `CHECKSUMS` manifest before use — a checksum failure aborts the build.

**There are no runtime network calls.** The only fetch in the entire feature is the build-time list download; once installed, the filter works fully offline.

## Reliability

The daemon pings systemd every 30 seconds through a small C helper (`screenguard-sd-notify`). With `WatchdogSec=90` in the unit file, a wedged, OOM-killed, or `SIGKILL`ed daemon is restarted by systemd within about 90 seconds — a guarantee `Restart=` alone cannot provide for a killed process.

## Enabling & decommissioning

- **Disabled by default.** Turn it on in **Settings → Filter**.
- **List status** on the same tab shows the loaded name/domain counts, `Integrity: OK` / `FAILED`, and `History chain: intact` / `BROKEN`.
- **Decommission** is a deliberate, typed-confirmation action in the Filter danger zone. It disables the filter and writes a **permanent** `decommission` row to the local history. It does not delete the history.

## Privacy

- All matching, storage, and enforcement happen **locally**. No queries, titles, domains, or history leave the machine.
- The filter makes **no network calls** at runtime.
- The history log is local and tamper-evident — it is not a cloud service.

## Development

```bash
# Fetch the list binaries (public data repo) and verify their checksums
tools/fetch_lists.sh

# Compile the systemd watchdog helper
cc -O2 -Wall -Wextra -std=c99 -o build/linux/x64/release/bundle/screenguard-sd-notify src/sd_notify.c
```

The matching core (`lib/services/filter/list_engine.dart`), title parser (`title_parser.dart`), hash chain (`filter_events.dart`), and orchestrator (`filter_service.dart`) are covered by offline unit tests. Run them with `flutter test`.
