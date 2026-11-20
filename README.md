# ups — ur personal shell (v2.0.0)

`ups` is a mobile-first shell, workspace manager, and server toolkit designed for Ubuntu 22.04 and 24.04 servers accessed over SSH (such as Termius on a smartphone). It turns a fresh VPS into a resilient coding environment for **Antigravity CLI (`agy`)** and **Claude Code (`claude`)** in minutes.

---

## Key Features

- **Mobile-First TUI (40×14 Ready):** Works comfortably on narrow phone screens even with the on-screen keyboard open. Single-key navigation (`1-9`, `↑/↓`, `j/k`, `/` fuzzy palette, `?` shortcuts, `0/q/Esc` back) with zero reliance on `Ctrl` or `Alt` key chords.
- **Workspaces & Agents (Pilar A):** `ups new <name>` and `ups go [name]` manage project folders, persistent `tmux` sessions, and coding agents (`agy` or `claude`) so mobile network drops never interrupt active tasks.
- **Framed Dashboard UI:** Rounded panels with a live RAM/disk header, icon tabs for every category (`←/→` or `h/l` to switch), a highlighted selection bar, scroll indicators, and selection that is remembered when you go back. Layout adapts from 30x10 up to wide screens and never scrolls the frame off a short phone display. The `mono-classic` theme (or `UPS_ASCII=1`) switches the borders to plain ASCII.
- **Fuzzy Command Palette (Pilar B):** Press `/` in the menu or run `ups / <query>` to search across all commands, workspaces, and installed skills.
- **Reversible Shell Experience (Pilar C):** Fast status prompt (< 50 ms), helpful aliases, bracketed paste, OSC52 mobile clipboard integration (`ups copy`), and 4 visual themes (`soft`, `mono-high`, `mono-dim`, `mono-classic`) without requiring Nerd Fonts.
- **Server Continuity & Portability (Pilar D):** `ups export` bundles your tool manifest, managed dotfiles, skills, and workspace definitions while automatically scanning and excluding secrets (`.env`, private keys, tokens) by default. `ups restore` (and `ups bootstrap`) reconstructs your setup on a new server with `--dry-run` preview support. Includes optional server expiry reminders (`ups expiry`) and scheduled systemd backups (`ups schedbackup`).
- **Apps & Automatic HTTPS (Pilar E):** `ups app` registers projects as auto-restarting `systemd` services, and `ups proxy` configures Caddy for automatic HTTPS reverse proxying.
- **Managed Users (Pilar F):** `ups user` manages restricted, non-sudo users for people who share your server. Login by SSH key (default) or password with forced change at first login. Limits are enforced by systemd cgroups (`MemoryMax`, `MemoryHigh`, `CPUQuota`, `TasksMax`) and applied to running sessions. Card-style list with live RAM, process, disk, and session usage; per-user screen to share an access card, extend, edit limits, lock, end sessions, add keys, or remove (home is archived first). Optional daily timer sweeps expired users. Only users created by `ups user` can be changed or removed. Registries from earlier prototype layouts are migrated automatically on first run.
- **Safety Journal & Diagnostics (Pilar G):** Every configuration change is recorded in `/var/lib/ups/journal` and can be rolled back with `ups undo`. `ups doctor` detects and fixes CRLF line endings, missing `~/.local/bin` in `PATH`, and insecure SSH permissions.

---

## Installation

### Option 1: Single-File SFTP Upload (Recommended for Mobile)
Upload `ups` to your server via Termius SFTP and run:
```bash
sudo install -m 755 ups /usr/local/bin/ups
```

### Option 2: Checksum-Verified Installer Script
```bash
UPS_REPO="owner/ups" bash install.sh
```

---

## Quick Start Commands

```bash
ups                        # Open interactive mobile-friendly menu
ups new my-app             # Create workspace folder, tmux session, and launch agent
ups go                     # Resume last workspace or choose from active sessions
ups / docker               # Fuzzy-search and run a command or workspace
ups shell install          # Enable fast prompt, aliases, and bracketed paste
ups export                 # Export portable environment (scans & excludes secrets)
ups restore --dry-run      # Preview restoration plan on a new server
ups app add                # Register a project as a systemd service
ups user                   # Managed user cards and manager (add, share, extend, lock, remove)
ups user add bob --key "ssh-ed25519 AAAA..." --exp 2026-12-31
ups user share bob         # Access card to send to the user
ups doctor --fix           # Diagnose and repair CRLF, PATH, and SSH permissions
ups undo                   # Roll back the last recorded system configuration change
```

---

## Global Flags

- `--dry-run` (`-n`): Print every system command or file modification that would occur without executing it.
- `--yes` (`-y`): Automatically confirm prompts for non-interactive execution.
- `--no-anim`: Disable intro and spinner animations (or export `UPS_NOANIM=1`).
- `--theme <soft|mono-high|mono-dim|mono-classic>`: Override the active color theme (respects `NO_COLOR`).

---

## Running the Test Suite

```bash
./scripts/build.sh
python3 ./tests/run_tests.py
```
