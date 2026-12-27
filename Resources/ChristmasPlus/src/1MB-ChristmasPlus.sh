#!/usr/bin/env bash

# @Filename: 1MB-ChristmasPlus.sh
# @Version: 2.0.2, build 034
# @Release: December 27th, 2026
# @Description: Helps us query advent progress and generate stats from ChristmasPlus database.db
# @Contact: I am @floris on Twitter, and mrfloris in MineCraft.
# @Discord: @mrfloris on https://discord.gg/floris
# @Contributions from: @momshroom on https://discord.gg/ySRPTYTtKf
# @Install: chmod +x 1MB-ChristmasPlus.sh , set LASTDAY to last day you want to count if not 24
# @Syntax: (see below)
# @URL: Latest source, info, & support: https://scripts.1moreblock.com/
# 
# Requires: sqlite3, jq
#
# Usage:
#   ./1MB-ChristmasPlus.sh <day 1-LASTDAY> [--uuid]
#   ./1MB-ChristmasPlus.sh <playername|uuid> [--uuid]
#   ./1MB-ChristmasPlus.sh all [--uuid]
#   ./1MB-ChristmasPlus.sh complete [--uuid]
#   ./1MB-ChristmasPlus.sh allnames [minDays] [--uuid]
#   ./1MB-ChristmasPlus.sh stats
#
# Examples:
#   ./1MB-ChristmasPlus.sh 1                                       # Who claimed Advent Day 1
#   ./1MB-ChristmasPlus.sh 5 --uuid                                # Who claimed Day 5, but also show UUIDs
#   ./1MB-ChristmasPlus.sh mrfloris                                # Show breakdown of days claimed & missed
#   ./1MB-ChristmasPlus.sh mrfloris --uuid                         # Same breakdown, with UUID displayed
#   ./1MB-ChristmasPlus.sh 631e3896-da2a-4077-974b-d047859d76bc    # Lookup by UUID instead of name
#   ./1MB-ChristmasPlus.sh 631e3896-da2a-4077-974b-d047859d76bc --uuid # UUID lookup with UUID also shown
#   ./1MB-ChristmasPlus.sh all                                     # Show players who missed at most 2 days
#   ./1MB-ChristmasPlus.sh complete                                # Show above + full per-day breakdown 1–LASTDAY
#   ./1MB-ChristmasPlus.sh complete --uuid                         # Same full breakdown, but with UUIDs
#   ./1MB-ChristmasPlus.sh allnames                                # List all players sorted by total claimed days
#   ./1MB-ChristmasPlus.sh allnames --uuid                         # Same, but append UUID per player
#   ./1MB-ChristmasPlus.sh allnames 5                              # Only players with ≥5 claimed days shown
#   ./1MB-ChristmasPlus.sh allnames 5 --uuid                       # ≥5 days + UUID display
#   ./1MB-ChristmasPlus.sh stats > stats.md                        # Generate full Markdown export summary
# 
#
# @Changelog: v2.0.x is a full merge of my private version, the public script, and Momshroom’s contributions, refined and rewritten with assistance from ChatGPT. Codebase has been cleaned, updated, and optimized for Paper 1.21.10+ and the current Christmas+ plugin.

set -u
IFS=$'\n\t'

DB="${DB_PATH:-$(cd "$(dirname "$0")" && pwd)/database.db}"

# Set this to the last day you want to count for collection (Usually 24 for an advent calendar)
LASTDAY=24

usage() {
  cat <<EOF
Usage:
  $(basename "$0") <day 1-$LASTDAY> [--uuid]
  $(basename "$0") <playername|uuid> [--uuid]
  $(basename "$0") all [--uuid]
  $(basename "$0") complete [--uuid]
  $(basename "$0") allnames [minDays] [--uuid]
  $(basename "$0") stats > [filename.md]

Examples:
  $(basename "$0") 1                                       # Who claimed Advent Day 1
  $(basename "$0") 5 --uuid                                # Claim list + UUID column
  $(basename "$0") mrfloris                                # Claim/miss breakdown for player
  $(basename "$0") mrfloris --uuid                         # Same breakdown but with UUID
  $(basename "$0") 631e3896-da2a-4077-974b-d047859d76bc    # Lookup player by UUID
  $(basename "$0") 631e3896-da2a-4077-974b-d047859d76bc --uuid # UUID lookup + UUID shown
  $(basename "$0") all                                     # Show all-day completers + -1/-2 day nearly complete
  $(basename "$0") complete                                # Same as all + full per-day lists
  $(basename "$0") complete --uuid                         # Full detailed breakdown including UUIDs
  $(basename "$0") allnames                                # Sorted by claimed total (desc)
  $(basename "$0") allnames --uuid                         # Same, but with UUID appended
  $(basename "$0") allnames 5                              # Only players with ≥5 claimed days
  $(basename "$0") allnames 5 --uuid                       # Filter + UUID output
  $(basename "$0") stats > advent-overview.md              # Markdown stats file export for Discord/GitHub

EOF
  exit 1
}

if [[ ! "$LASTDAY" =~ ^[1-9][0-9]*$ ]]; then
  echo "Error: LASTDAY must be a positive whole number without leading zeros." >&2
  exit 1
fi

MISSED1DAYS=$((LASTDAY-1))
MISSED2DAYS=$((LASTDAY-2))

require_tools() {
  if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "Error: sqlite3 is required but not found in PATH." >&2
    exit 1
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "Error: jq is required but not found in PATH." >&2
    exit 1
  fi
  if [[ ! -f "$DB" ]]; then
    echo "Error: database not found at: $DB" >&2
    exit 1
  fi
}

# Escape single quotes for SQL literal
sql_escape() {
  local s=$1
  s=${s//\'/\'\'}
  printf "%s" "$s"
}

# Index one player's claims by calendar day. Only exact day keys with a
# boolean true count, so extra keys and padded aliases cannot add claims.
declare -a CLAIMED_DAYS
read_claims() {
  local d
  CLAIMED_DAYS=()
  while IFS= read -r d; do
    CLAIMED_DAYS[d]=1
  done < <(jq -r --argjson last "$LASTDAY" '
    . as $gifts
    | range(1; $last + 1)
    | select($gifts[tostring] == true)' <<<"$1" 2>/dev/null)
}

# --- mode: per-day --------------------------------------------------------

show_day() {
  local day="$1"
  local show_uuid="$2"

  local total_players
  total_players=$(sqlite3 "$DB" "SELECT COUNT(*) FROM players;")

  local count=0
  local -a matches=()

  while IFS=$'\t' read -r uuid name claimed; do
    [[ -z "${uuid:-}" ]] && continue
    [[ -z "${claimed:-}" ]] && continue

    read_claims "$claimed"
    if [[ -n "${CLAIMED_DAYS[day]:-}" ]]; then
      ((count++))
      if (( show_uuid )); then
        matches+=("${name} (${uuid})")
      else
        matches+=("$name")
      fi
    fi
  done < <(sqlite3 -separator $'\t' "$DB" "SELECT uuid,name,claimedGifts FROM players;")

  echo "Players who have claimed advent day ${day}: (${count} players total out of ${total_players} logged)"
  if (( count == 0 )); then
    echo "(none)"
  else
    local m
    for m in "${matches[@]}"; do
      echo "$m"
    done
  fi
}

# --- mode: per-player -----------------------------------------------------

show_player() {
  local arg="$1"
  local show_uuid="$2"

  local esc
  esc=$(sql_escape "$arg")

  local found=0

  while IFS=$'\t' read -r uuid name claimed; do
    [[ -z "${uuid:-}" ]] && continue
    [[ -z "${claimed:-}" ]] && continue
    ((found++))

    local d claimed_count unclaimed_count claimed_list="" unclaimed_list=""
    read_claims "$claimed"
    claimed_count=${#CLAIMED_DAYS[@]}
    unclaimed_count=$((LASTDAY - claimed_count))
    for (( d=1; d<=LASTDAY; d++ )); do
      if [[ -n "${CLAIMED_DAYS[d]:-}" ]]; then
        claimed_list+="${claimed_list:+, }$d"
      else
        unclaimed_list+="${unclaimed_list:+, }$d"
      fi
    done

    local all_flag="No"
    if [[ "$claimed_count" -eq LASTDAY ]]; then
      all_flag="Yes"
    fi

    local label="$name"
    if (( show_uuid )); then
      label="${name} (${uuid})"
    fi

    echo "${label} claimed advent days (${claimed_count}): ${claimed_list:-none}"
    echo "${label} has not claimed (${unclaimed_count}): ${unclaimed_list:-none}"
    echo "${label} has claimed all (${LASTDAY}) days: ${all_flag}"

    # "Got close" hint (Missed 1 or 2 days)
    if (( claimed_count >= MISSED2DAYS && claimed_count < LASTDAY)); then
      echo "${label} got close to (${LASTDAY}): yes, ${claimed_count} claimed"
    else
      echo "${label} got close to (${LASTDAY}): no, only ${claimed_count} claimed"
    fi
    echo
  done < <(sqlite3 -separator $'\t' -noheader "$DB" "
    SELECT uuid,name,claimedGifts
    FROM players
    WHERE lower(name) = lower('$esc')
       OR uuid = '$esc';
  ")

  if (( found == 0 )); then
    echo "No player found matching '$arg'."
  fi
}

# --- shared output for all, complete, stats and allnames -------------------

print_group() {
  local mode="$1" days="$2" total="$3"
  shift 3
  local prefix="" suffix="" player

  if [[ "$mode" == stats ]]; then
    prefix="- "
    if (( days == LASTDAY )); then suffix=" (all)"; fi
    echo "### $days days$suffix"
    echo
  elif (( days == LASTDAY )); then
    echo "Players who have claimed all $days calendar days: $# out of $total logged."
  else
    echo "$days days: ($#)"
  fi

  if (( $# == 0 )); then
    echo "${prefix}(none)"
  else
    for player in "$@"; do
      echo "${prefix}${player}"
    done
  fi
}

print_rankings() {
  local prefix="$1" count label
  shift
  while IFS=$'\t' read -r count label; do
    echo "${prefix}${label}: ${count}"
  done < <(printf '%s\n' "$@" | sort -rn -k1,1)
}

show_report() {
  local mode="$1" show_uuid="$2"
  local total_players=0 claimed_count label d
  local -a full_names=() near1=() near2=() all_lines=()
  local -a day_counts=() day_names=()

  for (( d=1; d<=LASTDAY; d++ )); do
    day_counts[d]=0
    day_names[d]=""
  done

  while IFS=$'\t' read -r uuid name claimed; do
    ((total_players++))
    [[ -z "${uuid:-}" || -z "${claimed:-}" ]] && continue

    read_claims "$claimed"
    claimed_count=${#CLAIMED_DAYS[@]}
    label="$name"
    if (( show_uuid )); then
      label="$name ($uuid)"
    fi

    case "$claimed_count" in
      "$LASTDAY")     full_names+=("$label") ;;
      "$MISSED1DAYS") near1+=("$label") ;;
      "$MISSED2DAYS") near2+=("$label") ;;
    esac

    [[ "$mode" == all ]] && continue
    for d in "${!CLAIMED_DAYS[@]}"; do
      ((day_counts[d]++))
      day_names[d]+="${day_names[d]:+, }$label"
    done
    if [[ "$mode" == stats ]]; then
      all_lines+=("$claimed_count"$'\t'"$label")
    fi
  done < <(sqlite3 -separator $'\t' -noheader "$DB" "SELECT uuid,name,claimedGifts FROM players;")

  if [[ "$mode" == stats ]]; then
    echo "# Advent Day Summary"
    echo
    echo "- Total players logged: $total_players"
    echo
    echo "## Per-day counts"
    echo
    echo "| Day | Claimed | Not claimed |"
    echo "| --- | ------- | ----------- |"
    for (( d=1; d<=LASTDAY; d++ )); do
      echo "| $d | ${day_counts[d]} | $((total_players - day_counts[d])) |"
    done
    echo
    echo "## Players who completed or almost completed"
    echo
  fi

  # Bash 3.2 with set -u needs the + guard when a group has no players.
  print_group "$mode" "$LASTDAY" "$total_players" ${full_names[@]+"${full_names[@]}"}
  echo
  if [[ "$mode" != stats ]]; then
    echo "Players who have claimed almost all calendar days:"
  fi
  print_group "$mode" "$MISSED1DAYS" "$total_players" ${near1[@]+"${near1[@]}"}
  if (( MISSED2DAYS >= 0 )); then
    echo
    print_group "$mode" "$MISSED2DAYS" "$total_players" ${near2[@]+"${near2[@]}"}
  fi

  [[ "$mode" == all ]] && return 0
  echo
  if [[ "$mode" == stats ]]; then
    echo "## Per-day player lists"
  else
    echo "Per-day players:"
  fi
  echo
  for (( d=1; d<=LASTDAY; d++ )); do
    if [[ "$mode" == stats ]]; then
      echo "### Day $d (${day_counts[d]} players)"
      echo "- ${day_names[d]:-(none)}"
    else
      echo "Day $d (${day_counts[d]} players),"
      echo "${day_names[d]:-(none)}"
    fi
    echo
  done

  if [[ "$mode" == stats ]]; then
    echo
    echo "## All players by days claimed (most to least)"
    echo
    if (( ${#all_lines[@]} == 0 )); then
      echo "- (none)"
    else
      print_rankings "- " "${all_lines[@]}"
    fi
  fi
}

# --- mode: allnames (unique players sorted by claimed days, with min) ----

show_allnames() {
  local min_days="$1"
  local show_uuid="$2"

  local -a lines=()
  local total_players=0

  while IFS=$'\t' read -r uuid name claimed; do
    [[ -z "${uuid:-}" ]] && continue
    ((total_players++))

    local claimed_count=0
    if [[ -n "${claimed:-}" ]]; then
      read_claims "$claimed"
      claimed_count=${#CLAIMED_DAYS[@]}
    fi

    # apply min filter
    if (( claimed_count < min_days )); then
      continue
    fi

    local label="$name"
    if (( show_uuid )); then
      label="${name} (${uuid})"
    fi

    lines+=("${claimed_count}"$'\t'"${label}")
  done < <(sqlite3 -separator $'\t' "$DB" "SELECT uuid,name,claimedGifts FROM players;")

  if (( total_players == 0 )); then
    echo "No players found in database."
    return
  fi

  echo "All tracked players (unique names) sorted by days claimed (most to least):"
  echo "(Total players in database: ${total_players}, shown with ≥ ${min_days} claimed days)"
  echo

  if ((${#lines[@]} == 0)); then
    echo "(none match the filter)"
    return
  fi

  print_rankings "" "${lines[@]}"
}

# --- main -----------------------------------------------------------------

require_tools

if [[ $# -lt 1 ]]; then
  usage
fi

ARG="$1"

# Integer day?
if [[ "$ARG" =~ ^[0-9]+$ ]]; then
  DAY=$((10#$ARG))
  if (( DAY < 1 || DAY > LASTDAY )); then
    echo "Error: day must be between 1 and $LASTDAY." >&2
    exit 1
  fi
  UUID_MODE=0
  if [[ "${2-}" == "--uuid" ]]; then
    UUID_MODE=1
  fi
  show_day "$DAY" "$UUID_MODE"
  exit 0
fi

# Summary, optionally with per-day lists.
if [[ "$ARG" == "all" || "$ARG" == "complete" ]]; then
  UUID_MODE=0
  if [[ "${2-}" == "--uuid" ]]; then
    UUID_MODE=1
  fi
  show_report "$ARG" "$UUID_MODE"
  exit 0
fi

# "allnames" (unique players sorted by claimed days, optional minDays + uuid)
if [[ "$ARG" == "allnames" ]]; then
  local_min=0
  local_uuid=0

  second="${2-}"
  third="${3-}"

  if [[ -n "$second" ]]; then
    if [[ "$second" =~ ^[0-9]+$ ]]; then
      local_min=$((10#$second))
      if [[ "$third" == "--uuid" ]]; then
        local_uuid=1
      fi
    elif [[ "$second" == "--uuid" ]]; then
      local_uuid=1
    fi
  fi

  show_allnames "$local_min" "$local_uuid"
  exit 0
fi

# "stats" markdown overview
if [[ "$ARG" == "stats" ]]; then
  show_report stats 0
  exit 0
fi

# Otherwise: treat as playername or UUID (case-insensitive name)
UUID_MODE=0
if [[ "${2-}" == "--uuid" ]]; then
  UUID_MODE=1
fi
show_player "$ARG" "$UUID_MODE"
