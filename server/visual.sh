#!/bin/bash
#
# visual.sh - prompt + MOTD only (taken from deploy.sh), recolored to "Lucent Pink"
# (user's Windows Terminal scheme + OpenCode theme lucent-pink.json).
#
set -uo pipefail

[ "$EUID" -ne 0 ] && { echo "Требуются права root"; exit 1; }

# --- palette (Lucent Pink) ---------------------------------------------------
UI_TTY=0
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
    UI_TTY=1
    if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
        PINK=$'\033[38;2;255;179;209m'    # #FFB3D1 primary
        HOT=$'\033[38;2;255;143;191m'     # #FF8FBF secondary
        DARK=$'\033[38;2;74;63;69m'       # #4A3F45 subtle
        MUTED=$'\033[38;2;143;133;140m'   # #8F858C brightBlack
        OK=$'\033[38;2;85;190;133m'       # #55BE85 brightGreen
        WARN=$'\033[38;2;247;222;170m'    # #F7DEAA brightYellow
        ERR=$'\033[38;2;233;122;130m'     # #E97A82 red
        TEXT=$'\033[38;2;238;238;238m'    # #EEEEEE foreground
    elif [[ "$(tput colors 2>/dev/null || echo 0)" -ge 256 ]]; then
        PINK=$'\033[38;5;218m'; HOT=$'\033[38;5;212m'
        DARK=$'\033[38;5;238m'; MUTED=$'\033[38;5;244m'
        OK=$'\033[38;5;78m'; WARN=$'\033[38;5;223m'
        ERR=$'\033[38;5;217m'; TEXT=$'\033[38;5;255m'
    else
        PINK=$'\033[95m'; HOT=$'\033[35m'
        DARK=$'\033[90m'; MUTED=$'\033[37m'
        OK=$'\033[92m'; WARN=$'\033[93m'
        ERR=$'\033[91m'; TEXT=$'\033[97m'
    fi
    BOLD=$'\033[1m'; DIM=$'\033[2m'; NC=$'\033[0m'
else
    PINK='' HOT='' DARK='' MUTED='' OK='' WARN='' ERR='' TEXT=''
    BOLD='' DIM='' NC=''
fi

if [[ "$(locale charmap 2>/dev/null || true)" == "UTF-8" ]]; then
    ICON_OK='✓'; ICON_ERR='✗'; ICON_INFO='·'; ICON_MARK='✻'
else
    ICON_OK='+'; ICON_ERR='x'; ICON_INFO='*'; ICON_MARK='*'
fi

ui_hr() {
    local width
    width=$(tput cols 2>/dev/null || true)
    [[ -z "$width" || "$width" -le 0 ]] 2>/dev/null && width=${COLUMNS:-56}
    (( width > 72 )) && width=72
    (( width < 24 )) && width=24
    printf '%s\n' "${DARK}$(printf '%*s' "$((width - 2))" '' | tr ' ' '-')${NC}"
}
ui_banner() {
    echo
    printf '  %s  %s\n' "${PINK}${ICON_MARK}${NC}" "${BOLD}${TEXT}${1}${NC}"
    printf '     %s\n' "${MUTED}${2}${NC}"
}
ui_section() { echo; printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}${1}${NC}"; }
ui_ok()   { printf '  %s %s\n' "${OK}${ICON_OK}${NC}" "$*"; }
ui_warn() { printf '  %s %s\n' "${WARN}!${NC}" "$*"; }
ui_err()  { printf '  %s %s\n' "${ERR}${ICON_ERR}${NC}" "$*"; }
ui_info() { printf '  %s %s\n' "${MUTED}${ICON_INFO}${NC}" "$*"; }

fail() { ui_err "$*"; exit 1; }

ui_banner "VISUAL SETUP" "prompt + MOTD / lucent-pink"

setup_prompt() {
    ui_section "Prompt (.bashrc)"
    local rc=/root/.bashrc
    cp -a "$rc" "$rc.bak.$(date +%s)" 2>/dev/null || true

    # remove old prompt block if present (e.g. from deploy.sh) so colors update in place
    if grep -q '# >>> custom prompt >>>' "$rc" 2>/dev/null; then
        local tmp
        tmp=$(mktemp)
        awk '/# >>> custom prompt >>>/ {skip=1} !skip {print} /# <<< custom prompt <<</ {skip=0}' \
            "$rc" > "$tmp" && mv "$tmp" "$rc"
    fi
    touch "$rc"

    cat >> "$rc" <<'PROMPT_EOF'
# >>> custom prompt >>>
export HISTFILESIZE=20000
export HISTTIMEFORMAT='%F %T  '
shopt -s histappend
shopt -s checkwinsize

if [ -z "$(cat /dev/shm/.vps_ip 2>/dev/null)" ]; then
    curl -s --max-time 3 https://api.ipify.org > /dev/shm/.vps_ip 2>/dev/null || echo "?" > /dev/shm/.vps_ip
fi
_VPS_IP=$(cat /dev/shm/.vps_ip)

_git_branch() {
    command -v git >/dev/null 2>&1 || return
    local b
    b=$(git symbolic-ref --short HEAD 2>/dev/null) || return
    printf ' (%s)' "$b"
}

# Lucent Pink palette (Windows Terminal scheme + OpenCode theme)
if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
    _PC_NAME='\[\e[38;2;255;179;209m\]'     # #FFB3D1 primary
    _PC_IP='\[\e[38;2;255;143;191m\]'       # #FF8FBF secondary
    _PC_BRANCH='\[\e[38;2;247;222;170m\]'   # #F7DEAA brightYellow
    _PC_ARROW='\[\e[38;2;255;179;209m\]'    # #FFB3D1 primary
    _PC_MUTED='\[\e[38;2;143;133;140m\]'    # #8F858C brightBlack
else
    _PC_NAME='\[\033[38;5;218m\]'
    _PC_IP='\[\033[38;5;212m\]'
    _PC_BRANCH='\[\033[38;5;223m\]'
    _PC_ARROW='\[\033[38;5;218m\]'
    _PC_MUTED='\[\033[38;5;244m\]'
fi
_PC_NC='\[\033[0m\]'

PROMPT_COMMAND='__p="$PWD"; if [ "$__p" = "/root" ]; then _D="~"; else __p="${__p/#\/root\//~\/}"; IFS=/ read -ra __a <<< "$__p"; __n=${#__a[@]}; if [ $__n -gt 4 ]; then _D=".../${__a[$__n-3]}/${__a[$__n-2]}/${__a[$__n-1]}"; else _D="$__p"; fi; fi; _GB=$(_git_branch)'
# Color vars must expand at assignment time: bash decodes \e/\033 escapes before prompt-time parameter expansion.
PS1="${_PC_NAME}cy6su${_PC_MUTED}[${_PC_IP}\${_VPS_IP}${_PC_MUTED}@${_PC_NAME}\${_D}${_PC_BRANCH}\${_GB}${_PC_MUTED}] ${_PC_ARROW}→${_PC_NC} "
# <<< custom prompt <<<
PROMPT_EOF
    ui_ok "prompt обновлён (Lucent Pink)"
}

setup_motd() {
    ui_section "MOTD"
    chmod -x /etc/update-motd.d/* 2>/dev/null || true
    : > /etc/motd
    rm -f /root/.hushlogin
    cat > /etc/profile.d/motd.sh <<'MOTD_EOF'
#!/bin/bash

# Loaded from /etc/profile.d or executed directly as /usr/local/bin/motd.
if [[ -z "${PS1:-}" ]] && [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
    return 0
fi

# --- defaults (override in /etc/dist-motd.conf) ------------------------------
SHOW_LOGO=true
SHOW_DOCKER=true
SHOW_SECURITY=false
SERVICES_STATUS_ENABLED=false
BAR_MAX=30        # макс. ширина бара RAM/Disk
# заполнитель между ключом и значением: " " = пусто, "." / "·" / "-" и т.д.
if [[ "$(locale charmap 2>/dev/null)" == "UTF-8" ]]; then LEADER="·"; else LEADER="."; fi
# containers matching name or image are hidden (redis, databases)
HIDE_CONTAINERS='redis|valkey|keydb|dragonfly|memcache|postgres|pgbouncer|mysql|mariadb|mongo|clickhouse|timescale|influx|cockroach|couch|(^|[-_/])(db|database)($|[-_:])'

[[ -f /etc/dist-motd.conf ]] && source /etc/dist-motd.conf

# --- theme (Lucent Pink) -----------------------------------------------------
_detect_theme() {
    local theme="${COLOR_THEME:-auto}"
    if [[ "${theme}" == "auto" ]]; then
        if [[ -n "${COLORFGBG:-}" ]]; then
            local bg="${COLORFGBG##*;}"
            if [[ "${bg}" =~ ^[0-9]+$ ]] && [[ "${bg}" -gt 8 ]]; then
                theme="light"
            else
                theme="dark"
            fi
        else
            theme="dark"
        fi
    fi
    echo "${theme}"
}

_THEME=$(_detect_theme)

if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
    if [[ "${_THEME}" == "light" ]]; then
        COLOR_TITLE="\e[1;38;2;214;51;108m"    # lightPink #D6336C
        COLOR_LABEL="\e[38;2;138;138;138m"     # #8a8a8a
        COLOR_DIM="\e[38;2;212;212;212m"       # #d4d4d4
        COLOR_VALUE="\e[38;2;194;37;92m"       # lightAccent #C2255C
        COLOR_GREEN="\e[38;2;46;139;87m"       # #2E8B57
        COLOR_RED="\e[38;2;209;56;61m"         # #d1383d
        COLOR_YELLOW="\e[38;2;176;133;31m"     # #b0851f
    else
        COLOR_TITLE="\e[1;38;2;255;179;209m"   # #FFB3D1 primary
        COLOR_LABEL="\e[38;2;143;133;140m"     # #8F858C brightBlack
        COLOR_DIM="\e[38;2;74;63;69m"          # #4A3F45 subtle
        COLOR_VALUE="\e[38;2;255;143;191m"     # #FF8FBF secondary
        COLOR_GREEN="\e[38;2;85;190;133m"      # #55BE85 brightGreen
        COLOR_RED="\e[38;2;233;122;130m"       # #E97A82 red
        COLOR_YELLOW="\e[38;2;247;222;170m"    # #F7DEAA brightYellow
    fi
else
    if [[ "${_THEME}" == "light" ]]; then
        COLOR_TITLE="\e[1;38;5;161m"
        COLOR_LABEL="\e[38;5;244m"
        COLOR_DIM="\e[38;5;252m"
        COLOR_VALUE="\e[38;5;161m"
        COLOR_GREEN="\e[38;5;28m"
        COLOR_RED="\e[38;5;161m"
        COLOR_YELLOW="\e[38;5;130m"
    else
        COLOR_TITLE="\e[1;38;5;218m"
        COLOR_LABEL="\e[38;5;244m"
        COLOR_DIM="\e[38;5;238m"
        COLOR_VALUE="\e[38;5;212m"
        COLOR_GREEN="\e[38;5;78m"
        COLOR_RED="\e[38;5;217m"
        COLOR_YELLOW="\e[38;5;223m"
    fi
fi
RESET="\e[0m"

# --- helpers -----------------------------------------------------------------
# --- layout: key on the left edge, value on the right edge ------------------
# Ширина определяется при каждом запуске (реальный размер терминала).
term_cols() {
    local c=""
    c=$({ stty size </dev/tty; } 2>/dev/null | awk '{print $2}')
    [[ "$c" =~ ^[0-9]+$ ]] && (( c > 0 )) || c=$(tput cols 2>/dev/null)
    [[ "$c" =~ ^[0-9]+$ ]] && (( c > 0 )) || c="${COLUMNS:-}"
    if [[ "$c" =~ ^[0-9]+$ ]] && (( c >= 40 )); then echo "$c"; else echo 80; fi
}

init_layout() {
    COLS=$(term_cols)
    INDENT="  "     # отступ слева перед ключом
    RMARGIN=2       # отступ справа после значения
}

# make_fill PAD -> FILL: " ····· " между ключом и значением (если места мало — просто пробелы)
make_fill() {
    local pad=$1
    if (( pad >= 5 )); then
        printf -v FILL '%*s' "$(( pad - 2 ))" ''
        FILL=" ${FILL// /${LEADER:- }} "
    else
        printf -v FILL '%*s' "${pad}" ''
    fi
}

# row KEY VALUE [COLOR]  -> "  KEY ····· VALUE" на всю ширину
row() {
    local key="${INDENT}$1:" val="$2" color="${3:-$COLOR_VALUE}"
    local pad=$(( COLS - RMARGIN - ${#key} - ${#val} ))
    (( pad < 1 )) && pad=1
    make_fill "${pad}"
    printf "${COLOR_LABEL}%s${COLOR_DIM}%s${RESET}${color}%s${RESET}\n" "${key}" "${FILL}" "${val}"
}

# bar_row KEY USED TOTAL EXTRA  -> бар прижат к правому краю, ширина подстраивается
bar_row() {
    local key="${INDENT}$1:" used="$2" total="$3" extra="$4"
    if [[ ! "${used}" =~ ^[0-9]+$ ]] || [[ ! "${total}" =~ ^[0-9]+$ ]] || (( total == 0 )); then
        row "$1" "N/A"
        return
    fi

    local percent=$(( 100 * used / total ))
    local avail=$(( COLS - RMARGIN - ${#INDENT} - 5 - 1 ))   # 5 = длина самого длинного ключа ("Disk:"), чтобы бары RAM и Disk были одной ширины
    local w=$(( avail - 7 - ${#extra} ))         # 7 = "[" "]" " " + "%3d" + "%"
    if (( w < 8 )); then extra=""; w=$(( avail - 7 )); fi
    (( w > BAR_MAX )) && w=${BAR_MAX}
    (( w < 4 )) && w=4

    local filled=$(( w * used / total )) color pad i
    local empty=$(( w - filled ))
    pad=$(( COLS - RMARGIN - ${#key} - (w + 7 + ${#extra}) ))
    (( pad < 1 )) && pad=1

    if (( percent < 50 )); then color="${COLOR_GREEN}"
    elif (( percent < 80 )); then color="${COLOR_YELLOW}"
    else color="${COLOR_RED}"
    fi

    make_fill "${pad}"
    printf "${COLOR_LABEL}%s${COLOR_DIM}%s${RESET}[" "${key}" "${FILL}"
    for ((i=0; i<filled; i++)); do printf "${color}━"; done
    for ((i=0; i<empty; i++)); do printf "${RESET}━"; done
    printf "${RESET}] %3d%%%s\n" "${percent}" "${extra}"
}

# seconds -> "3d 4h 12m" / "4h 12m" / "12m"
fmt_dur() {
    local s=${1:-0}
    (( s < 0 )) && s=0
    local d=$(( s / 86400 ))
    local h=$(( (s % 86400) / 3600 ))
    local m=$(( (s % 3600) / 60 ))
    if (( d > 0 )); then
        echo "${d}d ${h}h ${m}m"
    elif (( h > 0 )); then
        echo "${h}h ${m}m"
    else
        echo "${m}m"
    fi
}

# Country of the server's public IP. Cached forever on success,
# 10 min negative cache on failure so logins don't hang.
get_country() {
    local cache=/var/tmp/.motd_country fail=/var/tmp/.motd_country.fail
    local name code out

    if [[ -s "$cache" ]]; then
        cat "$cache"
        return
    fi
    if [[ -n "$(find "$fail" -mmin -10 2>/dev/null)" ]]; then
        echo "N/A"
        return
    fi

    name=$(curl -fsS --max-time 2 https://ifconfig.co/country 2>/dev/null | head -n1 | tr -d '\r')
    code=$(curl -fsS --max-time 2 https://ifconfig.co/country-iso 2>/dev/null | head -n1 | tr -d '\r\n ')
    [[ -z "$code" ]] && code=$(curl -fsS --max-time 2 https://ipinfo.io/country 2>/dev/null | head -n1 | tr -d '\r\n ')

    [[ "$name" =~ ^[A-Za-z\ .,\'-]{2,40}$ ]] || name=""
    [[ "$code" =~ ^[A-Z]{2}$ ]] || code=""

    if [[ -n "$name" && -n "$code" ]]; then
        out="${name} (${code})"
    else
        out="${name}${code}"
    fi

    if [[ -n "$out" ]]; then
        echo "$out" > "$cache" 2>/dev/null
        echo "$out"
    else
        touch "$fail" 2>/dev/null
        echo "N/A"
    fi
}

# --- logo --------------------------------------------------------------------
show_logo() {
    if [[ "${SHOW_LOGO}" = "true" ]]; then
        local term_width logo_width logo_pad_val logo_pad
        term_width="${COLS}"
        logo_width=68
        (( term_width < logo_width + 2 )) && return 0   # на узком терминале логотип ломает вёрстку
        logo_pad_val=$(( (term_width - logo_width) / 2 ))
        [[ "${logo_pad_val}" -lt 0 ]] && logo_pad_val=0
        logo_pad=$(printf '%*s' "${logo_pad_val}" "")

        printf "%b\n" "${COLOR_TITLE}"
        printf "%s%s\n" "${logo_pad}" "                                         .x+=:.                  "
        printf "%s%s\n" "${logo_pad}" "            ..             .ue~~%u.     z\`    ^%                 "
        printf "%s%s\n" "${logo_pad}" "           @L            .d88   z88i       .   <k    x.    .     "
        printf "%s%s\n" "${logo_pad}" "      .   9888i   .dL   x888E  *8888     .@8Ned8\"  .@88k  z88u   "
        printf "%s%s\n" "${logo_pad}" " .udR88N  \`Y888k:*888. :8888E   ^\"\"    .@^%8888\"  ~\"8888 ^8888   "
        printf "%s%s\n" "${logo_pad}" "<888'888k   888E  888I 98888E.=tWc.   x88:  \`)8b.   8888  888R   "
        printf "%s%s\n" "${logo_pad}" "9888 'Y\"    888E  888I 98888N  '888N  8888N=*8888   8888  888R   "
        printf "%s%s\n" "${logo_pad}" "9888        888E  888I 98888E   8888E  %8\"    R88   8888  888R   "
        printf "%s%s\n" "${logo_pad}" "9888        888E  888I '8888E   8888E   @8Wou 9%    8888 ,888B . "
        printf "%s%s\n" "${logo_pad}" "?8888u../  x888N><888'  ?888E   8888\" .888888P\`    \"8888Y 8888\"  "
        printf "%s%s\n" "${logo_pad}" " \"8888P'    \"88\"  888    \"88&   888\"  \`   ^\"F       \`Y\"   'YP    "
        printf "%s%s\n" "${logo_pad}" "   \"P'            88F      \"\"==*\"\"                               "
        printf "%b\n" "${RESET}"
    fi
}

# --- Server (session + system merged) ---------------------------------------
show_server_info() {
    echo -e "${COLOR_TITLE}• Server${RESET}"

    local real_user
    real_user=$(logname 2>/dev/null || true)
    [[ -z "${real_user}" ]] && real_user=$(who 2>/dev/null | awk 'NR==1{print $1}')
    row "User" "${real_user:-Unknown}" "${COLOR_TITLE}"

    local last_login
    last_login=$(journalctl -u ssh.service -u sshd.service -o short-iso -n 300 --no-pager 2>/dev/null \
        | grep -E "Accepted (password|publickey|keyboard-interactive)" \
        | grep -w "${real_user}" \
        | tail -n 2 \
        | head -n 1 \
        | sed -n 's/^\([0-9TZ:+-]*\).* from \([0-9.]*\) port.*/\1 \2/p' \
        | while read -r dt ip; do
            date_str=$(date -d "$dt" "+%d %b %H:%M")
            echo "$date_str from $ip"
          done)
    row "Last login" "${last_login:-not available}"

    local up_s
    up_s=$(awk '{print int($1)}' /proc/uptime 2>/dev/null)
    row "Uptime" "$([[ -n "$up_s" ]] && fmt_dur "$up_s" || echo N/A)"

    row "Hostname" "$(hostname 2>/dev/null || echo Unknown)"

    local os_info
    os_info=$(. /etc/os-release 2>/dev/null && echo "${PRETTY_NAME}")
    row "OS" "${os_info:-Unknown}"

    local ipv4
    ipv4=$(ip -4 addr show scope global 2>/dev/null | awk '/inet/ {print $2}' | cut -d/ -f1 | head -n1)
    row "External IP (v4)" "${ipv4:-N/A}"

    row "Country" "$(get_country)"
    row "Kernel" "$(uname -r 2>/dev/null || echo Unknown)"
}

# --- Resources (RAM, Disk, Docker) ------------------------------------------
show_containers() {
    if ! command -v docker >/dev/null 2>&1; then
        row "Docker" "not installed"
        return
    fi

    local ids
    if ! ids=$(docker ps -q 2>/dev/null); then
        row "Docker" "daemon not running" "${COLOR_RED}"
        return
    fi

    local now name image started ts shown=0 lines=""
    now=$(date +%s)

    if [[ -n "${ids}" ]]; then
        while IFS='|' read -r name image started; do
            [[ -z "${name}" ]] && continue
            [[ "${name,,} ${image,,}" =~ ${HIDE_CONTAINERS} ]] && continue
            ts=$(date -d "${started}" +%s 2>/dev/null) || continue
            lines+="$(row "  ${name}" "$(fmt_dur $(( now - ts )))" "${COLOR_GREEN}")"$'\n'
            shown=$(( shown + 1 ))
        done < <(docker inspect -f '{{.Name}}|{{.Config.Image}}|{{.State.StartedAt}}' ${ids} 2>/dev/null | sed 's#^/##' | sort)
    fi

    row "Containers" "${shown} running"
    [[ -n "${lines}" ]] && printf '%s' "${lines}"
}

show_resources() {
    echo -e "\n${COLOR_TITLE}• Resources${RESET}"

    local mem_total mem_used disk_total disk_used ram_x disk_x n
    read -r mem_total mem_used < <(free -m 2>/dev/null | awk '/^Mem:/ {print $2, $3}')
    read -r disk_total disk_used < <(df -m / 2>/dev/null | awk 'NR==2 {print $2, $3}')

    ram_x=" (${mem_used} MB / ${mem_total} MB)"
    disk_x=$(awk "BEGIN {printf \" (%.1f GB / %.1f GB)\", ${disk_used:-0}/1024, ${disk_total:-0}/1024}")
    # одинаковая ширина, чтобы бары RAM и Disk начинались с одной колонки
    n=${#ram_x}; (( ${#disk_x} > n )) && n=${#disk_x}
    printf -v ram_x '%*s' "${n}" "${ram_x}"
    printf -v disk_x '%*s' "${n}" "${disk_x}"

    bar_row "RAM" "${mem_used}" "${mem_total}" "${ram_x}"
    bar_row "Disk" "${disk_used}" "${disk_total}" "${disk_x}"

    [[ "${SHOW_DOCKER}" == "true" ]] && show_containers
}

# --- optional blocks ---------------------------------------------------------
show_security_info() {
    [[ "${SHOW_SECURITY}" != "true" ]] && return

    echo -e "\n${COLOR_TITLE}• Security${RESET}"

    local failed_count failed_last
    failed_count=$(journalctl -u ssh.service -u sshd.service --since "7 days ago" 2>/dev/null \
        | grep -c "Failed password\|Invalid user\|authentication failure")
    [[ "${failed_count}" =~ ^[0-9]+$ ]] || failed_count=0

    if [[ "${failed_count}" -gt 0 ]]; then
        failed_last=$(journalctl -u ssh.service -u sshd.service --since "7 days ago" -o short-iso 2>/dev/null \
            | grep "Failed password\|Invalid user\|authentication failure" \
            | tail -1 \
            | awk '{print $1}' \
            | xargs -I{} date -d "{}" "+%d %b %H:%M" 2>/dev/null || echo "")
        row "Failed logins (7d)" "${failed_count} attempts${failed_last:+ (last: ${failed_last})}" "${COLOR_RED}"
    else
        row "Failed logins" "none in 7d" "${COLOR_GREEN}"
    fi
}

show_services_info() {
    [[ "${SERVICES_STATUS_ENABLED,,}" != "true" ]] && return

    echo -e "\n${COLOR_TITLE}• Services Status${RESET}"

    if [[ ${#SERVICES[@]} -eq 0 ]]; then
        printf "${COLOR_YELLOW}Настройте список сервисов через motd-set.${RESET}\n"
        return
    fi

    local service
    for service in "${SERVICES[@]}"; do
        if systemctl is-active --quiet "$service" 2>/dev/null; then
            row "$service" "active" "${COLOR_GREEN}"
        elif systemctl is-enabled --quiet "$service" 2>/dev/null; then
            row "$service" "inactive" "${COLOR_YELLOW}"
        else
            row "$service" "disabled/not installed" "${COLOR_RED}"
        fi
    done
}

main() {
    init_layout
    show_logo
    show_server_info
    show_resources
    show_security_info
    show_services_info
    echo
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]] || [[ $- == *i* ]]; then
    main
fi
MOTD_EOF
    chmod +x /etc/profile.d/motd.sh
    install -m 0755 /etc/profile.d/motd.sh /usr/local/bin/motd
    ui_ok "MOTD установлен (Lucent Pink)"
}

summary() {
    ui_section "Готово"
    ui_ok "визуал настроен"
    ui_info "Prompt: Lucent Pink (#FFB3D1 / #FF8FBF / #F7DEAA)"
    ui_info "MOTD: /etc/profile.d/motd.sh + /usr/local/bin/motd"
    ui_hr
    ui_warn "перелогинься или выполни: source /root/.bashrc && motd"
}

setup_prompt
setup_motd
summary
