# ups v2 — Architecture & Implementation Plan (M0)

## 1. Stack Selection & Rationale

**Chosen Stack:** Modular **Bash 5+** source tree (`src/`) compiled into a single self-contained executable (`ups`) via `scripts/build.sh`, paired with a **Python 3 standard-library PTY & mock-sandbox test harness** (`tests/`).

### Why this stack?
1. **True Single-File SFTP Installation (Zero Runtime Dependencies):**
   - `install -m 755 ups /usr/local/bin/ups` works immediately on any fresh Ubuntu 22.04 or 24.04 VPS (both `amd64` and `arm64`) without downloading Go/Rust toolchains or Python pip packages.
2. **Instant Startup & Low Footprint (< 25 ms):**
   - Crucial for mobile SSH (Termius) and shell prompt rendering (`ups prompt` runs in < 20 ms).
3. **Clean Separation of Core & UI:**
   - Source is split into clean modules in `src/` (UI strings, themes, core actions, TUI engine, workspace manager, continuity/export, apps/Caddy, multi-user profiles, and safety/journal/doctor) and bundled into the single `ups` artifact with zero comments and strict symbol enforcement.
4. **Testable in Offline / Sandboxed Environments:**
   - Every system call (`apt-get`, `systemctl`, `ufw`, `sshd`, `useradd`, `tmux`, `curl`, etc.) is routed through an interceptable execution layer supporting `--dry-run`, `--yes`, journal recording (`/var/lib/ups/journal`), and sandboxed test roots (`UPS_ROOT`, `UPS_MOCK_BIN`) so all destructive operations and Ubuntu 22.04/24.04 behaviors can be tested safely without mutating the host machine.

---

## 2. Module Structure

```text
/root/ups/
├── ARCHITECTURE.md          # M0 architecture & design document
├── README.md                # Semi-formal English user documentation (M6)
├── install.sh               # Checksum-verified installer script (M6)
├── scripts/
│   └── build.sh             # Concatenates src/* into single-file ./ups & verifies constraints
├── src/
│   ├── 00_header.sh         # Shebang, strict flags, globals, environment & sandbox paths
│   ├── 01_i18n.sh           # Centralized semi-formal English UI strings & catalog metadata
│   ├── 02_themes.sh         # 3 monochrome + 1 soft-color theme, NO_COLOR & OSC52 clipboard
│   ├── 03_core.sh           # Logging, spinner, dry-run/yes flags, journal, command runner
│   ├── 04_v1_cmds.sh        # All v1 parity commands (setup, tools, node..agents, ssh..about)
│   ├── 05_ui_kit.sh         # Shared UI kit: rounded panels, rows, bars, selection bar, ASCII fallback
│   ├── 05_workspace.sh      # Pillar A: Workspaces (new, go, session mgr, agent launcher, auto-attach)
│   ├── 06_palette_tui.sh    # Pillar B: framed dashboard TUI engine, category tabs, `/` fuzzy palette, `?` help
│   ├── 07_shell_exp.sh      # Pillar C: Fast prompt, comfort pack, Reversible .bashrc/.inputrc blocks, pager
│   ├── 08_continuity.sh     # Pillar D: export (with secret scanner), restore/bootstrap, expiry timer, cron/systemd backup
│   ├── 09_apps.sh           # Pillar E: ups app (systemd service manager, logs, health) + Caddy HTTPS proxy
│   ├── 10_managed_users.sh  # Pillar F core: managed users (key/password, cgroup limits, expiry, lock, sweep, share, remove)
│   ├── 10_managed_users_ui.sh # Pillar F UI: status cards, usage bars, user menu and detail screen
│   ├── 11_safety.sh         # Pillar G: ups undo (journal rollback) & ups doctor (CRLF, PATH, perms, SSH, disk)
│   └── 99_main.sh           # CLI router, flag parser (--dry-run, --yes, --theme), auto-sudo, entrypoint
├── ups                      # Built single-file executable (ready for /usr/local/bin/ups)
└── tests/
    ├── run_tests.py         # Full test suite runner
    ├── test_constraints.py  # Hard rules: zero comments, zero emojis, lowercase `ups`
    ├── test_pty_ui.py       # Real PTY tests at 40x30 and 40x14 (navigation, palette `/`, `?`, Esc, Ctrl+C)
    ├── test_v1_parity.py    # Automated tests for all v1 commands under simulated Ubuntu 22.04 & 24.04
    ├── test_ui_layout.py    # Framed UI: fit at every size, tabs, scroll, ASCII fallback
    ├── test_managed_users.py # Managed user lifecycle, safety rules, 40x14 PTY menu
    ├── test_pillars.py      # M2–M5 tests (workspaces, shell comfort diff, export/restore secrets, app, user, doctor, undo)
    └── test_release.py      # M6 tests (checksum verification, install.sh, selfupdate)
```

---

## 3. Key Risks & Mitigations

1. ** narrow Mobile Viewport (40 cols × 12–15 rows with keyboard up):**
   - *Mitigation:* Dynamic viewport pagination in `choose()`. When terminal height is <= 16 rows, compact the header to 2 lines, paginate menu items into a sliding window, and keep descriptions concise so zero lines wrap off-screen.
2. **Host Machine Safety During Testing:**
   - *Mitigation:* All file paths (`/etc`, `/var/log`, `/var/lib/ups`, `/home`) and system binaries honor `UPS_STATE_DIR`, `UPS_ETC_DIR`, and `PATH` shims during tests. No host configs are touched.
3. **Strict Hard Constraints (No Comments, No Emojis, Lowercase `ups`):**
   - *Mitigation:* Automated AST/regex linter in `tests/test_constraints.py` inspects every code and script file to reject `#` comments (except line 1 `#!/usr/bin/env bash`), disallowed Unicode/emoji codepoints, and uppercase `UPS` in user-facing strings.
