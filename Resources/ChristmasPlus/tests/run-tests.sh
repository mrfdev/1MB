#!/usr/bin/env bash
# Exercise the reports against synthetic rows, never a server database.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
script="$root/src/1MB-ChristmasPlus.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/christmasplus.XXXXXXXX")
trap 'rm -f "$tmp/calendar.sh" "$tmp/players.db"; rmdir "$tmp"' EXIT
export DB_PATH="$tmp/players.db"
export HOME="$tmp"

sqlite3 "$DB_PATH" <<'SQL'
CREATE TABLE players(uuid TEXT, name TEXT, claimedGifts TEXT);
INSERT INTO players VALUES
  ('id-a', 'Alex', '{"1":true,"01":true,"2":true,"extra":true,"3":true}'),
  ('id-b', 'Blair', '{"1":false,"01":true,"2":true,"0":true,"25":true}'),
  ('id-c', 'Casey', '{"1":"true","extra":true}'),
  ('id-d', 'Devon', '{"1":true,"01":true,"2":true}');
SQL

check() {
  local expected=$1
  shift
  local output
  output=$("$BASH" "$tmp/calendar.sh" "$@")
  if ! grep -Fxq -- "$expected" <<<"$output"; then
    printf 'Missing %s in %s\n%s\n' "$expected" "$*" "$output" >&2
    exit 1
  fi
}

calendar() {
  sed "s/^LASTDAY=24$/LASTDAY=$1/" "$script" > "$tmp/calendar.sh"
}

calendar 2
check 'Players who have claimed advent day 1: (2 players total out of 4 logged)' 1
check 'Alex' 01
check 'Alex claimed advent days (2): 1, 2' Alex
check 'Blair has not claimed (1): 1' id-b
check 'Players who have claimed all 2 calendar days: 2 out of 4 logged.' all
check 'Devon (id-d)' all --uuid
check 'Day 1 (2 players),' complete
check 'Alex (id-a), Blair (id-b), Devon (id-d)' complete --uuid
check '| 1 | 2 | 2 |' stats
check '| 2 | 3 | 1 |' stats
check '- Alex' stats
check '- Casey: 0' stats
check 'Blair: 1' allnames
check '(none match the filter)' allnames 3

calendar 1
check '| 1 | 2 | 2 |' stats
for mode in all complete stats; do
  output=$("$BASH" "$tmp/calendar.sh" "$mode")
  if [[ "$output" == *"-1 days"* ]]; then
    printf 'Negative day count in %s\n' "$mode" >&2
    exit 1
  fi
done

calendar 24
check 'Blair: 1' allnames
check '(none match the filter)' allnames 08
calendar 31
check 'Blair: 2' allnames
check '| 25 | 1 | 3 |' stats

calendar 0
if "$BASH" "$tmp/calendar.sh" stats >/dev/null 2>&1; then
  printf 'Expected an invalid calendar length to fail.\n' >&2
  exit 1
fi
printf 'ChristmasPlus report tests passed.\n'
