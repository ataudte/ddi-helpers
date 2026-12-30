#!/bin/bash
# live side-by-side dig against several DNS servers.

MAX_SERVERS=4                  # 4 columns still fit an 80-column terminal
INTERVAL=1                     # seconds between query rounds (whole number)
DIG_OPTS="+tries=1 +time=1"    # one attempt, 1 second timeout

die() { echo "Error: $*" >&2; exit 1; }
command -v dig >/dev/null 2>&1 || die "dig not found"
[ -t 0 ] && [ -t 1 ] || die "please run this in an interactive terminal"

# ---------- helpers ----------
ask() {  # ask "prompt" "default" -> REPLY
    local hint=""
    [ -n "$2" ] && hint=" [$2]"
    read -r -p "$1$hint: " REPLY || { echo; exit 1; }
    [ -z "$REPLY" ] && REPLY=$2
}

is_ipv4() {
    [[ $1 =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    local i
    for i in 1 2 3 4; do
        [ $((10#${BASH_REMATCH[$i]})) -le 255 ] || return 1
    done
}
is_ipv6() { [[ $1 == *:*:* && $1 =~ ^[0-9A-Fa-f:.]+(%[A-Za-z0-9]+)?$ ]]; }
is_name() { [[ $1 == "." || $1 =~ ^[A-Za-z0-9_]([A-Za-z0-9_-]*\.?)*$ ]]; }

# first A / AAAA address of a name, via the system resolver
resolve4() { dig +short $DIG_OPTS "$1" A 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$' | sort | head -n 1; }
resolve6() { dig +short $DIG_OPTS "$1" AAAA 2>/dev/null | grep -E '^[0-9A-Fa-f]*:[0-9A-Fa-f:]+$' | sort | head -n 1; }
reverse()  { dig +short $DIG_OPTS -x "${1%%\%*}" 2>/dev/null | grep -v '^;' | head -n 1 | sed 's/\.$//'; }

# any DNS answer (even REFUSED) counts as reachable
reachable() { dig "@$1" . NS $DIG_OPTS >/dev/null 2>&1; }

# check_server <input> -> sets S_NAME S_V4 S_V6 S_TARGET
check_server() {
    local in=$1
    S_NAME="" S_V4="" S_V6="" S_TARGET=""
    if is_ipv4 "$in" || is_ipv6 "$in"; then
        S_NAME=$(reverse "$in")
        if is_ipv4 "$in"; then
            S_V4=$in
            [ -n "$S_NAME" ] && S_V6=$(resolve6 "$S_NAME")
        else
            S_V6=$in
            [ -n "$S_NAME" ] && S_V4=$(resolve4 "$S_NAME")
        fi
        reachable "$in" && S_TARGET=$in
    elif [[ $in =~ ^[0-9.]+$ ]]; then
        echo "   '$in' is not a valid IPv4 address"; return 1
    elif is_name "$in"; then
        S_NAME=${in%.}
        S_V4=$(resolve4 "$in")
        S_V6=$(resolve6 "$in")
        [ -n "$S_V4$S_V6" ] || { echo "   cannot resolve '$in'"; return 1; }
        if [ -n "$S_V4" ] && reachable "$S_V4"; then S_TARGET=$S_V4
        elif [ -n "$S_V6" ] && reachable "$S_V6"; then S_TARGET=$S_V6
        fi
    else
        echo "   '$in' is not a name or IP address"; return 1
    fi
    [ -n "$S_TARGET" ] || { echo "   no DNS reply from '$in'"; return 1; }
}

# ---------- prompts ----------
echo "digwatch - live DNS comparison"
echo

while :; do
    ask "1) FQDN to query" "example.com"; FQDN=$REPLY
    is_name "$FQDN" && break
    echo "   invalid name"
done

while :; do
    ask "2) Record type" "A"
    RTYPE=$(printf '%s' "$REPLY" | tr '[:lower:]' '[:upper:]')
    case $RTYPE in
        A|AAAA|CNAME|MX|NS|TXT|SOA|PTR|SRV|CAA|DS|DNSKEY|NAPTR|ANY) break ;;
    esac
    [[ $RTYPE =~ ^TYPE[0-9]+$ ]] && break    # e.g. TYPE65 for HTTPS
    echo "   unsupported record type"
done

while :; do
    ask "3) Number of servers (1-$MAX_SERVERS)" "2"; COUNT=$REPLY
    [[ $COUNT =~ ^[0-9]+$ ]] && [ "$COUNT" -ge 1 ] && [ "$COUNT" -le "$MAX_SERVERS" ] && break
    echo "   enter a number from 1 to $MAX_SERVERS"
done

echo "4) Servers (name, IPv4 or IPv6) - each is checked right away"
DEFAULTS=(9.9.9.9 1.1.1.1)
NAMES=() V4=() V6=() TARGET=()
i=0
while [ "$i" -lt "$COUNT" ]; do
    def=""
    [ "$COUNT" -eq 2 ] && def=${DEFAULTS[$i]}
    ask "   server $((i + 1))" "$def"
    [ -n "$REPLY" ] || continue
    if check_server "$REPLY"; then
        NAMES[$i]=${S_NAME:-"(no PTR name)"}
        V4[$i]=${S_V4:-"-"}
        V6[$i]=${S_V6:-"-"}
        TARGET[$i]=$S_TARGET
        echo "   ok: querying $S_TARGET"
        i=$((i + 1))
    fi
done

# ---------- screen ----------
TMP=$(mktemp -d "${TMPDIR:-/tmp}/digwatch.XXXXXX") || die "mktemp failed"
STTY_SAVED=$(stty -g)
ESC=$'\033'
BOLD="${ESC}[1m" DIM="${ESC}[2m" RESET="${ESC}[0m"
GREEN="${ESC}[32m" YELLOW="${ESC}[33m" RED="${ESC}[31m"

cleanup() {
    printf '%s[r%s[?25h%s[?1049l' "$ESC" "$ESC" "$ESC"   # scroll region, cursor, screen
    stty "$STTY_SAVED"
    rm -rf "$TMP"
}
trap cleanup EXIT
trap 'exit 0' INT TERM HUP
trap 'RESIZED=1' WINCH

HISTORY=()

rule() {
    local line
    printf -v line '%*s' "$COLS" ''
    printf '%s%s%s\n' "$DIM" "${line// /-}" "$RESET"
}

# print one field (name / v4 / v6) for all columns, wrapping long values
header_field() {  # header_field <prefix-style> value...
    local style=$1 off=0 more=1 v k
    shift
    while [ "$more" -eq 1 ]; do
        more=0 k=0
        for v in "$@"; do
            [ "$k" -gt 0 ] && printf '%s|%s' "$DIM" "$RESET"
            printf '%s%-*s%s' "$style" "$COLW" "${v:$off:$COLW}" "$RESET"
            [ "${#v}" -gt $((off + COLW)) ] && more=1
            k=$((k + 1))
        done
        printf '\n'
        off=$((off + COLW))
        HEAD_LINES=$((HEAD_LINES + 1))
    done
}

draw_screen() {
    local k l4=() l6=() cmd cmd_lines row start
    COLS=$(tput cols) ROWS=$(tput lines)
    COLW=$(( (COLS - (COUNT - 1)) / COUNT ))
    for ((k = 0; k < COUNT; k++)); do
        l4[$k]="v4 ${V4[$k]}"
        l6[$k]="v6 ${V6[$k]}"
        # mark the address that is actually queried
        [ "${V4[$k]}" = "${TARGET[$k]}" ] && l4[$k]="${l4[$k]} *"
        [ "${V6[$k]}" = "${TARGET[$k]}" ] && l6[$k]="${l6[$k]} *"
    done

    printf '%s[r%s[H%s[2J' "$ESC" "$ESC" "$ESC"
    cmd="\$ dig @<server> $FQDN $RTYPE $DIG_OPTS +noall +comments"
    cmd_lines=$(( (${#cmd} + COLS - 1) / COLS ))
    printf '%s%s%s\n' "$BOLD" "$cmd" "$RESET"
    rule
    HEAD_LINES=0
    header_field "$BOLD" "${NAMES[@]}"
    header_field "" "${l4[@]}"
    header_field "" "${l6[@]}"
    rule
    TOP=$((cmd_lines + HEAD_LINES + 3))      # first result line
    BOTTOM=$((ROWS - 1))                     # last line stays for the footer
    if [ $((BOTTOM - TOP)) -lt 2 ]; then
        cleanup; trap - EXIT
        die "terminal window is too small"
    fi
    printf '%s[%d;1H%s* = queried address    q = quit%s' "$ESC" "$ROWS" "$DIM" "$RESET"
    printf '%s[%d;%dr' "$ESC" "$TOP" "$BOTTOM"   # only this area scrolls
    printf '%s[%d;1H' "$ESC" "$TOP"

    # repaint recent results (after a resize)
    start=$(( ${#HISTORY[@]} - (BOTTOM - TOP + 1) ))
    [ "$start" -lt 0 ] && start=0
    row=0
    for ((k = start; k < ${#HISTORY[@]}; k++)); do
        printf '%s[%d;1H' "$ESC" $((TOP + row))
        print_row "${HISTORY[$k]}"
        row=$((row + 1))
    done
    NEXT=$row
}

# row format: "HH:MM:SS RCODE|HH:MM:SS RCODE|..."
print_row() {
    local cells k cell color
    IFS='|' read -r -a cells <<< "$1"
    for ((k = 0; k < ${#cells[@]}; k++)); do
        cell=${cells[$k]}
        case $cell in
            *NOERROR)  color=$GREEN ;;
            *NXDOMAIN) color=$YELLOW ;;
            *)         color=$RED ;;
        esac
        [ "$k" -gt 0 ] && printf '%s|%s' "$DIM" "$RESET"
        printf '%s %s%-*.*s%s' "${cell% *}" "$color" \
            $((COLW - 20)) $((COLW - 20)) "${cell##* }" "$RESET"
    done
}

# ---------- queries ----------
query() {  # query <target> <outfile>
    local ts out rc code
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    out=$(dig "@$1" "$FQDN" "$RTYPE" $DIG_OPTS +noall +comments 2>&1)
    rc=$?
    code=$(printf '%s\n' "$out" | sed -n 's/.*status: \([A-Z0-9]*\),.*/\1/p' | head -n 1)
    if [ -z "$code" ]; then
        [ "$rc" -eq 9 ] && code=TIMEOUT || code=ERROR
    fi
    echo "$ts $code" > "$2"
}

printf '%s[?1049h%s[?25l' "$ESC" "$ESC"   # alternate screen, hide cursor
stty -echo -icanon
RESIZED=0
draw_screen

while :; do
    for ((i = 0; i < COUNT; i++)); do
        query "${TARGET[$i]}" "$TMP/$i" &     # all servers in parallel
    done
    wait
    # a resize can interrupt wait, so make sure every query has finished
    while [ -n "$(jobs -rp)" ]; do wait; done

    line=""
    for ((i = 0; i < COUNT; i++)); do
        read -r cell < "$TMP/$i"
        line="$line${line:+|}$cell"
    done
    HISTORY[${#HISTORY[@]}]=$line
    [ "${#HISTORY[@]}" -gt 200 ] && HISTORY=("${HISTORY[@]:100}")

    if [ "$RESIZED" -eq 1 ]; then
        RESIZED=0
        draw_screen
    else
        if [ $((TOP + NEXT)) -le "$BOTTOM" ]; then
            printf '%s[%d;1H' "$ESC" $((TOP + NEXT))
            NEXT=$((NEXT + 1))
        else
            printf '%s[%d;1H\n' "$ESC" "$BOTTOM"   # scroll up one line
        fi
        print_row "$line"
    fi

    key=""
    read -r -s -n 1 -t "$INTERVAL" key
    case $key in q|Q) exit 0 ;; esac
done
