#!/usr/bin/env bash

base_pkgs(){
  apt_in ca-certificates curl wget gnupg lsb-release apt-transport-https \
    git nano vim unzip zip tar rsync jq tree \
    htop btop ncdu sysstat iotop nload vnstat \
    dnsutils net-tools iproute2 whois \
    tmux screen build-essential pkg-config \
    software-properties-common needrestart
}

setup_firewall(){
  need_root || return 1
  apt_in ufw fail2ban || return 1
  local sshport
  sshport=$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}')
  sshport="${sshport:-22}"
  run_cmd ufw default deny incoming
  run_cmd ufw default allow outgoing
  run_cmd ufw allow "${sshport}/tcp"
  run_cmd ufw --force enable
  local f2b_dir="${UPS_ETC_DIR}/fail2ban/jail.d"
  local f2b_conf="${f2b_dir}/ups.local"
  if (( UPS_DRY_RUN == 0 )); then
    mkdir -p "$f2b_dir"
    backup_file_for_undo "$f2b_conf" "configure-fail2ban"
    cat > "$f2b_conf" <<'EOF'
[sshd]
enabled = true
maxretry = 5
bantime = 1h
EOF
  else
    say "${MSG_DRY_RUN_PREFIX} write $f2b_conf"
  fi
  spin "Enabling Fail2ban service" systemctl enable --now fail2ban
  spin "Restarting Fail2ban service" systemctl restart fail2ban
  ok "UFW enabled (SSH port ${sshport}/tcp allowed) and Fail2ban is active."
}

cmd_setup(){
  need_root || return 1
  check_os
  say "Initial server setup wizard. Confirm each step with y or n."
  confirm "Update and upgrade system packages?" && cmd_update
  confirm "Install essential base packages (git, tmux, htop, curl, etc.)?" && base_pkgs
  if confirm "Set system timezone to Asia/Jakarta?"; then
    run_cmd timedatectl set-timezone Asia/Jakarta && ok "Timezone set to Asia/Jakarta."
  fi
  confirm "Install Python 3 + pip + venv + pipx?" && cmd_python
  confirm "Install Node.js 22 LTS?" && cmd_node
  confirm "Install Docker + Compose plugin?" && cmd_docker
  confirm "Install Git, GitHub CLI, and Git LFS?" && cmd_git
  confirm "Install PHP + Composer?" && cmd_php
  confirm "Install Java JDK?" && cmd_java
  confirm "Enable UFW firewall and Fail2ban?" && setup_firewall
  confirm "Enable automatic security updates?" && cmd_secupdates
  confirm "Install mobile-friendly tmux configuration?" && cmd_tmuxconf
  if (( UPS_YES == 0 )); then
    confirm "Create a new standard user account?" && cmd_useradd
  fi
  echo
  [[ -f "${UPS_VAR_DIR}/run/reboot-required" ]] && warn "A system reboot is required to complete pending updates."
  ok "Initial setup wizard finished."
}

cmd_update(){
  need_root || return 1
  apt_up && \
    spin "Upgrading installed packages" apt-get upgrade -y -o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef && \
    spin "Removing unused packages" apt-get autoremove -y
  [[ -f "${UPS_VAR_DIR}/run/reboot-required" ]] && warn "A system reboot is required to complete updates."
  return 0
}

node_repo(){
  install -d -m 0755 "${UPS_ETC_DIR}/apt/keyrings"
  curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor --yes -o "${UPS_ETC_DIR}/apt/keyrings/nodesource.gpg" || return 1
  chmod a+r "${UPS_ETC_DIR}/apt/keyrings/nodesource.gpg"
  mkdir -p "${UPS_ETC_DIR}/apt/sources.list.d"
  echo "deb [signed-by=${UPS_ETC_DIR}/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" > "${UPS_ETC_DIR}/apt/sources.list.d/nodesource.list"
}

cmd_node(){
  need_root || return 1
  apt_up || return 1
  apt_in ca-certificates curl gnupg || return 1
  spin "Configuring NodeSource Node.js 22 repository" node_repo || return 1
  apt_up || return 1
  apt_in nodejs && { run_cmd node --version; run_cmd npm --version; }
}

cmd_python(){
  need_root || return 1
  apt_up
  apt_in python3 python3-pip python3-venv python3-dev pipx build-essential
  run_cmd python3 --version
}

docker_repo(){
  local codename osf="${UPS_OS_RELEASE:-${UPS_ETC_DIR}/os-release}"
  codename=$(. "$osf" 2>/dev/null; echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-jammy}}")
  install -m 0755 -d "${UPS_ETC_DIR}/apt/keyrings"
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor --yes -o "${UPS_ETC_DIR}/apt/keyrings/docker.gpg" || return 1
  chmod a+r "${UPS_ETC_DIR}/apt/keyrings/docker.gpg"
  mkdir -p "${UPS_ETC_DIR}/apt/sources.list.d"
  echo "deb [arch=$(dpkg --print-architecture) signed-by=${UPS_ETC_DIR}/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${codename} stable" > "${UPS_ETC_DIR}/apt/sources.list.d/docker.list"
}

cmd_docker(){
  need_root || return 1
  apt_up || return 1
  apt_in ca-certificates curl gnupg || return 1
  spin "Configuring official Docker repository" docker_repo || return 1
  apt_up || return 1
  apt_in docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || return 1
  spin "Enabling Docker service" systemctl enable --now docker
  run_cmd docker --version
  run_cmd docker compose version
  warn "Published Docker ports (-p 8080:80) bypass UFW rules. Bind to 127.0.0.1 (-p 127.0.0.1:8080:80) unless public access is intended."
  if [[ "$(real_user)" != root ]] && confirm "Add $(real_user) to the docker group? (Note: grants root-equivalent access)"; then
    run_cmd usermod -aG docker "$(real_user)" && ok "Added $(real_user) to docker group. Re-login to apply."
  fi
}

cmd_git(){
  need_root || return 1
  apt_up
  apt_in git git-lfs || return 1
  apt_in gh || warn "GitHub CLI (gh) is unavailable in current apt repositories; skipped."
  run_cmd runas git lfs install || true
  run_cmd git --version
  if confirm "Configure global git user.name and user.email for $(real_user)?"; then
    local n e
    ask "Git user.name" n ""
    ask "Git user.email" e ""
    [[ -n "$n" ]] && run_cmd runas git config --global user.name "$n"
    [[ -n "$e" ]] && run_cmd runas git config --global user.email "$e"
    ok "Git global identity updated."
  fi
}

cmd_php(){
  need_root || return 1
  apt_up
  apt_in php-cli php-curl php-mbstring php-xml php-zip php-mysql composer && {
    run_cmd php --version
    run_cmd composer --version
  }
}

cmd_java(){
  need_root || return 1
  apt_up
  apt_in default-jdk && run_cmd java --version
}

cmd_devtools(){
  need_root || return 1
  apt_up
  apt_in build-essential cmake pkg-config make gcc g++ clang libssl-dev libffi-dev zlib1g-dev libreadline-dev
}

cmd_agents(){
  need_root || return 1
  echo "1) Claude Code       (requires Node.js, installed globally via npm)"
  echo "2) Antigravity CLI   (command: agy, standalone installer for user $(real_user))"
  echo "3) Custom command    (paste an official installer command for another agent)"
  echo "0) Back"
  local ch="${1:-}" c
  [[ -n "$ch" ]] || ask "Select option" ch ""
  case "$ch" in
    1)
      command -v npm >/dev/null || cmd_node
      command -v npm >/dev/null || { err "npm is not available."; return 1; }
      spin "Installing Claude Code" npm install -g @anthropic-ai/claude-code && ok "Installed. Run as standard user: claude"
      ;;
    2)
      command -v curl >/dev/null || apt_in curl || return 1
      spin "Installing Antigravity CLI (agy)" runas env HOME="$(real_home)" bash -o pipefail -c 'curl -fsSL https://antigravity.google/cli/install.sh | bash' || return 1
      ok "Installed in $(real_home)/.local/bin/agy"
      echo "Open a new SSH session (or run: source ~/.bashrc), then run: agy"
      echo "On first login, agy displays an authentication URL. Open it in your mobile browser and paste the verification code back."
      ;;
    3)
      warn "Only run installer commands from trusted official documentation. This command runs as root."
      read -r -p "Install command: " c || return 1
      [[ -n "$c" ]] || return 0
      confirm "Execute: $c ?" && run_cmd bash -c "$c"
      ;;
    *) return 0 ;;
  esac
  echo "Tip: Use ups go or ups new to run your agent inside tmux so mobile disconnects never interrupt it."
}

cmd_tmuxconf(){
  need_root || return 1
  command -v tmux >/dev/null || apt_in tmux
  local tconf="${UPS_ETC_DIR}/tmux.conf"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} write mobile-friendly config to $tconf"
    return 0
  fi
  mkdir -p "$(dirname "$tconf")"
  backup_file_for_undo "$tconf" "configure-tmux"
  [[ -f "$tconf" ]] && cp "$tconf" "${tconf}.bak.$(date +%s)"
  cat > "$tconf" <<'EOF'
set -g mouse on
set -g history-limit 50000
set -g base-index 1
setw -g pane-base-index 1
set -sg escape-time 10
set -g set-clipboard on
set -g status-style bg=colour235,fg=colour250
set -g status-left ' [#S] '
set -g status-right '%H:%M  #H '
EOF
  ok "tmux configuration written to $tconf (touch mouse scrolling and 50k history enabled)."
  echo "Quick usage: ups go <workspace> | Detach: Ctrl+b then d"
}

cmd_tools(){
  local row name bin ver v
  local -a rows=(
    "Node.js|node|node --version"
    "npm|npm|npm --version"
    "Python|python3|python3 --version"
    "pip|pip3|pip3 --version"
    "pipx|pipx|pipx --version"
    "Docker|docker|docker --version"
    "Compose|docker|docker compose version"
    "Git|git|git --version"
    "GitHub CLI|gh|gh --version"
    "Git LFS|git-lfs|git-lfs --version"
    "PHP|php|php --version"
    "Composer|composer|composer --version"
    "Java|java|java --version"
    "GCC|gcc|gcc --version"
    "Make|make|make --version"
    "CMake|cmake|cmake --version"
    "tmux|tmux|tmux -V"
    "htop|htop|htop --version"
    "rsync|rsync|rsync --version"
    "jq|jq|jq --version"
    "UFW|ufw|ufw version"
    "Fail2ban|fail2ban-client|fail2ban-client --version"
    "Claude Code|claude|claude --version"
    "Antigravity|agy|agy --version"
  )
  for row in "${rows[@]}"; do
    IFS='|' read -r name bin ver <<< "$row"
    if PATH="$(real_home)/.local/bin:$PATH" command -v "$bin" >/dev/null 2>&1; then
      v=$(PATH="$(real_home)/.local/bin:$PATH" bash -c "$ver" 2>&1 | head -n1)
      printf ' %b✓%b %-12s %s\n' "$GREEN" "$NC" "$name" "$v"
    else
      printf ' %b✗%b %-12s not installed\n' "$RED" "$NC" "$name"
    fi
  done
  echo
  echo "Manually installed apt packages: $(apt-mark showmanual 2>/dev/null | wc -l)"
  if command -v npm >/dev/null 2>&1; then
    echo
    echo "--- npm global packages ---"
    npm ls -g --depth=0 2>/dev/null | tail -n +2
  fi
  if command -v pipx >/dev/null 2>&1; then
    echo
    echo "--- pipx packages ---"
    pipx list --short 2>/dev/null
  fi
}

skills_dir(){
  case "${SKILL_TARGET:-claude}" in
    agy) echo "$(real_home)/.gemini/antigravity-cli/skills" ;;
    *) echo "$(real_home)/.claude/skills" ;;
  esac
}

skill_target_name(){
  case "${SKILL_TARGET:-claude}" in
    agy) echo "Antigravity CLI" ;;
    *) echo "Claude Code" ;;
  esac
}

skill_desc(){
  local d
  d=$(grep -m1 '^description:' "$1/SKILL.md" 2>/dev/null | sed 's/^description:[[:space:]]*//' | tr -d '"' | cut -c1-60)
  case "$d" in ''|'>'|'|'|'>-'|'|-') d="(see SKILL.md)" ;; esac
  echo "$d"
}

skill_install_from(){
  local src="${1%/}" defname="$2" dest u d n i sel nm
  local -a found=() names=() pick=() nums=()
  dest="$(skills_dir)"
  u="$(real_user)"
  while IFS= read -r d; do
    found+=("$d")
    if [[ "$d" == "$src" ]]; then n="$defname"; else n="$(basename "$d")"; fi
    names+=("$(printf '%s' "$n" | tr -c 'A-Za-z0-9._-' '-')")
  done < <(find "$src" -maxdepth 5 -type f -name SKILL.md -not -path '*/.git/*' -not -path '*/node_modules/*' -printf '%h\n' 2>/dev/null | sort)
  (( ${#found[@]} )) || { err "No SKILL.md files found in the specified source."; return 1; }
  echo "Discovered skills:"
  for i in "${!found[@]}"; do
    printf '%3d) %-22s %s\n' "$((i+1))" "${names[i]}" "$(skill_desc "${found[i]}")"
  done
  if (( UPS_YES == 1 )); then
    sel="a"
  else
    read -r -p "Install: [a]ll / numbers (e.g. 1,3) / ENTER to cancel: " sel || return 1
  fi
  if [[ "$sel" == a || "$sel" == A ]]; then
    for i in "${!found[@]}"; do pick+=("$i"); done
  elif [[ -n "$sel" ]]; then
    IFS=',' read -ra nums <<< "${sel// /}"
    for n in "${nums[@]}"; do
      [[ "$n" =~ ^[0-9]+$ ]] && (( 10#$n >= 1 && 10#$n <= ${#found[@]} )) && pick+=("$((10#$n-1))")
    done
  fi
  (( ${#pick[@]} )) || { warn "No skills selected."; return 0; }
  warn "Skills contain instructions and executable scripts. Only install skills from trusted sources."
  confirm "Install ${#pick[@]} skill(s) into $dest?" || return 0
  run_cmd runas mkdir -p "$dest"
  for i in "${pick[@]}"; do
    nm="${names[i]}"
    [[ "$nm" =~ ^[A-Za-z0-9_] ]] || nm="skill-$nm"
    if [[ -e "$dest/$nm" ]] && ! confirm "$nm already exists. Overwrite?"; then continue; fi
    if (( UPS_DRY_RUN == 0 )); then
      rm -rf "${dest:?}/$nm"
      cp -r "${found[i]}" "$dest/$nm"
      rm -rf "$dest/$nm/.git"
    fi
    ok "Installed skill: $nm"
  done
  if (( UPS_DRY_RUN == 0 )); then
    chown "$u:" "$(dirname "$dest")" 2>/dev/null || true
    chown -R "$u:" "$dest" 2>/dev/null || true
  fi
  case "${SKILL_TARGET:-claude}" in
    agy) echo "Antigravity CLI: run /skills reload inside agy, or start a new conversation." ;;
    *) echo "Claude Code: restart claude to load newly installed skills." ;;
  esac
}

skill_from_github(){
  local url="${1:-}" tmp name
  [[ -n "$url" ]] || read -r -p "GitHub repository (owner/repo or https:// URL): " url || return 1
  [[ -n "$url" ]] || return 0
  [[ "$url" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && url="https://github.com/$url"
  [[ "$url" == https://* ]] || { err "Please provide owner/repo or an https:// URL."; return 1; }
  command -v git >/dev/null || apt_in git || return 1
  tmp=$(mktemp -d)
  name=$(basename "${url%.git}")
  if spin "Cloning $name" env GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$url" "$tmp/repo"; then
    skill_install_from "$tmp/repo" "$name"
  fi
  rm -rf "$tmp"
}

skill_from_zip(){
  local z="${1:-}" tmp name
  [[ -n "$z" ]] || read -r -p "Path to uploaded .zip file: " z || return 1
  z="${z/#\~/$(real_home)}"
  [[ -f "$z" ]] || { err "Archive file not found: $z"; return 1; }
  command -v unzip >/dev/null || apt_in unzip || return 1
  tmp=$(mktemp -d)
  name=$(basename "$z" .zip)
  spin "Extracting $name" unzip -q "$z" -d "$tmp/zip" && skill_install_from "$tmp/zip" "$name"
  rm -rf "$tmp"
}

skill_from_dir(){
  local d="${1:-}"
  [[ -n "$d" ]] || read -r -p "Path to skill folder: " d || return 1
  d="${d/#\~/$(real_home)}"
  [[ -d "$d" ]] || { err "Directory not found: $d"; return 1; }
  d="${d%/}"
  skill_install_from "$d" "$(basename "$d")"
}

skill_list(){
  local dest d
  dest="$(skills_dir)"
  if [[ -d "$dest" ]] && compgen -G "$dest/*" >/dev/null; then
    for d in "$dest"/*/; do
      [[ -d "$d" ]] || continue
      d="${d%/}"
      printf '  %-22s %s\n' "$(basename "$d")" "$(skill_desc "$d")"
    done
  else
    echo "No skills currently installed in $dest"
  fi
}

skill_remove(){
  local dest nm="${1:-}"
  dest="$(skills_dir)"
  skill_list
  [[ -n "$nm" ]] || ask "Skill name to remove" nm ""
  [[ "$nm" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*$ && -d "$dest/$nm" ]] || { err "Skill not found."; return 1; }
  confirm "Remove skill $nm?" && run_cmd rm -rf "${dest:?}/$nm" && ok "Removed skill: $nm"
}

skill_agy(){
  local agy t
  agy="$(real_home)/.local/bin/agy"
  command -v agy >/dev/null 2>&1 && agy="$(command -v agy)"
  [[ -x "$agy" ]] || { err "agy is not installed. Install it first via the Coding Agents menu."; return 1; }
  echo "Antigravity plugins can bundle skills, subagents, rules, MCP servers, and hooks."
  echo "1) List plugins   2) Install plugin   3) Uninstall plugin   0) Back"
  ask "Select option" t "${1:-}"
  case "$t" in
    1) run_cmd runas env HOME="$(real_home)" "$agy" plugin list ;;
    2)
      warn "Only install plugins from trusted sources."
      ask "Plugin target (name, URL, or path)" t "${2:-}"
      [[ -n "$t" ]] && run_cmd runas env HOME="$(real_home)" "$agy" plugin install "$t"
      ;;
    3)
      ask "Plugin name to uninstall" t "${2:-}"
      [[ -n "$t" ]] && run_cmd runas env HOME="$(real_home)" "$agy" plugin uninstall "$t"
      ;;
    *) return 0 ;;
  esac
}

cmd_skills(){
  need_root || return 1
  local ag="${1:-}" ch="${2:-}" arg="${3:-}"
  echo "Select target coding agent:"
  echo "1) Claude Code       (~/.claude/skills)"
  echo "2) Antigravity CLI   (~/.gemini/antigravity-cli/skills)"
  [[ -n "$ag" ]] || ask "Select target" ag "1"
  case "$ag" in
    2|agy) SKILL_TARGET=agy ;;
    *) SKILL_TARGET=claude ;;
  esac
  echo
  echo "Target directory for $(skill_target_name): $(skills_dir)"
  echo "1) Install from GitHub (owner/repo or URL)"
  echo "2) Install from .zip archive (SFTP upload)"
  echo "3) Install from local directory"
  echo "4) List installed skills"
  echo "5) Remove a skill"
  echo "6) Manage Antigravity plugins (agy plugin)"
  echo "0) Back"
  [[ -n "$ch" ]] || ask "Select action" ch ""
  case "$ch" in
    1) skill_from_github "$arg" ;;
    2) skill_from_zip "$arg" ;;
    3) skill_from_dir "$arg" ;;
    4) skill_list ;;
    5) skill_remove "$arg" ;;
    6) skill_agy "$arg" ;;
    *) return 0 ;;
  esac
}

cmd_sshkey(){
  need_root || return 1
  local u="${1:-}" home key="${2:-}" re
  [[ -n "$u" ]] || ask "Target user for SSH key" u "$(real_user)"
  if [[ -z "${UPS_TEST_MODE:-}" ]]; then
    id "$u" &>/dev/null || { err "User $u does not exist."; return 1; }
    home=$(getent passwd "$u" | cut -d: -f6)
  else
    home="$(real_home)"
  fi
  if [[ -z "$key" ]]; then
    echo "Paste the PUBLIC key (single line starting with ssh-ed25519, ssh-rsa, or ecdsa-sha2-nistp*)."
    echo "In Termius: Keychain > Generate Key > Copy Public Key."
    read -r -p "> " key || return 1
  fi
  re='^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp[0-9]+) [A-Za-z0-9+/=]+'
  [[ "$key" =~ $re ]] || { err "Invalid SSH public key format."; return 1; }
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} add SSH key to $home/.ssh/authorized_keys"
    return 0
  fi
  install -d -m 700 "$home/.ssh"
  touch "$home/.ssh/authorized_keys"
  backup_file_for_undo "$home/.ssh/authorized_keys" "sshkey-add"
  grep -qxF "$key" "$home/.ssh/authorized_keys" || echo "$key" >> "$home/.ssh/authorized_keys"
  chown -R "$u:" "$home/.ssh" 2>/dev/null || true
  chmod 600 "$home/.ssh/authorized_keys"
  ok "SSH key added for $u. Please test key login in a separate session BEFORE hardening SSH."
}

cmd_sshharden(){
  need_root || return 1
  warn "LOCKOUT RISK: Proceed only if you have verified SSH key login in a separate terminal session."
  local f found=0 nopass=0 noroot=0 conf="${UPS_ETC_DIR}/ssh/sshd_config.d/00-ups.conf" errf
  for f in "${UPS_TEST_HOME:-/root}/.ssh/authorized_keys" /root/.ssh/authorized_keys /home/*/.ssh/authorized_keys; do
    [[ -s "$f" ]] && { found=1; echo "  Found authorized_keys: $f"; }
  done
  (( found )) || { err "No authorized_keys found. Run ups sshkey first."; return 1; }
  confirm "Have you tested SSH key login in a separate session and confirmed it works?" || { warn "Aborted."; return 0; }
  if [[ -f "${UPS_ETC_DIR}/ssh/sshd_config" ]]; then
    grep -qE '^\s*Include\s+/etc/ssh/sshd_config\.d/' "${UPS_ETC_DIR}/ssh/sshd_config" 2>/dev/null || \
      warn "sshd_config does not explicitly include sshd_config.d; drop-in settings might not take effect."
  fi
  confirm "Disable password authentication?" && nopass=1
  confirm "Disable direct root login (PermitRootLogin no)?" && noroot=1
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} write SSH hardening drop-in $conf (nopass=$nopass, noroot=$noroot)"
    return 0
  fi
  mkdir -p "$(dirname "$conf")"
  backup_file_for_undo "$conf" "sshharden"
  [[ -f "$conf" ]] && cp "$conf" "$conf.bak"
  {
    echo "ClientAliveInterval 60"
    echo "ClientAliveCountMax 5"
    (( nopass )) && { echo "PasswordAuthentication no"; echo "KbdInteractiveAuthentication no"; }
    (( noroot )) && echo "PermitRootLogin no"
  } > "$conf"
  errf=$(mktemp)
  if sshd -t 2>"$errf"; then
    systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
    ok "SSH configuration applied at $conf. Effective values:"
    sshd -T 2>/dev/null | grep -Ei '^(passwordauthentication|permitrootlogin|clientaliveinterval) ' || true
    warn "DO NOT close this session yet. Open a new session in Termius to verify login."
  else
    err "sshd configuration validation failed; rolling back:"
    cat "$errf" >&2
    rm -f "$conf"
    [[ -f "$conf.bak" ]] && mv "$conf.bak" "$conf"
    rm -f "$errf"
    return 1
  fi
  rm -f "$errf"
}

cmd_sshstatus(){
  need_root || return 1
  sshd -T 2>/dev/null | grep -Ei '^(port|passwordauthentication|permitrootlogin|pubkeyauthentication|clientaliveinterval) ' || true
  echo "Service status: $(systemctl is-active ssh 2>/dev/null || systemctl is-active sshd 2>/dev/null || echo unknown)"
}

cmd_ports(){
  need_root || return 1
  if ! command -v ufw >/dev/null; then
    warn "UFW is not installed."
    confirm "Install and enable UFW + Fail2ban now?" && setup_firewall || return 0
  fi
  command -v docker >/dev/null && warn "Docker detected: container ports published with -p bypass UFW."
  ufw status numbered
  echo
  echo "1) Open port   2) Close port (delete rule)   3) Enable UFW   0) Back"
  local ch="${1:-}" p="${2:-}" n="${2:-}"
  [[ -n "$ch" ]] || ask "Select option" ch ""
  case "$ch" in
    1)
      [[ -n "$p" ]] || ask "Port (e.g. 80, 443/tcp, 3000)" p ""
      [[ "$p" =~ ^[0-9]{1,5}(/(tcp|udp))?$ ]] || { err "Invalid port format."; return 1; }
      run_cmd ufw allow "$p" && ok "Port $p opened."
      ;;
    2)
      [[ -n "$n" ]] || ask "Rule number to delete (see numbered list above)" n ""
      [[ "$n" =~ ^[0-9]+$ ]] || { err "Invalid rule number."; return 1; }
      warn "Do not delete your active SSH port rule or you may be locked out."
      confirm "Delete UFW rule number $n?" && run_cmd ufw --force delete "$n"
      ;;
    3) run_cmd ufw --force enable ;;
    *) ;;
  esac
}

cmd_fail2ban(){
  need_root || return 1
  command -v fail2ban-client >/dev/null || { warn "Fail2ban is not installed (install via Initial Setup or Manage Ports)."; return 1; }
  fail2ban-client status
  echo
  fail2ban-client status sshd 2>/dev/null || true
}

cmd_secupdates(){
  need_root || return 1
  apt_up
  apt_in unattended-upgrades
  spin "Configuring unattended-upgrades" dpkg-reconfigure -f noninteractive unattended-upgrades
  run_cmd systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true
  ok "Automatic security updates enabled."
}

cmd_users(){
  local pwf="${UPS_ETC_DIR}/passwd"
  [[ -f "$pwf" ]] || pwf="/etc/passwd"
  echo "--- Login-capable user accounts ---"
  awk -F: '($3>=1000 || $1=="root") && $7 !~ /(nologin|false)$/ {printf "%-18s UID=%-6s HOME=%s\n",$1,$3,$6}' "$pwf"
  echo
  echo "Sudo group members: $(getent group sudo 2>/dev/null | cut -d: -f4)"
}

cmd_useradd(){
  need_root || return 1
  local u="${1:-}" pw
  while true; do
    while true; do
      [[ -n "$u" ]] || read -r -p "New username: " u || return 1
      if [[ ! "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
        err "Invalid username (use lowercase letters, digits, _ or -)."
        u=""
        [[ -n "${1:-}" ]] && return 1
        continue
      fi
      if [[ -z "${UPS_TEST_MODE:-}" ]] && id "$u" &>/dev/null; then
        err "User $u already exists."
        u=""
        [[ -n "${1:-}" ]] && return 1
        continue
      fi
      break
    done
    read_pass pw "$u" || return 1
    if (( UPS_DRY_RUN == 1 )); then
      say "${MSG_DRY_RUN_PREFIX} useradd -m -s /bin/bash $u"
    else
      run_cmd useradd -m -s /bin/bash "$u" && printf '%s:%s\n' "$u" "$pw" | run_cmd chpasswd
      chmod 700 "/home/$u" 2>/dev/null || true
      journal_record "useradd" "$u" "" "userdel -r '$u'"
    fi
    unset pw
    if confirm "Grant sudo (full admin) access to $u? (Not recommended for managed users)"; then
      run_cmd usermod -aG sudo "$u"
    fi
    ok "User $u created."
    [[ -n "${1:-}" ]] && break
    (( UPS_YES == 1 )) && break
    u=""
    confirm "Create another user?" || break
  done
}

cmd_userdel(){
  need_root || return 1
  local u="${1:-}" home
  cmd_users
  [[ -n "$u" ]] || read -r -p "Username to DELETE: " u || return 1
  if [[ -z "$u" || "$u" == root || "$u" == "${SUDO_USER:-}" ]]; then
    err "Cannot delete root, empty user, or the currently active sudo user."
    return 1
  fi
  if [[ -z "${UPS_TEST_MODE:-}" ]]; then
    id "$u" &>/dev/null || { err "User $u not found."; return 1; }
    home=$(getent passwd "$u" | cut -d: -f6)
  else
    home="/home/$u"
  fi
  if confirm "Archive $u's home directory before deletion?"; then
    local out
    out="$(backup_dir)/home-$u-$(date +%Y%m%d-%H%M%S).tar.gz"
    if (( UPS_DRY_RUN == 0 )); then
      tar -czf "$out" -C / "${home#/}" 2>/dev/null || true
      chown "$(real_user):" "$out" 2>/dev/null || true
      chmod 600 "$out" 2>/dev/null || true
    fi
    ok "Home backup saved: $out"
  fi
  warn "Deleting a user and their home directory is permanent."
  confirm "Are you sure you want to delete $u?" && run_cmd userdel -r "$u" && ok "User $u deleted."
}

cmd_passwd(){
  need_root || return 1
  local u="${1:-}"
  [[ -n "$u" ]] || ask "Username" u ""
  if [[ -z "${UPS_TEST_MODE:-}" ]]; then
    id "$u" &>/dev/null || { err "User $u not found."; return 1; }
  fi
  run_cmd passwd "$u"
}

cmd_logins(){
  echo "--- Currently logged in ---"
  who 2>/dev/null || true
  echo
  echo "--- Recent logins ---"
  last -n 15 2>/dev/null || true
  echo
  echo "--- Recent FAILED login attempts ---"
  lastb -n 10 2>/dev/null || echo "(requires root or no failed login records)"
}

cmd_backup(){
  need_root || return 1
  local rh dir out inp="${1:-}" rc p
  local -a arr=() paths=() extra=()
  rh="$(real_home)"
  dir="$(backup_dir)"
  out="$dir/ups-$(hostname)-$(date +%Y%m%d-%H%M%S).tar.gz"
  if [[ -z "$inp" ]]; then
    if (( UPS_YES == 1 )); then
      inp="$rh"
    else
      read -r -p "Folders/files to backup (space-separated) [$rh]: " inp || return 1
      inp="${inp:-$rh}"
    fi
  fi
  read -ra arr <<< "$inp"
  for p in "${arr[@]}"; do
    [[ -e "$p" ]] && paths+=("$p") || warn "Skipped (not found): $p"
  done
  (( ${#paths[@]} )) || { err "No valid paths to archive."; return 1; }
  if confirm "Include system configs (/etc/ssh, ufw, fail2ban, ups.conf; excluding SSH host keys)?"; then
    for p in "${UPS_ETC_DIR}/ssh" "${UPS_ETC_DIR}/ufw" "${UPS_ETC_DIR}/fail2ban" "$UPS_CONF_FILE"; do
      [[ -e "$p" ]] && extra+=("$p")
    done
  fi
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} tar -czf $out ${paths[*]} ${extra[*]}"
    return 0
  fi
  say "Creating backup archive..."
  tar -czf "$out" \
    --exclude='node_modules' --exclude='.cache' --exclude='.npm' \
    --exclude='ups-*.tar.gz' --exclude='dhn-*.tar.gz' --exclude='ssh_host_*' \
    "${paths[@]}" "${extra[@]}" 2>/dev/null
  rc=$?
  if (( rc > 1 )); then
    err "tar failed (exit code $rc)."
    rm -f "$out"
    return 1
  fi
  chown "$(real_user):" "$out" 2>/dev/null || true
  chmod 600 "$out" 2>/dev/null || true
  ok "Backup created: $out ($(du -h "$out" | cut -f1))"
  echo "Download on mobile: Termius > SFTP tab > open $dir > select archive > Download."
  echo "Total backup folder size: $(du -sh "$dir" | cut -f1)."
}

cmd_sendbackup(){
  local dir f dest="${1:-}"
  dir="$(backup_dir)"
  f=$(ls -t "$dir"/*.tar.gz 2>/dev/null | head -n1)
  [[ -n "$f" ]] || { err "No backup archives found. Run: ups backup"; return 1; }
  echo "Latest archive: $f"
  echo "Tip: You can also download directly via Termius SFTP."
  [[ -n "$dest" ]] || read -r -p "Remote destination (user@host:/path/) — leave empty to cancel: " dest || return 1
  [[ -n "$dest" ]] || return 0
  command -v rsync >/dev/null || { err "rsync is not installed."; return 1; }
  run_cmd runas rsync -avP -e ssh "$f" "$dest"
}

wipe_one(){
  local t="$1"
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} shred/remove $t"
    return 0
  fi
  if [[ -d "$t" ]]; then
    rm -rf -- "$t"
  else
    shred -u -- "$t" 2>/dev/null || rm -f -- "$t"
  fi
}

cmd_wipe(){
  need_root || return 1
  warn "This permanently shreds tokens, SSH private keys, .env files, and shell histories. Ensure your backup is downloaded first (ups backup)."
  confirm "Proceed with sensitive file scan?" || return 0
  local -a cands=() pick=() roots=()
  local h p f i sel n
  if [[ -n "${UPS_TEST_HOME:-}" ]]; then
    roots=("$UPS_TEST_HOME")
  else
    roots=(/root /home/*)
  fi
  for h in "${roots[@]}"; do
    [[ -d "$h" ]] || continue
    for p in .claude .claude.json .gemini .config/gh .config/gcloud .aws .docker/config.json \
             .git-credentials .npmrc .netrc .ssh/id_rsa .ssh/id_ed25519 .ssh/id_ecdsa \
             .bash_history .python_history .node_repl_history .lesshst .viminfo; do
      [[ -e "$h/$p" ]] && cands+=("$h/$p")
    done
  done
  while IFS= read -r f; do
    [[ -n "$f" ]] && cands+=("$f")
  done < <(find "${roots[@]}" -maxdepth 6 -type f \
    \( -name '.env' -o -name '.env.*' -o -name '*.pem' \) -not -path '*/node_modules/*' 2>/dev/null)
  if (( ${#cands[@]} == 0 )); then
    ok "No recognized sensitive files found."
  else
    echo "Sensitive items detected:"
    for i in "${!cands[@]}"; do printf '%3d) %s\n' "$((i+1))" "${cands[$i]}"; done
    if (( UPS_YES == 1 )); then
      sel="a"
    else
      read -r -p "Wipe: [a]ll / numbers (e.g. 1,3) / ENTER to skip: " sel || return 1
    fi
    if [[ "$sel" == a || "$sel" == A ]]; then
      pick=("${cands[@]}")
    elif [[ -n "$sel" ]]; then
      IFS=',' read -ra nums <<< "${sel// /}"
      for n in "${nums[@]}"; do
        [[ "$n" =~ ^[0-9]+$ ]] && (( 10#$n >= 1 && 10#$n <= ${#cands[@]} )) && pick+=("${cands[$((10#$n-1))]}")
      done
    fi
    if (( ${#pick[@]} )); then
      printf ' - %s\n' "${pick[@]}"
      if confirm "Permanently wipe ${#pick[@]} selected item(s)?"; then
        for f in "${pick[@]}"; do wipe_one "$f"; done
        ok "Selected sensitive files wiped."
      fi
    fi
  fi
  if confirm "Also rotate and clear login logs & systemd journals?"; then
    if (( UPS_DRY_RUN == 0 )); then
      journalctl --rotate 2>/dev/null || true
      journalctl --vacuum-time=1s 2>/dev/null || true
      truncate -s 0 "${UPS_VAR_DIR}/log/wtmp" "${UPS_VAR_DIR}/log/btmp" "${UPS_VAR_DIR}/log/lastlog" 2>/dev/null || true
    fi
    ok "System login and journal logs cleared."
  fi
  echo
  warn "Two final manual steps recommended:"
  echo " 1) Run in your shell: history -c && exit"
  echo " 2) Revoke or rotate any tokens/keys used on this server from your provider dashboard."
  echo "For complete disposal, destroy the VPS instance from your cloud provider panel."
}

cmd_cleanup(){
  need_root || return 1
  spin "Removing unused apt packages" apt-get autoremove -y
  spin "Cleaning apt package cache" apt-get autoclean
  spin "Vacuuming systemd journal (retaining 14 days)" journalctl --vacuum-time=14d
  command -v docker >/dev/null && confirm "Run docker system prune (removes stopped containers and unused images)?" && spin "Pruning Docker resources" docker system prune -f
  df -h /
}

cmd_usage(){
  echo "--- CPU: $(nproc) core(s) | load: $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null) ---"
  uptime -p 2>/dev/null || uptime
  echo
  echo "--- Memory ---"
  free -h
  echo
  echo "--- Disk ---"
  df -hT -x tmpfs -x devtmpfs 2>/dev/null || df -h /
  echo
  echo "--- Top Processes (by CPU) ---"
  ps -eo pid,user,%cpu,%mem,comm --sort=-%cpu 2>/dev/null | head -n 8
}

cmd_listen(){
  echo "0.0.0.0 / [::] = listening on all interfaces (accessible publicly if firewall allows)"
  echo "127.0.0.1      = listening on localhost only"
  echo
  ss -tulpn 2>/dev/null || ss -tuln
}

cmd_health(){
  echo "Active kernel: $(uname -r)"
  if [[ -f "${UPS_VAR_DIR}/run/reboot-required" ]]; then
    warn "System reboot REQUIRED"
    cat "${UPS_VAR_DIR}/run/reboot-required.pkgs" 2>/dev/null || true
  else
    ok "No reboot required"
  fi
  echo
  systemctl --failed --no-pager 2>/dev/null || true
  if declare -F app_health_summary >/dev/null; then
    echo
    app_health_summary
  fi
  echo
  df -h / | tail -n1
}

cmd_logs(){
  echo "--- Recent System Errors (priority <= 3) ---"
  journalctl -p 3 -n 30 --no-pager 2>/dev/null || true
  echo
  echo "--- Recent Failed SSH Login Attempts ---"
  journalctl -u ssh -u sshd --no-pager -n 500 2>/dev/null | grep -Ei 'failed|invalid' | tail -n 10 || true
}

cmd_procs(){
  if command -v htop >/dev/null; then htop; else top; fi
}

cmd_ip(){
  hostname -I 2>/dev/null || true
  ip -brief address 2>/dev/null || true
}

cmd_reboot(){
  need_root || return 1
  warn "The server will reboot and disconnect active SSH sessions (reconnect in ~1 minute)."
  confirm "Reboot server now?" && run_cmd reboot
}

cmd_shutdown(){
  need_root || return 1
  warn "The server will power off completely. Most cloud providers continue billing powered-off instances."
  confirm "Shut down server now?" && run_cmd shutdown -h now
}

cmd_selfupdate(){
  need_root || return 1
  [[ -n "$UPS_REPO" ]] || {
    err "UPS_REPO is not configured. Set UPS_REPO=\"owner/repo\" in $UPS_CONF_FILE."
    return 1
  }
  local base_url="${UPS_UPDATE_URL:-https://raw.githubusercontent.com/${UPS_REPO}/${UPS_BRANCH}}"
  local tmp tmp_sum expected actual
  tmp=$(mktemp)
  tmp_sum=$(mktemp)
  curl -fsSL "${base_url}/ups" -o "$tmp" || {
    err "Failed to download ups from ${base_url}/ups"
    rm -f "$tmp" "$tmp_sum"
    return 1
  }
  if curl -fsSL "${base_url}/ups.sha256" -o "$tmp_sum" 2>/dev/null && [[ -s "$tmp_sum" ]]; then
    expected=$(awk '{print $1; exit}' "$tmp_sum")
    actual=$(sha256sum "$tmp" | awk '{print $1}')
    if [[ "$expected" != "$actual" ]]; then
      err "Checksum verification failed! Expected $expected, got $actual."
      rm -f "$tmp" "$tmp_sum"
      return 1
    fi
    ok "SHA-256 checksum verified."
  fi
  rm -f "$tmp_sum"
  head -n1 "$tmp" | grep -q '^#!/usr/bin/env bash' && bash -n "$tmp" || {
    err "Downloaded file is not a valid ups script."
    rm -f "$tmp"
    return 1
  }
  if (( UPS_DRY_RUN == 1 )); then
    say "${MSG_DRY_RUN_PREFIX} install -m 755 $tmp ${UPS_USR_BIN}/ups"
    rm -f "$tmp"
    return 0
  fi
  backup_file_for_undo "${UPS_USR_BIN}/ups" "selfupdate"
  install -m 755 "$tmp" "${UPS_USR_BIN}/ups" && rm -f "$tmp"
  ok "ups updated to the latest version. Restart ups to use the new release."
}

cmd_uninstall(){
  need_root || return 1
  confirm "Remove ups binary and configuration from this system?" && \
    run_cmd rm -f "${UPS_USR_BIN}/ups" "$UPS_CONF_FILE" && \
    ok "ups has been uninstalled."
}

cmd_about(){
  echo "ups v$UPS_VERSION — ${UPS_TAGLINE}"
  echo "Repository : ${UPS_REPO:-(not set in $UPS_CONF_FILE)} ($UPS_BRANCH)"
  echo "Theme      : ${UPS_THEME:-soft}"
  echo "Config     : $UPS_CONF_FILE"
  echo "State dir  : $UPS_STATE_DIR"
  local osf="${UPS_OS_RELEASE:-${UPS_ETC_DIR}/os-release}"
  [[ -f "$osf" ]] && . "$osf" 2>/dev/null && echo "OS         : ${PRETTY_NAME:-unknown}"
}
