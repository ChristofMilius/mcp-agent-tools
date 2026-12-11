# mcp-agent-tools

Coordinating repository for a stack of MCP agent tools. This repo is the
**index**, not a container: it holds none of the stack's tool code, and it does
not download or pin any. Each tool is an independent repository listed in
`stack.toml`, and you clone the ones you actually want. What lives here is the
manifest plus two standalone helpers that belong to no tool: a stdlib-only
launcher checker (`tools/launch_check.py`, tests in `tests/`) and an orphaned
opencode server reaper (`tools/reap_orphaned_opencode.ps1`).

Nothing in this repository can go stale. There is no recorded commit to fall
behind, no submodule to re-point, and nothing to bump.

## Stack

`stack.toml` is the single source of truth. This table is a reading of it.

| Tool | Clone as | Purpose |
|---|---|---|
| mcp-agent-docparser | `mcp_agent_docparser` | SDK documentation extractor MCP server — probe a docs site, save parsing receipts, emit clean timestamped .md files. |
| mcp-agent-mail | `mcp_agent_mail` | Encrypted email + PGP MCP server — read/send/reply mail, contact book with key provenance, archive & search. Keys and bodies never reach the model context window. |
| mcp-agent-openjev | `mcp_agent_openjev` | Local typed probabilistic decision service — Choice/Noul/Score with calibrated probabilities, as an MCP server + CLI. |
| mcp-agent-playwright | `mcp_agent_playwright` | Playwright browser automation MCP server — drives its own browser or attaches to a running Brave/Chrome over CDP. |
| mcp-agent-transcriber | `mcp_agent_transcriber` | Video transcription MCP server — grab a direct transcript from tube platforms or download audio and transcribe with local Whisper. |
| mcp-agent-tts | `mcp_agent_tts` | General local text-to-speech MCP harness with switchable Chatterbox and LFM3 backends. |

## Launcher checker

`tools/launch_check.py` checks LM Studio MCP launch configurations before LM
Studio tries to spawn a server. It reads `stack.toml` for the tool inventory.
When a tool's checkout sits one level below this repository root — at the path
named by its `directory` entry — the checker also reads that tool's
`pyproject.toml` with the standard-library `tomllib` and treats it as
authoritative; otherwise it uses the launch details recorded in the manifest. It
therefore runs on a bare clone of this repository with no tool sources present,
reporting each absent tool as `inventory-source-absent` (informational). The
checker derives the console-script name and package from the script target; it
does not maintain a hardcoded tool list. It accepts both documented
`uv --project <dir> run python -m <package> [subcommand]` and
`uv --project <dir> run <console-script> [subcommand]` forms when their
preconditions exist. Configured subcommands are verified against the server's
own `--help` output.

LM Studio app configs are discovered below the user's home directory. Both
`mcpServers` and the current `servers` list key are accepted. The checker also
validates enabled state, stdio transport, project and working directories,
known names, duplicate entries, malformed JSON, and small launch-argument
typos. A tool that is not configured in an app is informational, not a
failure. Valid module/script alternatives and equivalent path spellings are
reported as informational rather than rewritten.

Run it from the repository root with no environment or dependencies:

```bash
python tools/launch_check.py
python tools/launch_check.py --diff
python tools/launch_check.py --app bionic
python tools/launch_check.py --json
python tools/launch_check.py --log-file logs/launch_check.log
```

The command exits with status 1 when any `FAIL` is present. `--diff` prints a
unified diff and never writes. `--apply` is explicit, writes only unambiguous
near-match launch repairs atomically, and logs every change; it never invents or
changes a server UUID, adds a missing entry, or rewrites an unknown/ambiguous
configuration. `logs/` is ignored by the whitelist `.gitignore`.

The tests live in `tests/` at the repository root and use temporary directories
and fixture JSON only; they never read or write the real LM Studio
configuration:

```bash
python -m unittest
```

### Launch shape: `uv --project`, plus `cwd`

The checker accepts one launch shape: `uv --project <tool-dir> run <target>`,
where `<target>` is `python -m <package>` or the tool's console script, optionally
followed by its subcommand. Two properties of that rule have each cost a
confusing `FAIL`, so they are worth stating outright.

**`--project` does not change the working directory.** It picks where to find
`pyproject.toml`, `uv.lock`, `.venv` and `.python-version`; nothing else. `uv run
--directory <dir>` changes directory *and*, as a consequence, discovers the
project there — same interpreter either way, but a different standing place for
the server process. A harness entry therefore needs `cwd` alongside `--project`:

```json
{
  "command": "uv",
  "args": ["--project", "<tool-dir>", "run", "<console-script>", "<subcommand>"],
  "cwd": "<tool-dir>"
}
```
```

With both set the two flags are interchangeable in effect. Without `cwd`,
`--project` leaves the server in whatever directory the harness started from, and
anything resolved lazily against the process cwd — relative output paths,
`Path("data/...")`, a `.env` found by walking up from cwd — resolves somewhere
else. Settings anchored to the package location are unaffected; `mcp-agent-tts`
pins its `.env` to the package path for exactly that reason.

**`--no-sync` cannot fit a checker-clean entry.** It is a `uv run` flag, so it
must follow `run` — the slot the checker reserves for the launch target. Leaving
it out costs one environment check per spawn (0.17 s measured here), which makes
it an optimisation, not a requirement. Harness examples elsewhere in the stack,
including the `mcp-agent-tts` README, still show `uv run --no-sync --directory`;
that form runs fine, it just cannot be validated by this checker.

A divergence at the first argument — `--directory` where `--project` belongs — is
deliberately not auto-repaired by `--apply`, which only handles path-spelling and
target-form near-misses. Expect a plain `invalid-launch` `FAIL` and edit the flag
by hand.

## Reaper

`tools/reap_orphaned_opencode.ps1` releases what opencode leaves behind when its
desktop app closes. The app spawns `opencode-cli.exe serve --service`; closing
the window does not stop that server, and every local MCP server the run booted
stays resident for as long as the machine is on. The watcher removes the
residue of a run that has already ended:

    app dies -> server is orphaned -> reaper kills the server
             -> each MCP child sees stdin EOF -> each exits cleanly

Only the orphaned server is ever signalled, and only when all of these hold:
its command line matches `serve --service`, its parent PID is no longer live,
it has been continuously orphaned for `-GraceSeconds` (15 s), and it is not the
watcher itself. The MCP children are never killed directly - they exit on
their own on EOF, and killing a launcher would orphan its interpreter instead.

The scheduled task runs `tools/reap_orphaned_opencode-launcher.vbs` via
`wscript.exe` (GUI-subsystem, no console window). The launcher resolves `pwsh`
by absolute path first (`C:\Program Files\PowerShell\7\pwsh.exe`, then the x86
location) with a `pwsh.exe` fallback, verifies the worker script exists, retries
the worker up to 5 times with a 5 s pause, and appends outcomes to
`%LOCALAPPDATA%\opencode-mcp-reaper\launcher.log`. It never raises a dialog
(`On Error Resume Next`) and exits with code 1 on failure.

Register it once at logon (no elevation required for a current-user task). The
30 s delay avoids a logon race where the trigger fires before the desktop/shell
is ready (which can surface a `wscript` "Permission denied" dialog and wedge the
task in `Running` / 0x41301):

```powershell
$a = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument `
    "`"<repo>\tools\reap_orphaned_opencode-launcher.vbs`""
$t = New-ScheduledTaskTrigger -AtLogOn
$t.Delay = 'PT30S'
Register-ScheduledTask -TaskName 'OpenCode-MCP-Reaper' -Action $a -Trigger $t `
    -Description 'Reap orphaned opencode servers so MCP processes are released'
```

Before registering - or after any change - run one pass by hand:

```powershell
pwsh -NoProfile -File .\tools\reap_orphaned_opencode.ps1 -Once -DryRun
```

`-DryRun` logs every decision and kills nothing. The worker log is append-only at
`%LOCALAPPDATA%\opencode-mcp-reaper\reaper.log`; the launcher log is
`%LOCALAPPDATA%\opencode-mcp-reaper\launcher.log`. A running instance never
reloads the script from disk, so restart the scheduled task after editing it.

## Config reloads kill ad-hoc MCP servers

Observed 2026-10-18 with the opencode desktop app, and worth knowing before
editing `~/.config/opencode/opencode.jsonc` while a server is running. Any
write to that file triggers a config reload within seconds. On reload, a
server that is not explicitly enabled in the file is disconnected — and never
reconnected. Enabling a server ad hoc via `/mcps` therefore survives only
until the next config edit: every write to the file is a silent kill switch
for it. Re-enable via `/mcps` afterwards; the respawned server picks up the
changed config — changing an environment variable and setting the server
enabled again brought it back with the new value within seconds.

Two related quirks:

- The `/mcps` enable toggle is not persisted. It works immediately, but the
  file keeps its old state, so the next reload re-asserts the file and drops
  the server again. Expected behaviour, not a bug to chase.
- The file's `"enabled": false` spelling is legacy. The V2 docs prescribe
  `"disabled": true` (an absent field means connect); the current build still
  honours the legacy field, as the reload repro above proves. Migration is
  optional cleanup — prefer the V2 spelling when a block is edited anyway,
  and do not mix the two spellings.

This is why every MCP server in this stack stays disabled by default, which
in turn keeps the orphaned-server leak above small: the reaper only fires
after the app dies, never mid-session, so a server left permanently enabled
can still duplicate once per booted location while the app stays open. Do
not leave a server permanently enabled just to survive config edits — enable
on demand for testing, and expect it to go away after the next config change.

## Stack manifest

**Add a tool** — push the tool's own repository to GitHub first, then add one
`[[tool]]` block to `stack.toml`:

```toml
[[tool]]
name = "mcp-agent-foo"
directory = "mcp_agent_foo"
repository = "https://github.com/<owner>/<repo>.git"
branch = "master"
project_name = "mcp-agent-foo"
script_name = "mcp-agent-foo"
target_module = "mcp_agent_foo:main"
purpose = "One line on what it does."
```

Then add the row to the table above. `directory`, `project_name`, `script_name`
and `target_module` are the required fields; `name`, `repository`, `branch` and
`purpose` are for humans. Copy `project_name` and `target_module` out of the
tool's own `pyproject.toml` so the two agree.

**Get a tool.** Clone it wherever you want it:

```bash
git clone https://github.com/ChristofMilius/mcp-agent-openjev.git
```

A tool does not need to live here at all — the manifest describes every tool
either way. For the checker to read a tool's own `pyproject.toml`, place that
checkout one level below this repository root, at the `directory` path from
`stack.toml`; otherwise the manifest is used.

**Update a tool.** Nothing to do here. The tool's own repository is the source
of truth for its code, and this manifest cannot fall behind it.

## Why a manifest and not submodules

This repository used to track each tool as a git submodule. That was replaced
because a submodule cannot do the one thing a coordinator wants: stay current
without ceremony.

A submodule entry in a git tree is a **gitlink** — mode `160000` holding one
commit SHA. Git has no way to record "this tracks a branch", so the tree always
names a commit and goes stale the moment the tool's `master` moves. Keeping it
current meant either remembering to bump five pointers by hand, or adding a
scheduled workflow to bump them for you, which then needed reviewing, and could
still record a pointer to a commit that had not been pushed yet.

A manifest holds no version, so there is nothing to be out of date. The costs
are real and worth stating plainly:

- `git clone` of this repository no longer gives you the stack. Clone the tools
  you want.
- There is no git-enforced "these six versions work together". If that matters,
  record it by hand in the table below.

### Last verified combination

Updated deliberately when you test the stack, not on every commit.

| Tool | Verified at |
|---|---|
| mcp-agent-docparser | _(not recorded)_ |
| mcp-agent-mail | _(not recorded)_ |
| mcp-agent-openjev | _(not recorded)_ |
| mcp-agent-playwright | _(not recorded)_ |
| mcp-agent-transcriber | _(not recorded)_ |