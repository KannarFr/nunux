#!/usr/bin/env bash
#
# bootstrap.sh — turn a bare Arch install into this desktop.
#
# apply.sh only symlinks dotfiles; this does everything else needed to
# reproduce the running environment: installs packages, links the dotfiles
# (via apply.sh), sets the login shell, enables services, and bootstraps Vim
# plugins. It is idempotent — safe to re-run; finished steps are skipped.
#
# Things it deliberately does NOT automate (host-/secret-specific — it prints
# them as a checklist at the end instead):
#   - copying system-config/system/* into /etc (fstab & crypttab are disk-specific)
#   - importing GPG / SSH keys (git here signs commits and pushes over SSH)
#   - creating ~/.local/share/secrets.env
#   - coursier / JVM setup
#
#   ./bootstrap.sh             run every step
#   ./bootstrap.sh --no-aur    skip AUR (yay bootstrap + foreign packages)
#   ./bootstrap.sh --help
#
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SC="$REPO/system-config"
WITH_AUR=1

for arg in "$@"; do
  case "$arg" in
    --no-aur)     WITH_AUR=0 ;;
    -h|--help)    sed -n '2,/^set -euo/{/^set -euo/!p}' "$0" | sed 's/^# \{0,1\}//; s/^#//'; exit 0 ;;
    *) printf 'usage: %s [--no-aur]\n' "${0##*/}" >&2; exit 2 ;;
  esac
done

say()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m  ! %s\033[0m\n' "$*"; }
ask()  { local r; read -r -p "  $1 [y/N] " r; [ "$r" = y ] || [ "$r" = Y ]; }

[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root (it will sudo when needed)" >&2; exit 1; }
command -v pacman >/dev/null || { echo "this script targets Arch (pacman not found)" >&2; exit 1; }

# 1. dotfile symlinks -------------------------------------------------------
say "Linking dotfiles (apply.sh)"
"$REPO/apply.sh"

# 2. re-pin skip-worktree templates (the flag is per-checkout) --------------
say "Pinning skip-worktree files"
git -C "$REPO" update-index --skip-worktree npmrc wgetpaste.conf zprofile 2>/dev/null \
  && echo "  pinned: npmrc wgetpaste.conf zprofile" \
  || warn "could not pin skip-worktree files (already pinned, or not a checkout?)"

# 3. official packages ------------------------------------------------------
say "Installing official packages (pkglist-pacman.txt)"
sudo pacman -S --needed - < "$SC/pkglist-pacman.txt" \
  || warn "pacman reported failures (a dropped/renamed package?) — continuing; re-run after fixing the list"

# 4. AUR helper + foreign packages ------------------------------------------
if [ "$WITH_AUR" -eq 1 ]; then
  if ! command -v yay >/dev/null; then
    say "Bootstrapping yay (AUR helper)"
    sudo pacman -S --needed --noconfirm git base-devel
    tmp="$(mktemp -d)"
    git clone https://aur.archlinux.org/yay.git "$tmp/yay"
    ( cd "$tmp/yay" && makepkg -si --noconfirm )
    rm -rf "$tmp"
  fi
  say "Installing AUR packages (pkglist-aur.txt)"
  yay -S --needed - < "$SC/pkglist-aur.txt"

  if [ -s "$SC/pkglist-aur-hardware.txt" ]; then
    echo
    cat "$SC/pkglist-aur-hardware.txt" | sed 's/^/    /'
    if ask "Install the hardware-specific packages above (Tuxedo drivers)? Only on Tuxedo hardware —"; then
      yay -S --needed - < "$SC/pkglist-aur-hardware.txt"
      HW_INSTALLED=1
    else
      warn "skipped hardware packages — install the right drivers for this machine by hand"
    fi
  fi
else
  warn "--no-aur: skipping yay + AUR packages (claude-code, germinal, handy, vban, osquery-bin, … not installed; osqueryd will be skipped)"
fi

# 5. login shell ------------------------------------------------------------
say "Login shell"
if [ "$(getent passwd "$USER" | cut -d: -f7)" != /usr/bin/zsh ]; then
  chsh -s /usr/bin/zsh && echo "  set to /usr/bin/zsh (re-login to take effect)" \
    || warn "chsh failed — set it by hand: chsh -s /usr/bin/zsh"
else
  echo "  already /usr/bin/zsh"
fi

# 6. services ---------------------------------------------------------------
unit_exists() { systemctl cat "$1" >/dev/null 2>&1; }
enable_sys() {
  for u in "$@"; do
    if unit_exists "$u"; then sudo systemctl enable "$u" || warn "could not enable $u"; else warn "skip $u (not installed)"; fi
  done
}
enable_usr() {
  for u in "$@"; do
    if systemctl --user cat "$u" >/dev/null 2>&1; then systemctl --user enable "$u" || warn "could not enable --user $u"; else warn "skip --user $u (not installed)"; fi
  done
}

say "Enabling system services"
# seat/login/desktop, networking, ssh, then security & container extras
enable_sys seatd.service gdm.service bluetooth.service iwd.service sshd.service \
           docker.service pcscd.socket osqueryd.service \
           clamav-freshclam.service clamav-daemon.service clamav-clamonacc.service
if [ "${HW_INSTALLED:-0}" -eq 1 ]; then
  enable_sys tccd.service tccd-sleep.service
fi

# docker without sudo. The group is root-equivalent: only worth it for a user who
# already has sudo, which is the only kind this script sets up.
if getent group docker >/dev/null && ! id -nG "$USER" | tr ' ' '\n' | grep -qx docker; then
  sudo usermod -aG docker "$USER"
  echo "  added $USER to the docker group (takes effect at next login)"
fi

say "Enabling user services"
enable_usr swaync.service vban-emitter.service vban-receptor.service \
           wireplumber.service pipewire.socket pipewire-pulse.socket gnome-keyring-daemon.socket \
           restic-backup.timer weekly-report-nag.timer mail-archive.timer metrics-log.service
# The firewall installed in step 8 drops inbound VBAN; nothing logs the drop.
if systemctl --user cat vban-receptor.service >/dev/null 2>&1; then
  warn "vban-receptor enabled, but udp 6980 is closed: uncomment its rule in system-config/system/nftables.conf"
fi

# 7. USBGuard: block unknown USB devices (BadUSB / fake keyboards) ----------
# generate-policy allowlists whatever is plugged in NOW — on a desktop that
# includes the keyboard, so it must be connected. Never regenerate over an
# existing allowlist: it would drop devices approved since.
say "USBGuard (block unknown USB devices)"
if ! unit_exists usbguard.service; then
  warn "skip usbguard (not installed)"
elif sudo test -s /etc/usbguard/rules.conf; then
  echo "  already configured (rules.conf exists) — leaving the allowlist alone"
else
  echo "  Plug in every USB device you use first (keyboard, dock, mic, …):"
  echo "  whatever is connected now is allowlisted, anything else gets blocked."
  if ask "Generate the allowlist from connected devices and enable USBGuard?"; then
    sudo install -Dm600 -t /etc/usbguard/rules.d "$SC"/system/usbguard/rules.d/*.conf
    sudo usbguard generate-policy | sudo install -m600 /dev/stdin /etc/usbguard/rules.conf
    # read-only IPC for the user: can see blocked devices, cannot approve them
    sudo usbguard add-user "$USER" --devices list,listen --policy list --exceptions listen \
      || warn "usbguard add-user failed — 'usbguard list-devices' will need sudo"
    sudo systemctl enable --now usbguard.service
  else
    warn "skipped USBGuard — any USB device (incl. a fake keyboard) is trusted on plug-in"
  fi
fi

# 8. network hardening: firewall, key-only ssh, no LLMNR, docker on localhost
# Reachable-from-the-LAN is the default for all four; see each file's header.
# Must run before docker/sshd ever start with the stock configs on a new box.
say "Network hardening (nftables, sshd, resolved, docker)"
sys="$SC/system"
sudo install -Dm644 "$sys/nftables.conf"                          /etc/nftables.conf
sudo install -Dm644 "$sys/ssh/sshd_config.d/10-hardening.conf"    /etc/ssh/sshd_config.d/10-hardening.conf
sudo install -Dm644 "$sys/systemd/resolved.conf.d/no-llmnr.conf" /etc/systemd/resolved.conf.d/no-llmnr.conf
sudo install -Dm644 "$sys/docker/daemon.json"                     /etc/docker/daemon.json
enable_sys nftables.service
echo "  installed; takes effect on next boot (or restart nftables/sshd/systemd-resolved/docker)"

# 9. default GDM session ----------------------------------------------------
# gdm depends on gnome-shell, so a gnome.desktop session exists and GDM
# defaults to it. Pin sway as this user's session in AccountsService so login
# lands in sway instead of GNOME. (Host-local state under /var/lib; the gear
# menu at the greeter writes the same file.)
say "Default session (sway)"
asf="/var/lib/AccountsService/users/$USER"
# /var/lib/AccountsService/users is 0700 root, so read/test it via sudo — and
# never blindly overwrite an existing file (GDM stores Language/Icon/etc there).
if sudo grep -q '^Session=sway$' "$asf" 2>/dev/null; then
  echo "  already sway"
elif sudo test -f "$asf"; then
  sudo sed -i -E '/^\[User\]/,$ { /^Session=/d }; /^\[User\]/a Session=sway' "$asf" \
    && echo "  set Session=sway in existing file" \
    || warn "could not patch $asf — pick Sway from the GDM gear menu instead"
else
  sudo install -Dm644 /dev/stdin "$asf" <<EOF && echo "  pinned sway for $USER" \
    || warn "could not write $asf — pick Sway from the GDM gear menu instead"
[User]
Session=sway
XSession=
SystemAccount=false
EOF
fi

# 10. Vim / Vundle -----------------------------------------------------------
say "Vim plugins (Vundle)"
vundle="$HOME/.vim/bundle/Vundle.vim"
[ -d "$vundle" ] || git clone https://github.com/VundleVim/Vundle.vim.git "$vundle"
# coc.nvim is pinned in vimrc (Vundle skips it), so clone its release branch
# by hand — it ships a prebuilt build/index.js, no npm build needed.
coc="$HOME/.vim/bundle/coc.nvim"
[ -d "$coc" ] || git clone --depth 1 --branch release \
  https://github.com/neoclide/coc.nvim.git "$coc"
vim +PluginInstall +qall </dev/null >/dev/null 2>&1 && echo "  plugins installed" \
  || warn "run ':PluginInstall' inside vim by hand"

# 11. tmux / tpm -------------------------------------------------------------
say "tmux plugins (tpm)"
tpm="$HOME/.tmux/plugins/tpm"
[ -d "$tpm" ] || git clone https://github.com/tmux-plugins/tpm.git "$tpm"
"$tpm/bin/install_plugins" >/dev/null 2>&1 && echo "  plugins installed" \
  || warn "open tmux and press 'prefix + I' to install plugins by hand"

# 12. Rust toolchain (rustup) ------------------------------------------------
# rustup from rustup.rs into ~/.cargo, not pacman's `rust`/`rustup`: zshrc puts
# ~/.cargo/bin first so rust-toolchain.toml pins win. rust-analyzer is a rustup
# component: without it ~/.cargo/bin/rust-analyzer is a bare proxy that fails
# ("Unknown binary 'rust-analyzer'"), and Claude Code's rust-analyzer-lsp plugin
# cannot start. A pinned toolchain needs it too: list it under `components` in
# that repo's rust-toolchain.toml, or `rustup component add rust-analyzer
# --toolchain <x>`.
say "Rust toolchain (rustup + rust-analyzer, clippy, rustfmt)"
if [ ! -x "$HOME/.cargo/bin/rustup" ]; then
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
    | sh -s -- -y --no-modify-path --default-toolchain stable --profile default \
    || warn "rustup install failed — see https://rustup.rs"
fi
if [ -x "$HOME/.cargo/bin/rustup" ]; then
  "$HOME/.cargo/bin/rustup" component add rust-analyzer clippy rustfmt \
    && echo "  stable: rust-analyzer clippy rustfmt" \
    || warn "run 'rustup component add rust-analyzer clippy rustfmt' by hand"
fi

# 13. manual checklist ------------------------------------------------------
say "Done — remaining MANUAL steps (host-/secret-specific, not automated):"
cat <<'EOF'

  [ ] /etc files: copy system-config/system/* into place, but REGENERATE
      fstab & crypttab for THIS disk (UUIDs/LUKS differ). Safe to copy as-is:
      hostname, hosts, locale.conf, vconsole.conf, nsswitch.conf,
      systemd/zram-generator.conf, dracut.conf.d/*, sysctl.d/*,
      default/earlyoom,
      systemd/system/docker.slice, systemd/system/docker.service.d/*.
      Fix the username + repo path in pacman.d/hooks/pkglist-refresh.hook,
      then: sudo cp .../pkglist-refresh.hook /etc/pacman.d/hooks/

  [ ] OOM protection: sudo systemctl enable --now earlyoom
      (config: /etc/default/earlyoom — copy from system-config/system/)
      systemd-oomd is deliberately NOT used here; see that file for why.

  [ ] Secrets: create ~/.local/share/secrets.env (sourced by zprofile).

  [ ] Backups: create ~/.local/share/restic.env (S3 repo + credentials —
      run bin/restic-backup for the template), then 'bin/restic-backup init'
      unless the repo already exists. The daily timer is enabled above and
      skips quietly until restic.env exists.
  [ ] Mail archive: create ~/.local/share/mail-archive.env (chmod 600: a nas=
      line and one account=password line per password IMAP account — see
      mail/README.md), authorise this machine's ssh key on the NAS, and copy
      each <account>/index.sqlite back from the NAS into
      ~/.local/share/mail-archive/. The daily timer is enabled above and
      skips quietly until the env file exists.

  [ ] GPG key: import your secret key (git signs commits by default), e.g.
      gpg --import < key.asc
      gitconfig's gpg.program is an ABSOLUTE path to bin/gpg-sign-glow (the
      glow-on-sign wrapper). If this repo lives anywhere other than
      /home/kannar/git/kannar/nunux, repoint it or signing fails on every
      commit: git config --global gpg.program "$PWD/bin/gpg-sign-glow"
      (or set it back to plain 'gpg' to drop the glow).

  [ ] osquery (Fleet agent, AUR osquery-bin): copy /etc/osquery/{osquery.flags,
      osquery.conf,fleet.pem,secret.txt} from the old machine (root, 600; the
      enroll secret is why they are not in this repo), then
      sudo systemctl restart osqueryd. Without them it starts unenrolled.

  [ ] SSH keys: restore ~/.ssh/ keys — git pushes over SSH (github:/clever: rewrites).

  [ ] Coursier/JVM: run 'cs setup' (zprofile expects a coursier-installed JDK).

  [ ] Reboot into the gdm → sway session.
EOF
