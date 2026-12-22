# 1MB MassCMD

Put [`1MB-masscmd.sh`](1MB-masscmd.sh) beside the server launcher and run
`chmod +x 1MB-masscmd.sh`. This single script covers console batches and the
old `1MB-massban.sh` workflow. It uses Bash 3.2+ and Python 3.8+ with the
standard SQLite module. Sending also needs tmux and the usual macOS or Linux
command-line tools.

## Everyday use

| Run | What happens |
| --- | --- |
| `./1MB-masscmd.sh` | Choose `cmd`, `ban`, `--help`, `--check` or `q`. Enter selects `cmd`. |
| `./1MB-masscmd.sh --check` | Verify the tmux console without loading a batch or sending input. |
| `./1MB-masscmd.sh cmd` | Preview `commands.txt`, with three seconds between sends. |
| `./1MB-masscmd.sh ban` | Preview `banlist.txt`, with three seconds between silent CMI bans. |
| `./1MB-masscmd.sh cmd event.txt --dry-run` | Validate and preview a different file without contacting tmux. |
| `./1MB-masscmd.sh ban bots.txt --reason "Bot attack" --delay 2` | Override the reason and interval for one run. |

Review the numbered preview, target session, count and delay. Only `y` or
`yes` at the second prompt sends anything. Enter cancels. Confirmation
requires an interactive terminal. To preview either mode offline, add
`--dry-run`. Delays are whole seconds from 0 to 86400, with no wait after
the last command.

Default files live beside the script. Paths you supply are relative to the
directory where you run it. Use UTF-8, one entry per line. Blank lines and
lines beginning with `#` after indentation are skipped. CRLF and a missing
final newline are fine. Both input files stay intact. Keep custom batch files
private too.

### commands.txt

Use trusted Minecraft console commands, one per line without Bash quoting.
Order, repeated commands, embedded spaces and inline `#` characters are kept.

```text
# Check the server
list
tps
lp user .ExamplePlayer info
lp group default info
```

For direct LuckPerms `user` and `u` commands, the script replaces player
names with server UUIDs before confirmation. This includes `lp`,
`luckperms`, `perm`, `perms`, `permission`, `permissions`, their
`luckperms:` forms and both users in `clone`. Group names, permission nodes,
messages and other plugins' arguments stay unchanged. Commands embedded in
other commands are outside this parser. Use UUIDs in those cases.

Names must match a real local username, ignoring case and retaining a
Bedrock player's leading dot. The script reads `plugins/CMI/cmi.sqlite.db`
and `usercache.json` beside the server launcher when present. It excludes
expired cache records and checks CMI's `FakeAccount` flag when available.
It never looks up names online, generates UUIDs from names or uses nicknames.
Missing or conflicting matches and invalid user arguments stop the whole
batch. An explicit, nonzero UUID can be used without a local record. The
named placeholder `%cmi_user_uuid_ExamplePlayer%` uses the same local lookup.
An unqualified placeholder such as `{uuid}` has no recipient in a text file.

### banlist.txt

```text
ExamplePlayer
.ExamplePlayer
```

Java names use 3–16 letters, digits or underscores. Bedrock names start
with a dot followed by 1–16 such characters. Repeated names are skipped
case-insensitively and the first spelling wins. The two example lines are
distinct. Bans use `cmi ban <name> <reason> -s` and the original massban
reason unless overridden. Ban mode does not require the player to be cached
or check whether they are already banned.

## Sending safely

The default session is `mcserver`. If you renamed it in `1MB-start.sh`,
change `session` near the top of MassCMD to match. Start the server from
the same directory and leave the console at its empty `> ` prompt.
Use `./1MB-masscmd.sh --check` to verify the target independently of the
input file. A successful check prints the session and pane ID.

Before each send the script checks for one foreground Java console in
that directory. It follows the process tree on the pane's terminal, so
launching Java through a login shell and the Bash launcher also works.
It verifies the same tmux pane and Java process throughout the batch and refuses
busy, disabled, synchronized or copy-mode panes. Leave the console alone
during a batch.

The preview is the batch that will be sent. Edits take effect on the next
run. Ctrl+C or a failed check stops the batch and reports progress. A tmux
send only confirms that tmux accepted input. Verify the actual results in
Minecraft before retrying. For promotions followed by mail or rewards,
use separate batches if the second step depends on the first succeeding.
Rerunning a file starts at the beginning, so use a separate file for the
remaining lines to avoid duplicate side effects.

Both modes share a directory lock. After an abrupt termination, check that
no batch is still running before removing an empty stale lock with
`rmdir .1MB-masscmd.lock` in the server directory.

## Local checks

From the repository root, run the following checks. The tests use temporary
files, test SQLite databases and stand-ins for tmux, ps and sleep. They
require no Minecraft server or real player data.

```bash
bash -n Resources/Server/1MB-masscmd.sh
shellcheck Resources/Server/1MB-masscmd.sh Resources/Server/tests/1MB-masscmd/fake-console.sh
python3 Resources/Server/tests/1MB-masscmd/test_masscmd.py
```
