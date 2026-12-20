#!/usr/bin/env bash
#
# apply.sh — link every tracked dotfile in this repo to its live path.
#
# Idempotent: paths already pointing at this repo are left alone. A pre-existing
# *real* file is renamed to <path>.bak before linking; a stale symlink is just
# repointed. Run it after cloning on a new machine, or after adding an entry to
# the MAP table below.
#
#   ./apply.sh                     link everything
#   ./apply.sh --dry-run           show what would happen, change nothing
#   ./apply.sh --profile desktop   force the machine profile (laptop|desktop)
#
# The machine profile picks what differs between the laptop and a desktop
# (ocean): ~/.config/sway/profile links to config/sway/profile/<profile>,
# which holds the outputs, swayidle, battery-watch and which waybar layout to
# start. Without --profile: the profile already linked, else laptop when the
# machine has a battery, desktop otherwise.
#
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY=0
PROFILE=
usage() { printf 'usage: %s [--dry-run|-n] [--profile laptop|desktop]\n' "${0##*/}" >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run|-n) DRY=1 ;;
    --profile)    [ $# -ge 2 ] || usage; PROFILE=$2; shift ;;
    --profile=*)  PROFILE=${1#--profile=} ;;
    *)            usage ;;
  esac
  shift
done
valid_profile() { case "$1" in laptop|desktop) [ -f "$REPO/config/sway/profile/$1" ] ;; *) false ;; esac; }
if [ -n "$PROFILE" ]; then
  valid_profile "$PROFILE" || { printf 'unknown profile: %s\n' "$PROFILE" >&2; usage; }
else
  # Keep the profile already linked, if it still exists; else guess.
  current=$(readlink "$HOME/.config/sway/profile" 2>/dev/null || true)
  case "$current" in "$REPO"/config/sway/profile/*) PROFILE=${current##*/} ;; esac
  if ! valid_profile "$PROFILE"; then
    if compgen -G '/sys/class/power_supply/BAT*' >/dev/null; then PROFILE=laptop; else PROFILE=desktop; fi
  fi
fi

# repo-relative path  ->  live path. The config/ subtree mirrors ~/.config;
# the rest are home dotfiles with irregular names, so the mapping is explicit.
# Add a line here when you bring a new dotfile under version control.
#
# Not listed on purpose:
#   npmrc, wgetpaste.conf  — skip-worktree templates, no live copy (see .gitignore)
#   bin/, mtmux            — referenced by absolute path, never symlinked
#   system-config/, paludis-config/, kernelconfig, doc/  — read-only snapshots
MAP=(
  "bashrc                  $HOME/.bashrc"
  "zshrc                   $HOME/.zshrc"
  "zprofile                $HOME/.zprofile"
  "vimrc                   $HOME/.vimrc"
  "gitconfig               $HOME/.gitconfig"
  "psqlrc                  $HOME/.psqlrc"
  "tmux                    $HOME/.tmux.conf"
  "bat                     $HOME/.bat.conf"
  "sshconfig               $HOME/.ssh/config"
  "gpg-agent.conf          $HOME/.gnupg/gpg-agent.conf"
  "config/sway/config      $HOME/.config/sway/config"
  "config/sway/profile/$PROFILE  $HOME/.config/sway/profile"
  "config/gammastep/config.ini  $HOME/.config/gammastep/config.ini"
  "config/kanshi/config    $HOME/.config/kanshi/config"
  "config/swaylock/config  $HOME/.config/swaylock/config"
  "config/swaync/config.json  $HOME/.config/swaync/config.json"
  "config/swaync/style.css  $HOME/.config/swaync/style.css"
  "config/waybar           $HOME/.config/waybar"
  "config/starship.toml    $HOME/.config/starship.toml"
  "config/htop/htoprc      $HOME/.config/htop/htoprc"
  "config/mimeapps.list    $HOME/.config/mimeapps.list"
  "config/wireplumber/wireplumber.conf.d/51-bluez.conf  $HOME/.config/wireplumber/wireplumber.conf.d/51-bluez.conf"
  "config/wireplumber/wireplumber.conf.d/52-alsa-names.conf  $HOME/.config/wireplumber/wireplumber.conf.d/52-alsa-names.conf"
  "config/pipewire/pipewire.conf.d/99-rnnoise.conf  $HOME/.config/pipewire/pipewire.conf.d/99-rnnoise.conf"
  "config/pipewire/pipewire.conf.d/10-min-quantum.conf  $HOME/.config/pipewire/pipewire.conf.d/10-min-quantum.conf"
  "config/systemd/user/restic-backup.service  $HOME/.config/systemd/user/restic-backup.service"
  "config/systemd/user/restic-backup.timer    $HOME/.config/systemd/user/restic-backup.timer"
  "config/systemd/user/tcc-snapshot.service   $HOME/.config/systemd/user/tcc-snapshot.service"
  "config/systemd/user/tcc-snapshot.path      $HOME/.config/systemd/user/tcc-snapshot.path"
  "config/systemd/user/yubikey-glow.service   $HOME/.config/systemd/user/yubikey-glow.service"
  "config/systemd/user/battery-watch.service  $HOME/.config/systemd/user/battery-watch.service"
  "config/systemd/user/disk-watch.service     $HOME/.config/systemd/user/disk-watch.service"
  "config/systemd/user/bt-watch.service       $HOME/.config/systemd/user/bt-watch.service"
  "config/systemd/user/metrics-log.service    $HOME/.config/systemd/user/metrics-log.service"
  "config/systemd/user/weekly-report-nag.service  $HOME/.config/systemd/user/weekly-report-nag.service"
  "config/systemd/user/weekly-report-nag.timer    $HOME/.config/systemd/user/weekly-report-nag.timer"
  "config/systemd/user/mail-archive.service   $HOME/.config/systemd/user/mail-archive.service"
  "config/systemd/user/mail-archive.timer     $HOME/.config/systemd/user/mail-archive.timer"
  "config/systemd/user/gitlab-mail-hourly.service  $HOME/.config/systemd/user/gitlab-mail-hourly.service"
  "config/systemd/user/gitlab-mail-hourly.timer    $HOME/.config/systemd/user/gitlab-mail-hourly.timer"
  "config/systemd/user/tmux-sessions-save.service  $HOME/.config/systemd/user/tmux-sessions-save.service"
  "config/systemd/user/tmux-sessions-save.timer    $HOME/.config/systemd/user/tmux-sessions-save.timer"
  "claude/statusline.sh    $HOME/.claude/statusline.sh"
  "claude/settings.json    $HOME/.claude/settings.json"
  "claude/WS1.md           $HOME/.claude/WS1.md"
  "claude/commands/commit.md  $HOME/.claude/commands/commit.md"
  "claude/agents           $HOME/.claude/agents"
  "claude/hooks            $HOME/.claude/hooks"
  "claude/skills/can-i-close  $HOME/.claude/skills/can-i-close"
  "claude/skills/ask          $HOME/.claude/skills/ask"
  "claude/skills/state        $HOME/.claude/skills/state"
  "codex/config.toml       $HOME/.codex/config.toml"
  "codex/hooks             $HOME/.codex/hooks"
)

link() {
  local src="$REPO/$1" dst="$2"

  if [ ! -e "$src" ]; then
    printf '  MISS  %s (not in repo)\n' "$1"
    return
  fi
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    printf '  ok    %s\n' "${dst/#$HOME/\~}"
    return
  fi

  local parent; parent="$(dirname "$dst")"
  # An older layout linked whole directories (~/.claude/commands -> the repo's
  # claude/commands). Through such a parent, $dst IS the repo file: moving it
  # to .bak and linking it to itself replaced the tracked file with a
  # self-referential symlink (seen on ocean, 2026-11-18). Stop and say so.
  case "$(realpath -m "$parent")/" in
    "$REPO"/*)
      printf '  SKIP  %s (%s is a symlink into this repo: replace it with a real directory, then re-run)\n' \
        "${dst/#$HOME/\~}" "${parent/#$HOME/\~}"
      return 0 ;;
  esac
  if [ "$DRY" -eq 0 ]; then
    mkdir -p "$parent"
    # gpg/ssh refuse a homedir more permissive than 700; mkdir honors umask (755)
    case "$parent" in "$HOME/.gnupg"|"$HOME/.ssh") chmod 700 "$parent" ;; esac
  fi

  if [ -L "$dst" ]; then
    # stale/broken symlink — not precious, just replace it
    [ "$DRY" -eq 0 ] && rm "$dst"
  elif [ -e "$dst" ]; then
    local bak="$dst.bak"
    [ -e "$bak" ] && bak="$dst.bak.$(date +%s)"
    printf '  bak   %s -> %s\n' "${dst/#$HOME/\~}" "${bak/#$HOME/\~}"
    [ "$DRY" -eq 0 ] && mv "$dst" "$bak"
  fi

  printf '  link  %s\n' "${dst/#$HOME/\~}"
  [ "$DRY" -eq 0 ] && ln -s "$src" "$dst"
  return 0
}

# Codex does not discover symlinked skills. Keep repository copies canonical,
# but materialize each skill's two required files below ~/.codex/skills.
copy_skill() {
  local skill_name="$1"
  local src="$REPO/codex/skills/$skill_name" dst="$HOME/.codex/skills/$skill_name"
  local src_file dst_file target
  # Set when $dst is about to be removed/backed up below, so the files must be
  # recreated regardless of content. Without it a dry run would compare against
  # a $dst that the real run would already have deleted -- and in the symlink
  # case would compare $src with itself and report a misleading "ok".
  local recreate=0

  if [ ! -f "$src/SKILL.md" ] || [ ! -f "$src/agents/openai.yaml" ]; then
    printf '  MISS  codex/skills/%s (incomplete skill source)\n' "$skill_name"
    return
  fi

  if [ -L "$dst" ]; then
    target="$(readlink "$dst")"
    if [ "$target" != "$src" ]; then
      printf '  SKIP  %s (points outside this repo)\n' "${dst/#$HOME/\~}"
      return
    fi
    printf '  unlnk %s\n' "${dst/#$HOME/\~}"
    recreate=1
    [ "$DRY" -eq 0 ] && rm "$dst"
  elif [ -e "$dst" ] && [ ! -d "$dst" ]; then
    local bak="$dst.bak"
    [ -e "$bak" ] && bak="$dst.bak.$(date +%s)"
    printf '  bak   %s -> %s\n' "${dst/#$HOME/\~}" "${bak/#$HOME/\~}"
    recreate=1
    [ "$DRY" -eq 0 ] && mv "$dst" "$bak"
  fi

  [ "$DRY" -eq 0 ] && mkdir -p "$dst/agents"
  for src_file in "$src/SKILL.md" "$src/agents/openai.yaml"; do
    dst_file="$dst/${src_file#"$src/"}"
    if [ "$recreate" -eq 0 ] && [ -f "$dst_file" ] && cmp -s "$src_file" "$dst_file"; then
      printf '  ok    %s\n' "${dst_file/#$HOME/\~}"
    else
      printf '  sync  %s\n' "${dst_file/#$HOME/\~}"
      [ "$DRY" -eq 0 ] && install -m 644 "$src_file" "$dst_file"
    fi
  done
  return 0
}

printf 'Linking dotfiles from %s (profile %s)%s\n' "$REPO" "$PROFILE" "$([ "$DRY" -eq 1 ] && echo '  (dry run)')"
for entry in "${MAP[@]}"; do
  read -r repo_path live_path <<< "$entry"
  link "$repo_path" "$live_path"
done
for skill_name in commit patch-and-deploy; do
  copy_skill "$skill_name"
done

# ~/.claude/CLAUDE.md is untracked (it also holds machine-local imports), but
# the instruction files linked above only take effect if it imports them.
# Append any missing import; never rewrite the file.
for f in WS1.md; do
  if grep -qxF "@$f" "$HOME/.claude/CLAUDE.md" 2>/dev/null; then
    printf '  ok    ~/.claude/CLAUDE.md imports %s\n' "$f"
  else
    printf '  add   @%s to ~/.claude/CLAUDE.md\n' "$f"
    [ "$DRY" -eq 0 ] && printf '\n@%s\n' "$f" >> "$HOME/.claude/CLAUDE.md"
  fi
done

# Secret-scanning pre-commit hook. Set per-repo, never globally: core.hooksPath
# is winner-takes-all, so a global value would silently disable every other
# repo's own hooks. .git/config is untracked, hence re-running this on a fresh
# clone is what installs it.
if [ "$(git -C "$REPO" config core.hooksPath)" = "githooks" ]; then
  printf '  ok    core.hooksPath -> githooks\n'
else
  printf '  set   core.hooksPath -> githooks\n'
  [ "$DRY" -eq 0 ] && git -C "$REPO" config core.hooksPath githooks
fi

printf 'done.\n'
