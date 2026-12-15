# Compute: ws1 first, then ocean (80 %), then lagoon (30 %)

Three machines can do heavy work. The session on the laptop stays the advisor (talking to the user, planning, reading, small edits, reviewing results); builds, test suites and writing subagents go elsewhere, in this order:

| Machine | What | Share the user allows | How |
|---|---|---|---|
| `ws1` | Clever Cloud workstation VM: 32 cores, 62G RAM, ~460G encrypted home; `ssh ws1` (root) or `ssh kannar@ws1` | all of it | `bin/ws1` (below) |
| `ocean` | the user's home desktop (see HOSTS.md): 16 cores, 31G; it also runs production services (the private HOSTS.md says which) | **80 %** of CPU, 16G, low priority | `bin/ocean-run` |
| `lagoon` | this laptop: 24 cores, 124G; it has frozen under unbounded load before, and the user works on it | **30 %** of CPU, 32G, low priority | `bin/lagoon-run` |

The helpers are in `/home/kannar/git/kannar/nunux/bin/` (not on `$PATH`, call them by absolute path). The status line shows each machine's load (1-minute load average / cores) next to its allowance, from a cache that `bin/compute-load` refreshes every 30 s: `ws1 61% (3) ocean 3% lagoon 15% (2) pacific 24%` (load, then the work in progress when there is any: active work sites on ws1 and ocean, Claude sessions + subagents on lagoon, running `xcodebuild`s on pacific), colored against the allowance (pacific, the iOS build Mac, is not an offload target: shown for information, colored against all of it); an unreachable machine is struck through, without figures.

## Rule

Before launching a subagent, a build, a test suite or anything else that will keep cores busy for more than a minute or so, run `ws1 load`.

- **`free` (exit 0): run it on ws1.**
- **`busy` (exit 1) or unreachable (exit 2): use ocean** if it answers (it is only reachable on the home network or through the home VPN, see HOSTS.md), **else lagoon**, always through their capped helper, never an unbounded command; say in one line where it went and why. Several jobs can be spread over the three at once (the user did that on 2026-10-30).
- Never run an uncapped heavy command on lagoon, and never exceed ocean's cap: it would slow the production services it runs.

## ocean and lagoon

- `ocean-run sync` copies the current git tree (tracked + untracked-but-not-ignored files, tar over ssh: lagoon has no rsync, so files deleted here stay there; incremental since 2026-12-15: only the files whose size, mtime or mode differ from the copy travel) to the same path under `~` on ocean; each sync also deletes, in the background, the copies' `target/` dirs untouched for 7 days (`OCEAN_PRUNE_DAYS`), except the synced repo and those an agent runs in (since 2026-11-29, after ~430G of them filled ocean's SSD); `ocean-run exec '<cmd>'` syncs, then runs the command there in the same subdirectory inside `systemd-run --user --scope --slice=ocean-agents.slice nice -n 10`. That user slice holds every `exec` and every agent, and caps them **in total** at `CPUQuota=1280%`, `MemoryHigh=14G`, `MemoryMax=16G` (the script writes `~/.config/systemd/user/ocean-agents.slice` on ocean when it differs; since 2026-11-27, the cap was per command before). Containers an agent starts stay in docker's own cgroup, outside the slice. It runs with Java 21 forced (ocean's default JDK 27 is too new for sbt/Play). Docker works there (testcontainers): never touch the containers already running there (HOSTS.md lists them) and never restart docker.
- `lagoon-run '<cmd>'` runs the command here inside `systemd-run --user --scope -p CPUQuota=720% -p MemoryMax=32G nice -n 10`. The PreToolUse hook still refuses heavy commands while ws1 is free: add `WS1_LOCAL=1` to the command when lagoon is deliberately chosen.
- **Agents on ocean** (since 2026-11-23): `ocean-run run [--wait] -` (brief on stdin) syncs the tree and starts a headless `claude -p` there on the user's own subscription (the same `claude setup-token`, in ocean's `~/.config/anthropic/api-key`; since 2026-12-01, through `aisub run` before), as a transient user service `ocean-agent-<id>` in the same slice as `exec`, so it survives the ssh session; `ocean-run wait <id>`, `result <id>`, `ls` as for ws1. **Up to 3 agents at once, admitted on what is free** (since 2026-11-27; one at a time before, after the OOM of 2026-11-07): `run` starts a new one only with fewer than 3 active, load under 60 % of the 16 cores (75 % of the 80 %), at least 6G left under the slice's 16G, memory pressure (`full avg60`) under 10 %, and none admitted in the last 2 minutes; else it queues (30 s polls, up to `OCEAN_QUEUE_MAX`, 7200 s). The check and the reservation are one step under `flock` on ocean. `ocean-run load` prints the same verdict (exit 0 free, 1 busy, 2 unreachable). An agent that starts next to another gets 4 cargo jobs and jest `--maxWorkers=2` instead of 8 and 4. A budget footer is appended to the brief (one heavy job, never touch the existing containers or the GPU). Use it when ws1 is busy; its edits stay on ocean until collected (`git format-patch` there + scp + `git am`, as for ws1 agents).

A PreToolUse hook (`~/.claude/hooks/ws1-offload.sh`) enforces this in git repos: while ws1 is free it refuses heavy Bash commands (cargo build/test, sbt, docker build, make…) and subagents other than Explore/Plan, saying how to run them on ws1 (a command through `bin/ocean-run` is let through: it already leaves the laptop). When the work truly needs the laptop (a phone on adb, a local-only service, the Mac build slave), retry with `WS1_LOCAL=1` in the command or `[ws1:local]` in the agent prompt, and say why.

Cheap work stays local without checking: searches, reading files, short commands, and agents that only read (Explore, Plan). The point is to move CPU and RAM, not every tool call.

## Agents on ws1

`ws1 run` copies the current git tree to the same path under `/home/kannar` on ws1 and starts a headless `claude -p` there, in the same subdirectory, inside a tmux session, on the user's own Claude subscription: the `claude setup-token` kept in ws1's `~/.config/anthropic/api-key` (mode 600, never print it; since 2026-12-01, when the team registry had no subscription open to ws1's token). `WS1_AISUB=1` borrows one from the registry instead (`aisub run --provider claude`, ai-subscriptions; ws1 and ocean were paired with `aisub login --scope automation` on 2026-11-23); the agent's `out` then starts with aisub's short header (subscription, owner, quota).

```sh
ws1 run --wait - <<'EOF'
<the brief>
EOF
```

- Launch it as a **background** Bash command with `--wait`: it returns when the agent ends and prints its final answer, and several can run in parallel. Without `--wait` it prints the run id at once; `ws1 wait <id>` or `ws1 result <id>` reads the answer later; `ws1 ls` lists runs.
- The agent sees the working tree, uncommitted changes included, but none of this conversation: the brief must stand alone (goal, what done looks like, what is known, constraints, what to send back).
- It runs with `--permission-mode bypassPermissions`. Tell it not to push, and not to touch anything outside its directory.
- **Its edits stay on ws1 until collected**: review `ws1 diff`, then apply with `ws1 diff | git apply` from the same repo. Collect before the next `sync` or `run` of that repo, which overwrites the remote copies of the files it sends. Parallel agents on the same repo share one remote tree, so give them disjoint files or run them one after another.
- Its answer is a report, not a verified fact: check the diff here.
- No fixed number of agents: launch as many as the work needs and let `ws1 run` queue them; it starts the next one only while ws1 has room (load, memory, memory pressure, one start per 2 min so each one's load shows first), with a ceiling of 12 agents.
- `ws1 run` **queues** while ws1 is busy (or a run started less than 2 min ago): it polls every 30 s for up to `WS1_QUEUE_MAX` (7200 s), then gives up. Run it in the background with `--wait`; `--no-queue` refuses at once instead (to send the work to ocean), `--force` skips the check.
- The helper appends a « ws1 resource budget » footer to every brief (8 parallel jobs, jest `--maxWorkers=4`, sbt one module at a time, fewer than 15 containers, nothing big in `/tmp`) and sets `CARGO_BUILD_JOBS`, `RUST_TEST_THREADS`, `NEXTEST_TEST_THREADS` to 8 and `TMPDIR` to the run's directory on disk. Agents run in a tmux server on socket `ws1` (`tmux -L ws1`).
- Once a task's diffs are collected, run `ws1 clean`: it deletes finished runs and the repo copies they left, and keeps any copy with an agent still running in it or with changes not yet in the laptop's tree (`-n` previews). Never pass `--force` unprompted. A copy marked with `ws1 keep` (run in the repo; `ws1 unkeep` lifts it, list in ws1's `~/.ws1/keep`) is never deleted, `--force` included: `cc/axo` is, since 2026-12-09, for its build cache. A run that died without writing `rc` counts as running for `clean`, so its copy stays forever: mark it `echo died > ~/.ws1/runs/<id>/rc` once `ws1 ls` says `died`.

## Builds and tests on ws1

```sh
ws1 sync                        # copy the git tree to the same path under /home/kannar
ws1 exec 'cargo test -p foo'    # run there, in the same subdirectory
```

Only git repos can be synced. `sync` sends tracked and untracked-but-not-ignored files only, and since 2026-12-15 only those whose size, mtime or mode differ from the copy on ws1 (both sides `stat` the list; `tar xp` keeps mtime and mode), so a large repo such as `~/myle-marketing` costs its full size once, then its changes. Ignored files never travel, so the remote `target/` survives as a build cache and gitignored or skip-worktree files stay local; files deleted here are deleted there on the next sync. The host has cargo (rustup's, in `~/.cargo/bin`: `ws1 exec`'s PATH puts a system cargo 1.98.1 in `/usr/host/bin` first, which ignores `rust-toolchain.toml` and fails to load axo's workspace with `default-features = false cannot override workspace's default-features`; call `~/.cargo/bin/cargo` there, seen 2026-12-09), node, gcc, python, java 21 (default; 25 also installed), sbt and docker with compose and buildx; kannar is in the `docker` group. Docker publishes ports on 127.0.0.1 only (the VM is on the internet, with no firewall) and keeps its data in `/data/docker`, outside the encrypted home. Images and container layers are in containerd's store (Docker uses the containerd image store), which lives in `/data/containerd` (`root` in `/etc/containerd/config.toml`, moved there on 2026-10-20 after it had filled the 30G `/`). Watch `/` with `df -h /`: it is small. After the 2026-11-20 freeze the store was left half-broken (fixed 2026-11-21): testcontainers failing with `blob … not found` or `failed to create snapshot: missing parent … bucket: not found` means dead containers whose rw layer is gone (`docker system df` errors on them; `docker rm -f` them) and images whose snapshot chain is broken. Find those with `docker create <image>` on each one (it unpacks without running), then `docker rmi` + `docker pull`. `docker run … true` is not a reliable check. Stopping docker or containerd removes containers started with `--rm`, volumes included.

## Caps (since 2026-11-12)

On 2026-11-12 ws1 thrashed (load 568/32, 2 % memory free, memory pressure 97 %): 4 agents, each with test suites fanned out to 52 testcontainers, jest and sbt, plus a 9G cargo `target/` in `/tmp` (tmpfs, i.e. RAM), no swap. The agent count alone does not bound the load, so:

- **`ws1.slice`** (`/etc/systemd/system/ws1.slice` on ws1): `MemoryHigh=44G`, `MemoryMax=50G`, `MemorySwapMax=12G`, `CPUWeight=50` (lowered on 2026-11-20, backup `ws1.slice.bak-20261120`), around everything kannar's offloaded work does. Its children: `ws1-agents.slice` (`ws1 run` agents and `ws1 exec` commands, started by root's `systemd-run --scope --uid=kannar`, because Clever Cloud's sshd has `UsePAM no`, so kannar's ssh sessions land in `sshd.service` and cannot be capped by themselves) and `ws1-docker.slice` (every container: `cgroup-parent` in `/etc/docker/daemon.json`, with `live-restore: true`; backup `daemon.json.bak-20261112`). Interactive `ws1 sh` stays uncapped.
- **Swap**: 16G of **zram** (`zram-swap.service`, lzo-rle, priority 100): compressed in RAM, so nothing reaches a disk in clear and it works whether the home is locked or not. Until 2026-11-20 it was a 16G file `/home/kannar/.swap` in the encrypted home; that day ws1 froze (sshd stopped answering, reboot needed, 6 runs died): reclaim had to write the swap file through ext4 > dm-crypt > loop > ext4 on `/data`, and `kswapd0`, `jbd2/dm-0` and `jbd2/vdb1` hung for more than 120 s, with no OOM. Never put swap back in the home.
- **systemd-oomd** (enabled 2026-11-20): `ManagedOOMMemoryPressure=kill` at 40 % on `ws1.slice` for 20 s (`/etc/systemd/oomd.conf.d/ws1.conf`) kills the agent scope or container under heaviest reclaim, rather than letting the VM freeze; `ManagedOOMSwap=kill` on `-.slice` past 90 % swap. A run killed this way shows as `died` in `ws1 ls`; `journalctl -u systemd-oomd` on ws1 says which cgroup went.
- `ws1 load` is also `busy` when memory pressure (`full avg60` in `/proc/pressure/memory`) reaches 10 %.

## The encrypted home

`/home/kannar` on ws1 is a LUKS volume whose only key is `~/.local/share/ws1-home.key` on this laptop. After a reboot of the VM it is locked: `ws1 load` then reports `home LOCKED`, and everything else fails because kannar cannot log in. `ws1 unlock` reopens it; do that without asking. Never run `ws1 lock` unprompted, and never print, copy or move the key file: it is the only copy, and without it the home is unrecoverable.

## Limits

- The `ws1` alias logs in as root, on a VM that also runs claude-hive with the user's GitLab bootstrap token. Do not install packages, change its configuration or touch `/data/claude-hive*` unless asked; work as kannar.
- Never copy secrets (`secrets.env`, `*.env`, tokens) to it.
