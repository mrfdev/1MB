#!/usr/bin/env bash

# @Filename: 1MB-masscmd.sh
# @Version: 1.0.1, build 002
# @Release: December 22nd, 2026
# @Description: Preview and send a batch of Minecraft console commands or CMI bans.
# @Install: chmod +x 1MB-masscmd.sh
# @URL: https://scripts.1moreblock.com/

set -o pipefail
version='1MB MassCMD 1.0.1'
session=mcserver
reason='Stolen accounts not welcome - buy minecraft to play'

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

show_help() {
    printf '%s\n' "$version"
    cat <<'HELP'
Usage:
  ./1MB-masscmd.sh
  ./1MB-masscmd.sh --check
  ./1MB-masscmd.sh cmd [file] [--delay SECONDS] [--dry-run]
  ./1MB-masscmd.sh ban [file] [--reason "Reason"] [--delay SECONDS] [--dry-run]

  cmd         One console command per line in commands.txt (3s apart).
  ban         One username per line in banlist.txt (silent CMI bans, 3s apart).
  --delay     Whole seconds between sends (0 to 86400).
  --reason    Override the ban reason for this batch.
  --dry-run   Check the file and preview the batch offline.
  --check     Verify the tmux console without loading a batch or sending input.
  --version   Show this version.
  --help, -h  Show this help.

With no arguments, press Enter for cmd or type ban. Review the preview and
confirm once to send. Default files live beside this script. Custom paths
are relative to your current directory. Blank lines and # comments are ignored.

Use console syntax, e.g. list or lp user .Example parent add vip. LuckPerms
usernames must resolve locally in CMI SQLite or Paper's usercache.json.
An explicit UUID needs no lookup. Groups and CMI commands are left alone.
Requires Python 3.8+. Sending also needs an idle Java console in tmux, in
the same directory as this script. Check Minecraft for command results.
HELP
}

parse_options() {
    local custom_file='' custom_delay='' custom_reason=''
    case ${1-} in
        --help|-h) show_help; exit 0 ;;
        --version) printf '%s\n' "$version"; exit 0 ;;
        --check)
            (( $# == 1 )) || fail "Use --check on its own."
            check_only
            exit 0 ;;
        cmd) mode=cmd; file="$server_dir/commands.txt" ;;
        ban) mode=ban; file="$server_dir/banlist.txt" ;;
        *) fail "Choose cmd, ban, --check or --help." ;;
    esac
    shift
    dry_run=false
    while (( $# )); do
        case $1 in
            --dry-run)
                [[ $dry_run == false ]] || fail "Specify --dry-run only once."
                dry_run=true ;;
            --delay)
                if [[ -n $custom_delay || ! ${2-} =~ ^(0|[1-9][0-9]{0,4})$ ]] || (( $2 > 86400 )); then
                    fail "Use --delay once with a whole number from 0 to 86400."
                fi
                custom_delay=$2
                shift ;;
            --reason)
                [[ $mode == ban && -z $custom_reason && ${2-} =~ ^[^[:space:]-] && $2 != *[[:cntrl:]]* ]] ||
                    fail "Use --reason once in ban mode with a single line of text."
                custom_reason=$2
                shift ;;
            -*) fail "Unknown option. See --help." ;;
            *)
                [[ -z $custom_file && -n $1 ]] || fail "Specify one input file."
                custom_file=$1 ;;
        esac
        shift
    done
    file=${custom_file:-$file}
    delay=${custom_delay:-3}
    reason=${custom_reason:-$reason}
}

# Use the standard library for strict UTF-8 input and read-only identity lookups.
# Only validated rows cross back to Bash, with tab-separated line, command and note.
prepare_batch() {
    python3 -I -X utf8 - "$server_dir" "$mode" "$file" "$reason" <<'PY'
from datetime import datetime, timezone
from pathlib import Path
import json
import re
import sqlite3
import sys
import uuid

root, mode, source, reason = sys.argv[1:]
root = Path(root)
username = re.compile(r"(?:[A-Za-z0-9_]{3,16}|\.[A-Za-z0-9_]{1,16})")
lp_root = re.compile(
    r"^(?:(?:console|player) *: *)?/?(?:luckperms:)?"
    r"(?:luckperms|lp|perm|perms|permission|permissions)(?= |$)",
    re.I | re.ASCII)
word = re.compile(r"[^ ]+")
uuid_text = re.compile(r"(?:[a-f0-9]{32}|[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})",
                       re.I | re.ASCII)
named_uuid = re.compile(r"%cmi_user_uuid_(.+)%", re.I | re.ASCII)


def canonical(value, line):
    if not isinstance(value, str) or not uuid_text.fullmatch(value) or not uuid.UUID(value).int:
        raise ValueError(f"Invalid LuckPerms UUID on line {line}")
    return str(uuid.UUID(value))


def unquote(token):
    value = token.group()
    if len(value) >= 2 and value[0] in '"“”' and value[-1] in '"“”':
        return value[1:-1]
    return value


def operands(text, number):
    prefix = lp_root.match(text)
    if not prefix:
        return []
    args = list(word.finditer(text, prefix.end()))
    if not args or unquote(args[0]).lower() not in ("user", "u"):
        return []
    clone = len(args) > 2 and unquote(args[2]).lower() == "clone"
    if len(args) < 2 or (clone and len(args) < 4):
        raise ValueError(f"Missing LuckPerms user on line {number}")
    return [args[1], args[3]] if clone else [args[1]]


def read_cmi(names, ids, owners):
    db = root / "plugins/CMI/cmi.sqlite.db"
    if not db.exists():
        return
    con = sqlite3.connect(db.as_uri() + "?mode=ro", uri=True, timeout=2)
    try:
        con.execute("PRAGMA query_only=ON")
        columns = {row[1].lower() for row in con.execute("PRAGMA table_info(users)")}
        if not {"username", "player_uuid"} <= columns:
            raise ValueError(f"Unknown CMI users schema in {db}")
        fake = "FakeAccount" if "fakeaccount" in columns else "0"
        # Query the batch together. Also check cached UUIDs in reverse so a
        # stale Paper name cannot target a renamed CMI account.
        keys = list(names)
        cached = [value.replace("-", "") for values in ids.values() for value in values]
        for start in range(0, max(len(keys), len(cached)), 450):
            block = keys[start:start + 450]
            uuids = cached[start:start + 450]
            marks = ",".join("?" for _ in block) or "NULL"
            reverse = ",".join("?" for _ in uuids) or "NULL"
            sql = (f"SELECT userName, player_uuid, {fake} FROM users "
                   f"WHERE userName COLLATE NOCASE IN ({marks}) "
                   f"OR lower(replace(player_uuid, '-', '')) IN ({reverse})")
            for name, value, is_fake in con.execute(sql, block + uuids):
                key = (name or "").lower()
                if key in names:
                    if is_fake != 0:
                        raise ValueError(f"Unverified CMI account on line {names[key]}")
                    ids[key].add(canonical(value, names[key]))
                if is_fake == 0:
                    owners.setdefault(str(uuid.UUID(value)), set()).add(key)
    finally:
        con.close()


def resolve(names):
    if not names:
        return {}
    ids = {key: set() for key in names}
    owners = {}
    cache = root / "usercache.json"
    if cache.exists():
        entries = json.loads(cache.read_text(encoding="utf-8-sig"))
        if not isinstance(entries, list):
            raise ValueError(f"Invalid Paper user cache in {cache}")
        now = datetime.now(timezone.utc)
        for entry in entries:
            if not isinstance(entry, dict) or not isinstance(entry.get("name"), str):
                raise ValueError(f"Invalid Paper user cache entry in {cache}")
            if not entry["name"].isascii():
                continue
            if "expiresOn" in entry:
                expires = datetime.strptime(str(entry["expiresOn"]), "%Y-%m-%d %H:%M:%S %z")
                if expires <= now:
                    continue
            key = entry["name"].lower()
            if key in names:
                ids[key].add(canonical(entry.get("uuid"), names[key]))
            value = entry.get("uuid")
            if isinstance(value, str) and uuid_text.fullmatch(value):
                owners.setdefault(str(uuid.UUID(value)), set()).add(key)
    read_cmi(names, ids, owners)
    result = {}
    errors = []
    for key, choices in ids.items():
        if len(choices) != 1:
            issue = "conflicting UUIDs" if choices else "no local UUID"
            errors.append(f"  line {names[key]}: {issue}")
            continue
        value = choices.pop()
        if owners[value] != {key}:
            errors.append(f"  line {names[key]}: conflicting names for this UUID")
        result[key] = value
    if errors:
        raise ValueError("Check these LuckPerms users before retrying:\n" + "\n".join(errors))
    return result


def prepare():
    rows, names, resolved, seen = [], {}, {}, set()
    duplicates = 0
    data = Path(source).read_bytes().decode("utf-8-sig")
    for number, line in enumerate(data.split("\n"), 1):
        if line.endswith("\r"):
            line = line[:-1]
        text = line.strip(" \t")
        if not text or text.startswith("#"):
            continue
        if re.search(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]", text):
            raise ValueError(f"Invalid control character on line {number}")
        targets = []
        if mode == "ban":
            if not username.fullmatch(text):
                raise ValueError(f"Invalid username on line {number}")
            if text.lower() in seen:
                duplicates += 1
                continue
            seen.add(text.lower())
        else:
            for target in operands(text, number):
                raw = unquote(target)
                if not raw.isascii():
                    raise ValueError(f"Invalid LuckPerms user on line {number}")
                key = raw.lower()
                placeholder = named_uuid.fullmatch(key)
                if placeholder:
                    key = placeholder[1]
                if uuid_text.fullmatch(key) and not placeholder:
                    resolved[key] = canonical(key, number)
                elif re.fullmatch(r"\.?[a-z0-9_]{1,16}", key):
                    names.setdefault(key, f"{number} ({raw})")
                else:
                    raise ValueError(f"Invalid LuckPerms user on line {number}")
                targets.append((target, key))
        rows.append((number, text, targets))
    if not rows:
        raise ValueError(f"No entries in {source}")
    resolved.update(resolve(names))
    print(duplicates)
    for number, text, targets in rows:
        note = ""
        if mode == "ban":
            note = text
            text = f"cmi ban {text} {reason} -s"
        elif any(key in names for _, key in targets):
            note = " -> ".join(target.group() for target, _ in targets)
        for target, key in reversed(targets):
            text = text[:target.start()] + resolved[key] + text[target.end():]
        print(number, text, note, sep="\t")


try:
    prepare()
except (OSError, ValueError, sqlite3.Error) as error:
    sys.exit(f"Error: {error}. Nothing sent.")
PY
}

read_batch() {
    local rows line text note
    type -P python3 >/dev/null || fail "Install Python 3 to validate the input file."
    [[ -f $file && -r $file ]] || fail "Cannot read file: $file"
    rows=$(prepare_batch) || exit 1
    commands=()
    lines=()
    notes=()
    {
        IFS= read -r duplicates
        while IFS=$'\t' read -r line text note; do
            lines+=("$line")
            commands+=("$text")
            notes+=("$note")
        done
    } <<< "$rows"
    count=${#commands[@]}
}

preview() {
    local i total=$(( (count-1)*delay ))
    label='command'
    printf '%s\nMode: %s   Session: %s\nFile: %s\n' "$version" "$mode" "$session" "$file"
    if [[ $mode == ban ]]; then
        label=ban
        printf 'Reason: %s   Silent: yes\n' "$reason"
        if (( duplicates == 1 )); then
            printf '1 duplicate skipped\n'
        else
            printf '%d duplicates skipped\n' "$duplicates"
        fi
    fi
    (( count == 1 )) || label+=s
    printf '\n'
    for ((i=0; i<count; i++)); do
        if [[ $mode == cmd && -n ${notes[i]} ]]; then
            printf '      LuckPerms user: %s\n' "${notes[i]}"
        fi
        printf '%3d | %s\n' "${lines[i]}" "${commands[i]}"
    done
    printf '\n%d %s, %ds apart. Total delay: %ds' "$count" "$label" "$delay" "$total"
    if (( total >= 60 )); then printf ' (%dm %02ds)' "$((total/60))" "$((total%60))"; fi
    printf '.\n'
}

require_tools() {
    local tool
    for tool in "$@"; do
        type -P "$tool" >/dev/null || fail "Required tool missing: $tool."
    done
}

# Older launchers start Bash inside a tmux login shell. Follow the parent
# chain on this terminal instead of assuming Java is the pane's direct child.
check_console() {
    local format panes name tmux_pid id owner tty dead in_mode disabled synced y x path
    local java identity='' row prompt matched=false
    format='#{session_name}|#{pid}|#{pane_id}|#{pane_pid}|#{pane_tty}|#{pane_dead}|#{pane_in_mode}|#{pane_input_off}|#{pane_synchronized}|#{cursor_y}|#{cursor_x}|#{pane_current_path}'
    panes=$(tmux list-panes -s -t "=$session" -F "$format") || fail "Cannot inspect tmux session $session."
    while IFS='|' read -r name tmux_pid id owner tty dead in_mode disabled synced y x path; do
        [[ $name == "$session" && $id =~ ^%[0-9]+$ && $path == "$server_dir" ]] || continue
        [[ $owner =~ ^[0-9]+$ && $tmux_pid =~ ^[0-9]+$ && $tty == /dev/* && $dead == 0 ]] || continue
        matched=true
        java=$(ps -ww -t "$tty" -o pid=,ppid=,pgid=,tpgid=,comm= |
            awk -v owner="$owner" '
                { parent[$1] = $2 }
                $3 > 0 && $3 == $4 && $0 ~ /[ \/]java *$/ { candidate[$1] = 1 }
                END {
                    for (pid in candidate) {
                        p = pid
                        for (depth = 0; depth < NR && (p in parent); depth++) {
                            if (p == owner) { print pid; break }
                            p = parent[p]
                        }
                    }
                }
            ') || fail "Cannot inspect processes for pane $id."
        [[ -n $java ]] || continue
        [[ -z $identity && $java =~ ^[0-9]+$ ]] || fail "More than one possible Java console."
        [[ $in_mode == 0 && $disabled == 0 && $synced == 0 ]] || fail "Pane $id is busy, disabled or synchronized."
        [[ $x == 2 && $y =~ ^[0-9]+$ ]] || fail "Console $id is not at an empty prompt."
        pane=$id
        row=$y
        identity="$tmux_pid:$id:$owner:$java"
    done <<< "$panes"
    [[ $matched == true ]] || fail "No live tmux pane in $session matches directory $server_dir."
    [[ -n $identity ]] || fail "No foreground Java console in tmux $session for $server_dir."
    [[ -z $pinned || $pinned == "$identity" ]] || fail "The console changed during this batch."
    pinned=$identity
    prompt=$(tmux capture-pane -p -t "$pane" -S "$row" -E "$row") || fail "Cannot check pane $pane."
    [[ $prompt == '>' ]] || fail "Console $pane is not at an empty prompt."
}

check_only() {
    local pinned='' pane=''
    require_tools tmux ps awk
    check_console
    printf 'Verified idle Java console in tmux %s, pane %s. Nothing sent.\n' "$session" "$pane"
}

finish_batch() {
    rmdir "$lock" || printf 'Could not release %s\n' "$lock" >&2
    if (( $1 != 0 && sent < count )); then
        printf '\nStopped. %d/%d sent. Check line %d and the console before retrying.\n' \
            "$sent" "$count" "${lines[sent]}" >&2
    fi
}

send_batch() {
    local i pinned='' pane=''
    require_tools tmux ps awk mkdir rmdir
    if (( count > 1 && delay > 0 )); then
        require_tools sleep
    fi
    sent=0
    lock="$server_dir/.1MB-masscmd.lock"
    if ! mkdir -m 700 "$lock" 2>/dev/null; then
        [[ ! -e $lock ]] || fail "A batch is already running or a stale lock exists: $lock"
        fail "Cannot create a batch lock in $server_dir."
    fi
    trap 'finish_batch "$?"' EXIT
    trap 'exit 130' INT
    trap 'exit 129' HUP
    trap 'exit 143' TERM
    for ((i=0; i<count; i++)); do
        check_console
        # A single literal argument includes Enter. This also keeps a final
        # semicolon in the command from being parsed as a tmux separator.
        tmux send-keys -t "$pane" -l -- "${commands[i]}"$'\r' ||
            fail "tmux send failed."
        sent=$((i+1))
        if [[ $mode == ban ]]; then
            printf '[%d/%d] Sent ban command for %s (line %d)\n' "$sent" "$count" "${notes[i]}" "${lines[i]}"
        else
            printf '[%d/%d] Sent line %d to %s\n' "$sent" "$count" "${lines[i]}" "$pane"
        fi
        if (( delay > 0 && i+1 < count )); then
            sleep "$delay" || fail "Interrupted while waiting."
        fi
    done
    printf 'Sent %d/%d to tmux. Check the Minecraft console for results.\n' "$count" "$count"
}

server_dir=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || fail "Cannot find server directory."
if (( $# == 0 )); then
    [[ -t 0 ]] || { show_help; exit 0; }
    printf 'cmd, ban, --help, --check or q? (Enter for cmd) '
    IFS= read -r choice || exit 0
    case $choice in
        q|quit) exit 0 ;;
        help) choice=--help ;;
    esac
    set -- "${choice:-cmd}"
fi
parse_options "$@"
read_batch
preview
if [[ $dry_run == true ]]; then
    printf 'Dry run. Nothing sent.\n'
    exit 0
fi
[[ -t 0 ]] || fail "Interactive confirmation required. Use --dry-run to preview offline."
printf 'Send %d %s to %s? [y/N] ' "$count" "$label" "$session"
IFS= read -r answer || answer=''
case $answer in
    y|Y|[Yy][Ee][Ss]) ;;
    *) printf 'Cancelled. Nothing sent.\n'; exit 0 ;;
esac
send_batch

#EOF Copyright (c) 1977-2026 - Floris Fiedeldij Dop - https://scripts.1moreblock.com
