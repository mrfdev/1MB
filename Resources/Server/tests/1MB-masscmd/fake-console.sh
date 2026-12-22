#!/bin/bash
# The runner installs this as tmux, ps and sleep inside a disposable PATH.
set -eu
cd "$TMUX_TMPDIR"
case ${0##*/} in
    ps)
        [[ $* == *"/dev/ttys099"* ]] || exit 1
        if [[ -f processes ]]; then cat processes; exit 0; fi
        printf '100 23 100 100 /bin/bash\n'
        if [[ ! -e no-java ]]; then
            java=101
            if [[ -e replaced && -e received ]]; then java=102; fi
            printf '%s 100 100 100 /usr/bin/java\n' "$java"
        fi
        ;;
    sleep)
        printf '%s\n' "$1" >> delays
        if [[ -e hold ]]; then
            while [[ -e hold ]]; do /bin/sleep 0.05; done
        fi
        ;;
    tmux)
        printf '%s\n' "$1" >> calls
        case $1 in
            list-panes)
                [[ $* == *"-t =mcserver "* ]] || exit 1
                if [[ -e missing ]]; then exit 1; fi
                if [[ -e panes ]]; then
                    cat panes
                else
                    printf 'mcserver|23|%%17|100|/dev/ttys099|0|0|0|0|6|2|%s/test server\n' "$PWD"
                fi
                ;;
            capture-pane)
                [[ $* == *"-t %17"* ]] || exit 1
                if [[ -e busy ]]; then printf '> existing input\n'; else printf '>\n'; fi
                ;;
            send-keys)
                [[ $2 == -t && $3 == %17 && $4 == -l && $5 == -- ]] || exit 1
                if [[ -e fail-second && -e received ]]; then exit 1; fi
                printf '%s' "$6" >> received
                ;;
            *) exit 1 ;;
        esac
        ;;
    *) exit 1 ;;
esac
