#!/bin/bash
#
# deploy.sh - server bootstrap in Claude Code style (blood-red).
# Reproduces the current server baseline: network tuning, UFW, SSH, Docker,
# fail2ban, q.sh, MOTD, cron and rkn-guard.
#
set -uo pipefail

[ "$EUID" -ne 0 ] && { echo "Требуются права root"; exit 1; }

SSH_PORT=2244
CHANGE_SSH=1
WITH_RKN=1
DAILY_REBOOT=0
UPDATE_Q=0
PANEL_IP=""   # --panel-ip: Remnawave panel address (node API 2222)
ENV_FILE="/opt/.env"
Q_URL="https://raw.githubusercontent.com/0x04A1A430/storage/main/server/q.sh"
RKN_APP_URL="https://raw.githubusercontent.com/Flecksis/rkn-guard/master/app%20install.sh"
RKN_MANAGER_URL="https://raw.githubusercontent.com/Flecksis/rkn-guard/master/install.sh"
RKN_LIST_GOV="https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/government_networks.list"
RKN_LIST_SCAN="https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/antiscanner.list"
RKN_LIST_SKIPA="https://raw.githubusercontent.com/shadow-netlab/traffic-guard-lists/refs/heads/main/public/skipa.list"

usage() {
    cat <<'EOF'
Usage: deploy.sh [options]

  --ssh-port PORT     SSH port (default: 2244)
  --keep-ssh-port     не менять SSH-порт
  --no-rkn            не устанавливать/обновлять rkn-guard
  --panel-ip IP       разрешить 2222 только с этого адреса (панель)
  --reboot-daily      добавить ежедневный reboot в 06:00
  --update-q          перезаписать /root/q.sh из storage
  -h, --help          эта справка
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ssh-port) SSH_PORT="${2:?}"; shift 2 ;;
        --keep-ssh-port) CHANGE_SSH=0; shift ;;
        --no-rkn) WITH_RKN=0; shift ;;
        --reboot-daily) DAILY_REBOOT=1; shift ;;
        --update-q) UPDATE_Q=1; shift ;;
        --panel-ip) PANEL_IP="${2:?}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1"; usage; exit 1 ;;
    esac
done

# --- palette ---------------------------------------------------------------
UI_TTY=0
UI_UNICODE=0
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
    UI_TTY=1
    if [[ "${COLORTERM:-}" == *truecolor* || "${COLORTERM:-}" == *24bit* ]]; then
        BLOOD=$'\033[38;2;193;18;31m'
        CRIMSON=$'\033[38;2;230;57;70m'
        DARK=$'\033[38;2;74;17;20m'
        ASH=$'\033[38;2;201;184;184m'
        OK=$'\033[38;2;255;107;107m'
        WARN=$'\033[38;2;255;140;66m'
        TEXT=$'\033[38;2;245;230;230m'
        MUTED=$'\033[38;2;154;143;143m'
    elif [[ "$(tput colors 2>/dev/null || echo 0)" -ge 256 ]]; then
        BLOOD=$'\033[38;5;160m'; CRIMSON=$'\033[38;5;196m'
        DARK=$'\033[38;5;52m'; ASH=$'\033[38;5;250m'
        OK=$'\033[38;5;203m'; WARN=$'\033[38;5;208m'
        TEXT=$'\033[38;5;255m'; MUTED=$'\033[38;5;245m'
    else
        BLOOD=$'\033[91m'; CRIMSON=$'\033[31m'; DARK=$'\033[90m'
        ASH=$'\033[37m'; OK=$'\033[91m'; WARN=$'\033[33m'
        TEXT=$'\033[97m'; MUTED=$'\033[90m'
    fi
    BOLD=$'\033[1m'; DIM=$'\033[2m'; NC=$'\033[0m'
else
    BLOOD='' CRIMSON='' DARK='' ASH='' OK='' WARN='' TEXT='' MUTED=''
    BOLD='' DIM='' NC=''
fi

if [[ "$(locale charmap 2>/dev/null || true)" == "UTF-8" ]]; then
    UI_UNICODE=1
    ICON_OK='✓'; ICON_ERR='✗'; ICON_INFO='·'; ICON_MARK='✻'
    SPIN_FRAMES=( '✢' '✳' '✶' '✻' '✽' )
else
    ICON_OK='+'; ICON_ERR='x'; ICON_INFO='*'; ICON_MARK='*'
    SPIN_FRAMES=( '|' '/' '-' '\\' )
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
    printf '  %s  %s\n' "${BLOOD}${ICON_MARK}${NC}" "${BOLD}${TEXT}${1}${NC}"
    printf '     %s\n' "${MUTED}${2}${NC}"
}
ui_section() { echo; printf '  %s %s\n' "${BLOOD}>${NC}" "${BOLD}${TEXT}${1}${NC}"; }
ui_ok()   { printf '  %s %s\n' "${OK}${ICON_OK}${NC}" "$*"; }
ui_warn() { printf '  %s %s\n' "${WARN}!${NC}" "$*"; }
ui_err()  { printf '  %s %s\n' "${CRIMSON}${ICON_ERR}${NC}" "$*"; }
ui_info() { printf '  %s %s\n' "${MUTED}${ICON_INFO}${NC}" "$*"; }

spin_run() {
    local label="$1"; shift
    local frame=0 pid rc start elapsed log
    log="${LOG_FILE:-/dev/null}"
    if [[ "$UI_TTY" -ne 1 ]]; then
        "$@" >>"$log" 2>&1; rc=$?
        [[ $rc -eq 0 ]] && ui_ok "$label" || ui_err "$label"
        return $rc
    fi
    start=$SECONDS
    "$@" >>"$log" 2>&1 & pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        elapsed=$((SECONDS - start))
        printf '\r  %s %s %s\033[K' "${BLOOD}${SPIN_FRAMES[frame]}${NC}" "$label" "${DIM}${elapsed}s${NC}"
        frame=$(( (frame + 1) % ${#SPIN_FRAMES[@]} ))
        sleep 0.09
    done
    wait "$pid"; rc=$?; elapsed=$((SECONDS - start))
    if [[ $rc -eq 0 ]]; then
        printf '\r  %s %s %s\033[K\n' "${OK}${ICON_OK}${NC}" "$label" "${DIM}${elapsed}s${NC}"
    else
        printf '\r  %s %s %s\033[K\n' "${CRIMSON}${ICON_ERR}${NC}" "$label" "${DIM}${elapsed}s${NC}"
    fi
    return $rc
}

fail() { ui_err "$*"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
mkdir -p /var/log
LOG_FILE="/var/log/deploy-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

ui_banner "SERVER DEPLOY" "bootstrap / network / security / rkn"
ui_info "лог: $LOG_FILE"

# --- base packages ---------------------------------------------------------
setup_packages() {
    ui_section "Базовые пакеты"
    # ookla speedtest repo on packagecloud is frequently broken and makes apt hang
    if [[ -f "/etc/apt/sources.list.d/ookla_speedtest-cli.list" ]]; then
        mv /etc/apt/sources.list.d/ookla_speedtest-cli.list /etc/apt/sources.list.d/ookla_speedtest-cli.list.disabled
        ui_info "отключена битая репа ookla speedtest"
    fi
    local apt_opts=(-o DPkg::Lock::Timeout=300 -o Acquire::http::Timeout=30 -o Acquire::Retries=3)
    spin_run "apt update" apt-get "${apt_opts[@]}" update -y || fail "apt update"
    spin_run "установка пакетов" apt-get "${apt_opts[@]}" install -y --no-install-recommends \
        curl wget git jq unzip ca-certificates gnupg lsb-release \
        software-properties-common apt-transport-https ufw fail2ban \
        unattended-upgrades htop tmux rsyslog ipset whois \
        dnsutils iproute2 cron certbot || fail "установка пакетов"
    systemctl enable --now rsyslog >/dev/null 2>&1 || true
}

setup_timezone() {
    ui_section "Время и NTP"
    spin_run "timezone Europe/Saratov" timedatectl set-timezone Europe/Saratov || true
    spin_run "включение NTP" timedatectl set-ntp true || true
}

setup_network() {
    ui_section "Сеть и лимиты"
    modprobe nf_conntrack >/dev/null 2>&1 || true
    modprobe tcp_bbr >/dev/null 2>&1 || true
    local avail cc=cubic
    avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
    echo "$avail" | grep -qw bbr && cc=bbr

    cat > /etc/sysctl.d/99-vpn-tuning.conf <<EOF
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = $cc
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 131072
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.core.netdev_max_backlog = 32768
net.core.optmem_max = 65536
net.ipv4.tcp_rmem = 4096 262144 33554432
net.ipv4.tcp_wmem = 4096 262144 33554432
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_adv_win_scale = 1
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_keepalive_time = 120
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.tcp_max_tw_buckets = 2000000
net.ipv4.ip_local_port_range = 10240 65000
net.ipv4.tcp_max_orphans = 819200
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 8192
net.ipv4.tcp_synack_retries = 2
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
net.core.somaxconn = 16384
net.ipv4.tcp_abort_on_overflow = 0
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_dsack = 1
net.ipv4.tcp_window_scaling = 1
net.ipv4.tcp_ecn = 0
net.ipv4.tcp_frto = 2
net.ipv4.tcp_rfc1337 = 1
net.netfilter.nf_conntrack_max = 262144
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 180
net.netfilter.nf_conntrack_tcp_timeout_established = 7440
vm.swappiness = 10
vm.dirty_ratio = 15
vm.dirty_background_ratio = 5
EOF
    spin_run "sysctl --system" sysctl --system || true

    cat > /etc/security/limits.d/99-vps-optimize.conf <<'EOF'
* soft nofile 1048576
* hard nofile 1048576
root soft nofile 1048576
root hard nofile 1048576
EOF
    mkdir -p /etc/systemd/system.conf.d
    cat > /etc/systemd/system.conf.d/99-nofile.conf <<'EOF'
[Manager]
DefaultLimitNOFILE=1048576
EOF

    mkdir -p /etc/systemd/journald.conf.d
    cat > /etc/systemd/journald.conf.d/99-size.conf <<'EOF'
[Journal]
SystemMaxUse=200M
RuntimeMaxUse=50M
EOF
    systemctl restart systemd-journald >/dev/null 2>&1 || true
    ui_ok "сеть, лимиты и journald настроены"
}

setup_swap() {
    ui_section "Swap"
    if swapon --show 2>/dev/null | grep -q .; then
        ui_info "swap уже активен — пропускаю"
        return
    fi
    if [[ ! -f /swapfile ]]; then
        spin_run "создание /swapfile 512M" fallocate -l 512M /swapfile || fail "fallocate swap"
        chmod 600 /swapfile
        mkswap /swapfile >/dev/null
        swapon /swapfile
        grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
        ui_ok "swap 512M создан"
    fi
}

setup_docker() {
    ui_section "Docker"
    if ! command -v docker >/dev/null 2>&1; then
        install -m 0755 -d /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc || fail "docker gpg"
        chmod a+r /etc/apt/keyrings/docker.asc
        . /etc/os-release
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
            > /etc/apt/sources.list.d/docker.list
        spin_run "apt update (docker)" apt-get -o DPkg::Lock::Timeout=300 -o Acquire::http::Timeout=30 update -y || fail "apt update docker"
        spin_run "установка docker" apt-get -o DPkg::Lock::Timeout=300 -o Acquire::http::Timeout=30 install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin || fail "docker install"
    else
        ui_info "docker уже установлен"
    fi
    systemctl enable --now docker >/dev/null 2>&1 || true
    ui_ok "docker готов: $(docker --version 2>/dev/null | awk '{print $3}')"
}

setup_ufw() {
    ui_section "Firewall"
    sed -i 's/^IPV6=yes/IPV6=no/' /etc/default/ufw 2>/dev/null || true
    ufw default deny incoming >/dev/null 2>&1
    ufw default allow outgoing >/dev/null 2>&1
    ufw default allow routed >/dev/null 2>&1
    ufw allow "$SSH_PORT/tcp" >/dev/null 2>&1
    ufw allow 80/tcp >/dev/null 2>&1
    ufw allow 443/tcp >/dev/null 2>&1
    ufw allow 443/udp >/dev/null 2>&1
    if [[ -n "$PANEL_IP" ]]; then
        ufw allow from "$PANEL_IP" to any port 2222 proto tcp >/dev/null 2>&1
    fi

    local current_port="${SSH_CONNECTION##* }"
    if [[ -n "$current_port" && "$current_port" != "$SSH_PORT" ]]; then
        ufw allow "$current_port/tcp" >/dev/null 2>&1 || true
        ui_warn "текущий SSH-порт $current_port оставлен открытым до проверки"
    fi
    ufw --force enable >/dev/null 2>&1
    ui_ok "UFW: $SSH_PORT,80,443,443/udp${PANEL_IP:+, 2222 from $PANEL_IP}"
}

setup_ssh() {
    ui_section "SSH"
    if (( CHANGE_SSH == 0 )); then
        ui_info "SSH-порт не меняю"
        return
    fi
    cp -a /etc/ssh/sshd_config "/etc/ssh/sshd_config.bak.$(date +%s)" 2>/dev/null || true
    if grep -qE '^[[:space:]]*Port[[:space:]]+' /etc/ssh/sshd_config; then
        sed -i -E "s/^[[:space:]]*Port[[:space:]]+[0-9]+/Port $SSH_PORT/" /etc/ssh/sshd_config
    else
        printf '\nPort %s\n' "$SSH_PORT" >> /etc/ssh/sshd_config
    fi
    mkdir -p /etc/ssh/sshd_config.d
    cat > /etc/ssh/sshd_config.d/00-hardening.conf <<'EOF'
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
KbdInteractiveAuthentication no
MaxAuthTries 4
LoginGraceTime 20
ClientAliveInterval 300
ClientAliveCountMax 2
X11Forwarding no
PrintLastLog yes
EOF
    if ! sshd -t 2>/dev/null; then
        ui_err "sshd_config не прошёл проверку — восстанавливаю backup"
        cp -a "$(ls -t /etc/ssh/sshd_config.bak.* | head -1)" /etc/ssh/sshd_config
        fail "SSH не изменён"
    fi
    systemctl restart ssh >/dev/null 2>&1 || systemctl restart sshd >/dev/null 2>&1 || true
    ui_ok "SSH слушает порт $SSH_PORT"
    ui_warn "проверь вход на новом порту перед закрытием старого"
}

setup_fail2ban() {
    ui_section "Fail2ban"
    cat > /etc/fail2ban/jail.d/99-deploy.conf <<EOF
[DEFAULT]
banaction = nftables
banaction_allports = nftables[type=allports]
backend = systemd

[sshd]
enabled = true
port = $SSH_PORT
EOF
    systemctl enable --now fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true
    ui_ok "fail2ban: jail sshd, nftables, 5 попыток"
}

setup_unattended() {
    ui_section "Автообновления"
    cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
EOF
    systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true
    ui_ok "unattended-upgrades включён"
}

setup_qsh() {
    ui_section "q.sh и shell"
    if [[ ! -f /root/q.sh || "$UPDATE_Q" -eq 1 ]]; then
        spin_run "загрузка q.sh" curl -fsSL "$Q_URL" -o /root/q.sh || fail "не удалось скачать q.sh"
        chmod +x /root/q.sh
        ui_ok "q.sh установлен"
    else
        ui_info "q.sh уже есть — не перезаписываю"
    fi

    if ! grep -q "alias q=" /root/.bashrc 2>/dev/null; then
        cat >> /root/.bashrc <<'EOF'

# >>> q.sh aliases >>>
alias q='/root/q.sh'
alias status='q status'
alias start='q start all'
alias stop='q stop all'
alias restart='q restart all'
alias clear='q clear'
alias zip='q zip'
alias st='q st'
alias ports='ss -tulnp'
alias logs='journalctl -f'
alias reload='source /root/.bashrc'
# <<< q.sh aliases <<<
EOF
    fi

    if ! grep -q '# >>> custom prompt >>>' /root/.bashrc 2>/dev/null; then
        cat >> /root/.bashrc <<'PROMPT_EOF'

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

PROMPT_COMMAND='__p="$PWD"; if [ "$__p" = "/root" ]; then _D="~"; else __p="${__p/#\/root\//~\/}"; IFS=/ read -ra __a <<< "$__p"; __n=${#__a[@]}; if [ $__n -gt 4 ]; then _D=".../${__a[$__n-3]}/${__a[$__n-2]}/${__a[$__n-1]}"; else _D="$__p"; fi; fi; _GB=$(_git_branch)'
PS1="\[\033[38;5;196m\]cy6su\[\033[38;5;242m\][\[\033[38;5;88m\]${_VPS_IP}\[\033[38;5;242m\]@\[\033[38;5;196m\]\${_D}\[\033[38;5;208m\]\${_GB}\[\033[38;5;242m\]] \[\033[38;5;196m\]→\[\033[0m\] "
# <<< custom prompt <<<
PROMPT_EOF
    fi
    ui_ok "shell-алиасы и промпт готовы"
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

if [[ -f "/etc/dist-motd.conf" ]]; then
    source "/etc/dist-motd.conf"
else
    SHOW_LOGO=true
    SHOW_CPU=true
    SHOW_MEM=true
    SHOW_DOCKER=true
    SHOW_DOCKER_STATUS=true
    SHOW_DOCKER_RUNNING_LIST=false
    SHOW_UPDATES=true
    SHOW_SECURITY=false
    SERVICES_STATUS_ENABLED=false
fi

# Detect terminal background and set color theme
# Override via config: COLOR_THEME=auto|dark|light
_detect_theme() {
    local theme="${COLOR_THEME:-auto}"
    if [[ "${theme}" == "auto" ]]; then
        # Try COLORFGBG: "fg;bg" — bg < 8 means dark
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

# Custom palette: dark red (256-color 160) + gray (242)
if [[ "${_THEME}" == "light" ]]; then
    COLOR_TITLE="\e[1;38;5;160m"
    COLOR_LABEL="\e[38;5;242m"
    COLOR_VALUE="\e[38;5;88m"
    COLOR_GREEN="\e[38;5;28m"
    COLOR_RED="\e[38;5;160m"
    COLOR_YELLOW="\e[38;5;130m"
    BOLD="\e[1m"
    RESET="\e[0m"
else
    COLOR_TITLE="\e[1;38;5;160m"
    COLOR_LABEL="\e[38;5;242m"
    COLOR_VALUE="\e[38;5;88m"
    COLOR_GREEN="\e[38;5;77m"
    COLOR_RED="\e[38;5;203m"
    COLOR_YELLOW="\e[38;5;214m"
    BOLD="\e[1m"
    RESET="\e[0m"
fi
readonly COLOR_TITLE COLOR_LABEL COLOR_VALUE COLOR_GREEN COLOR_RED COLOR_YELLOW BOLD RESET

readonly TOILET="/usr/bin/toilet"
readonly LAST="/usr/bin/last"
readonly LASTLOG="/usr/bin/lastlog"
readonly WHO="/usr/bin/who"
readonly UPTIME="/usr/bin/uptime"
readonly HOSTNAME="/bin/hostname"
readonly LSB_RELEASE="/usr/bin/lsb-release"
readonly IP="/sbin/ip"
readonly UNAME="/bin/uname"
readonly VMSTAT="/usr/bin/vmstat"
readonly FREE="/usr/bin/free"
readonly DF="/bin/df"
readonly CAT="/bin/cat"
readonly AWK="/usr/bin/awk"
readonly CUT="/usr/bin/cut"
readonly HEAD="/usr/bin/head"
readonly TAIL="/usr/bin/tail"
readonly GREP="/bin/grep"
readonly SED="/bin/sed"
readonly DOCKER="/usr/bin/docker"
readonly WC="/usr/bin/wc"
readonly SYSTEMCTL="/bin/systemctl"

bar() {
    local used=$1
    local total=$2
    local label_extra="${3:-}"
    local width=30
    
    if [[ ! "${used}" =~ ^[0-9]+$ ]] || [[ ! "${total}" =~ ^[0-9]+$ ]] || [[ "${total}" -eq 0 ]]; then
        printf "[%-${width}s] N/A" ""
        return
    fi
    
    local percent=$((100 * used / total))
    local filled=$((width * used / total))
    local empty=$((width - filled))
    local color
    
    if [[ "${percent}" -lt 50 ]]; then 
        color="${COLOR_GREEN}"
    elif [[ "${percent}" -lt 80 ]]; then 
        color="${COLOR_YELLOW}"
    else 
        color="${COLOR_RED}"
    fi
    
    printf "["
    for ((i=0; i<filled; i++)); do printf "${color}━"; done
    for ((i=0; i<empty; i++)); do printf "${RESET}━"; done
    printf "${RESET}] %d%%%s" "${percent}" "${label_extra}"
}

safe_cmd() {
    local cmd_output
    if cmd_output=$("$@" 2>/dev/null); then
        printf '%s' "${cmd_output}"
    else
        printf 'N/A'
    fi
}

format_uptime() {
    local seconds
    seconds=$(cat /proc/uptime 2>/dev/null | awk '{print int($1)}')
    if [[ -z "${seconds}" ]]; then
        echo "N/A"
        return
    fi
    local days=$(( seconds / 86400 ))
    local hours=$(( (seconds % 86400) / 3600 ))
    local mins=$(( (seconds % 3600) / 60 ))
    if [[ ${days} -gt 0 ]]; then
        echo "${days} days ${hours}h ${mins}m"
    elif [[ ${hours} -gt 0 ]]; then
        echo "${hours}h ${mins}m"
    else
        echo "${mins}m"
    fi
}

show_logo() {
    if [[ "${SHOW_LOGO}" = "true" ]]; then
        local term_width logo_width logo_pad_val logo_pad
        term_width=$(tput cols 2>/dev/null || stty size 2>/dev/null | awk '{print $2}')
        if [[ -z "${term_width}" ]] || [[ "${term_width}" -lt 40 ]] 2>/dev/null; then
            term_width=120
        fi
        logo_width=68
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

show_session_info() {
    echo -e "${COLOR_TITLE}• Session Details${RESET}"

    local real_user
    real_user=$(safe_cmd /usr/bin/logname)
    if [[ "${real_user}" = "N/A" || -z "${real_user}" ]]; then
        real_user=$(safe_cmd "${WHO}" | "${AWK}" 'NR==1{print $1}')
    fi
    printf "${COLOR_LABEL}%-22s${COLOR_TITLE}%s${RESET}\n" "User:" "${real_user:-Unknown}"

    local last_login
    last_login=$(journalctl -u ssh.service -u sshd.service -o short-iso -n 30 \
        | grep -E "Accepted (password|publickey|keyboard-interactive)" \
        | grep -w "${real_user}" \
        | tail -n 2 \
        | head -n 1 \
        | sed -n 's/^\([0-9TZ:+-]*\).* from \([0-9.]*\) port.*/\1 \2/p' \
        | while read dt ip; do
            date_str=$(date -d "$dt" "+%d %b %H:%M")
            echo "$date_str from $ip"
          done)

    if [[ -n "$last_login" ]]; then
        printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Last login:" "$last_login"
    else
        echo -e "${COLOR_LABEL}Last login:${RESET} not available"
    fi

    local uptime_fmt
    uptime_fmt=$(format_uptime)
    printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Uptime:" "${uptime_fmt}"
}

show_system_info() {
    echo -e "\n${COLOR_TITLE}• System Details${RESET}"
    
    local hostname_value
    hostname_value=$(safe_cmd "${HOSTNAME}")
    printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Hostname:" "${hostname_value:-Unknown}"
    
    local os_info
    if [[ -x "${LSB_RELEASE}" ]]; then
        os_info=$(safe_cmd "${LSB_RELEASE}" -ds)
    elif [[ -f "/etc/os-release" ]]; then
        os_info=$(safe_cmd "${GREP}" PRETTY_NAME /etc/os-release | "${CUT}" -d= -f2 | tr -d '"')
    else
        os_info="Unknown"
    fi
    printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "OS:" "${os_info}"
    
    local ipv4
    if [[ -x "${IP}" ]]; then
        ipv4=$(safe_cmd "${IP}" -4 addr show scope global | "${AWK}" '/inet/ {print $2}' | "${CUT}" -d/ -f1 | "${HEAD}" -n1)
    fi
    printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "External IP (v4):" "${ipv4:-N/A}"
    
    local kernel_version
    kernel_version=$(safe_cmd "${UNAME}" -r)
    printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Kernel:" "${kernel_version:-Unknown}"
}

show_cpu_info() {
    if [[ "${SHOW_CPU}" = "true" ]]; then
        echo -e "\n${COLOR_TITLE}• CPU${RESET}"
        
        local cpu_model
        if [[ -f "/proc/cpuinfo" ]]; then
            cpu_model=$(safe_cmd "${GREP}" -m1 "model name" /proc/cpuinfo | "${CUT}" -d ':' -f2 | "${SED}" 's/^ //')
        fi
        printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Model:" "${cpu_model:-Unknown}"
        
        local cpu_idle cpu_usage
        if [[ -x "${VMSTAT}" ]]; then
            cpu_idle=$(safe_cmd "${VMSTAT}" 1 2 | "${TAIL}" -1 | "${AWK}" '{print $15}')
            if [[ "${cpu_idle}" =~ ^[0-9]+$ ]]; then
                cpu_usage=$((100 - cpu_idle))
            else
                cpu_usage="N/A"
            fi
        else
            cpu_usage="N/A"
        fi
        
        printf "${COLOR_LABEL}%-22s" "Usage:"
        if [[ "${cpu_usage}" != "N/A" ]]; then
            bar "${cpu_usage}" 100
        else
            printf "N/A"
        fi
        echo
        
        local load_avg
        if [[ -f "/proc/loadavg" ]]; then
            load_avg=$(safe_cmd "${AWK}" '{print $1 " / " $2 " / " $3}' /proc/loadavg)
        fi
        printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Load average:" "${load_avg:-Unknown}"
    fi
}

show_memory_info() {
    if [[ "${SHOW_MEM}" = "true" ]]; then
        echo -e "\n${COLOR_TITLE}• RAM & Disk${RESET}"
        
        if [[ -x "${FREE}" ]]; then
            local mem_total mem_used mem_total_mb mem_used_mb
            mem_total=$(safe_cmd "${FREE}" -m | "${AWK}" '/Mem:/ {print $2}')
            mem_used=$(safe_cmd "${FREE}" -m | "${AWK}" '/Mem:/ {print $3}')
            
            printf "${COLOR_LABEL}%-22s" "RAM:"
            if [[ "${mem_total}" =~ ^[0-9]+$ ]] && [[ "${mem_used}" =~ ^[0-9]+$ ]]; then
                local mem_label
                if [[ "${mem_total}" -ge 1024 ]]; then
                    mem_label=$(awk "BEGIN {printf \" (%d MB / %d MB)\", ${mem_used}, ${mem_total}}")
                else
                    mem_label=" (${mem_used} MB / ${mem_total} MB)"
                fi
                bar "${mem_used}" "${mem_total}" "${mem_label}"
            else
                printf "N/A"
            fi
            echo
        fi
        
        if [[ -x "${DF}" ]]; then
            local disk_used disk_total disk_used_gb disk_total_gb
            disk_used=$(safe_cmd "${DF}" -m / | "${AWK}" 'NR==2{print $3}')
            disk_total=$(safe_cmd "${DF}" -m / | "${AWK}" 'NR==2{print $2}')
            
            printf "${COLOR_LABEL}%-22s" "Disk:"
            if [[ "${disk_used}" =~ ^[0-9]+$ ]] && [[ "${disk_total}" =~ ^[0-9]+$ ]]; then
                local disk_label
                disk_label=$(awk "BEGIN {printf \" (%.1f GB / %.1f GB)\", ${disk_used}/1024, ${disk_total}/1024}")
                bar "${disk_used}" "${disk_total}" "${disk_label}"
            else
                printf "N/A"
            fi
            echo
        fi
    fi
}

show_docker_info() {
    if [[ "${SHOW_DOCKER}" == "true" ]] && [[ -x "${DOCKER}" ]]; then
        echo -e "\n${COLOR_TITLE}• Docker${RESET}"

        if [[ "${SHOW_DOCKER_STATUS}" != "true" ]] && [[ "${SHOW_DOCKER_RUNNING_LIST}" != "true" ]]; then
            printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Docker:" "info disabled by configuration"
            return
        fi

        local runningnamesoutput totalnamesoutput
        runningnamesoutput=$(safe_cmd "${DOCKER}" ps --format '{{.Names}}' 2>/dev/null)
        totalnamesoutput=$(safe_cmd "${DOCKER}" ps -a --format '{{.Names}}' 2>/dev/null)
        local runningcount=0 totalcount=0

        if [[ "${runningnamesoutput}" != "N/A" ]] && [[ -n "${runningnamesoutput}" ]]; then
            runningcount=$(echo "${runningnamesoutput}" | "${WC}" -l)
        fi
        if [[ "${totalnamesoutput}" != "N/A" ]] && [[ -n "${totalnamesoutput}" ]]; then
            totalcount=$(echo "${totalnamesoutput}" | "${WC}" -l)
        fi

        if [[ "${SHOW_DOCKER_STATUS}" == "true" ]]; then
            printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Containers:" "${runningcount} / ${totalcount}"
        fi

        if [[ "${SHOW_DOCKER_RUNNING_LIST}" == "true" ]] && [[ "${runningcount}" -gt 0 ]] && [[ "${runningnamesoutput}" != "N/A" ]]; then
            echo -e "${COLOR_LABEL}Running Containers:${RESET}"
            local names_array=()
            while IFS= read -r line; do
                [[ -n "$line" ]] && names_array+=("$line")
            done <<< "${runningnamesoutput}"
            for ((i = 0; i < ${#names_array[@]}; i+=2)); do
                if [[ $((i + 1)) -lt ${#names_array[@]} ]]; then
                    printf " ${COLOR_VALUE}%-30s%-30s${RESET}\n" "${names_array[$i]}" "${names_array[$((i + 1))]}"
                else
                    printf " ${COLOR_VALUE}%-30s${RESET}\n" "${names_array[$i]}"
                fi
            done
        fi

    elif [[ "${SHOW_DOCKER}" == "true" ]]; then
        echo -e "\n${COLOR_TITLE}• Docker${RESET}"
        printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Docker:" "not installed"
    fi
}

show_updates_info() {
    if [[ "${SHOW_UPDATES}" = "true" ]]; then
        echo -e "\n${COLOR_TITLE}• Updates Available${RESET}"
        
        local updates_count security_count
        
        if command -v apt >/dev/null 2>&1; then
            updates_count=$(safe_cmd apt list --upgradable 2>/dev/null | "${GREP}" -v "Listing" | "${WC}" -l)
            
            if [[ "${updates_count}" =~ ^[0-9]+$ ]] && [[ "${updates_count}" -gt 0 ]]; then
                printf "${COLOR_LABEL}%-22s${COLOR_YELLOW}%s packages${RESET}\n" "Total updates:" "${updates_count}"
                
                if [[ -x "/usr/lib/update-notifier/apt-check" ]]; then
                    local apt_check_output
                    apt_check_output=$(safe_cmd /usr/lib/update-notifier/apt-check 2>&1)
                    security_count=$(echo "${apt_check_output}" | "${CUT}" -d';' -f2)
                    
                    if [[ "${security_count}" =~ ^[0-9]+$ ]] && [[ "${security_count}" -gt 0 ]]; then
                        printf "${COLOR_LABEL}%-22s${COLOR_RED}%s security${RESET}\n" "Security updates:" "${security_count}"
                    fi
                fi
                
                echo -e "${COLOR_LABEL}Run 'sudo apt upgrade' to install updates${RESET}"
            else
                printf "${COLOR_LABEL}%-22s${COLOR_GREEN}%s${RESET}\n" "Status:" "System is up to date"
            fi
        else
            printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Updates:" "apt not available"
        fi
    fi
}

show_security_info() {
    if [[ "${SHOW_SECURITY}" != "true" ]]; then
        return
    fi

    echo -e "\n${COLOR_TITLE}• Security${RESET}"

    local failed_count failed_last
    failed_count=$(journalctl -u ssh.service -u sshd.service --since "7 days ago" 2>/dev/null \
        | grep -c "Failed password\|Invalid user\|authentication failure" 2>/dev/null || echo "0")
    if [[ ! "${failed_count}" =~ ^[0-9]+$ ]]; then
        failed_count=0
    fi

    if [[ "${failed_count}" -gt 0 ]]; then
        failed_last=$(journalctl -u ssh.service -u sshd.service --since "7 days ago" -o short-iso 2>/dev/null \
            | grep "Failed password\|Invalid user\|authentication failure" \
            | tail -1 \
            | awk '{print $1}' \
            | xargs -I{} date -d "{}" "+%d %b %H:%M" 2>/dev/null || echo "")

        printf "${COLOR_LABEL}%-22s${COLOR_RED}%s${RESET}" "Failed logins (7d):" "${failed_count} attempts"
        if [[ -n "${failed_last}" ]]; then
            printf "${COLOR_VALUE} (last: %s)${RESET}" "${failed_last}"
        fi
        echo
    else
        printf "${COLOR_LABEL}%-22s${COLOR_GREEN}%s${RESET}\n" "Failed logins:" "none since boot"
    fi

    local real_user
    real_user=$(logname 2>/dev/null || echo "")
    if [[ -n "${real_user}" ]]; then
        local home_dir key_count
        home_dir=$(getent passwd "${real_user}" | cut -d: -f6 2>/dev/null || echo "")
        if [[ -f "${home_dir}/.ssh/authorized_keys" ]]; then
            key_count=$(grep -c "^ssh-\|^ecdsa-\|^sk-" "${home_dir}/.ssh/authorized_keys" 2>/dev/null || true); key_count=${key_count:-0}
            printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "Authorized keys:" "${key_count} key(s)"
        fi
    fi
}

show_services_info() {
  if [[ -f "/etc/dist-motd.conf" ]]; then
    source "/etc/dist-motd.conf"
  fi

  if [[ "${SERVICES_STATUS_ENABLED,,}" != "true" ]]; then
    return
  fi

  echo -e "\n${COLOR_TITLE}• Services Status${RESET}"

  if [[ ${#SERVICES[@]} -eq 0 ]]; then
    printf "${COLOR_YELLOW}Настройте список сервисов через motd-set.${RESET}"
    return
  fi

  for service in "${SERVICES[@]}"; do
    if command -v systemctl >/dev/null 2>&1; then
      if systemctl is-active --quiet "$service"; then
        printf "${COLOR_LABEL}%-22s${COLOR_GREEN}%s${RESET}\n" "$service:" "active"
      elif systemctl is-enabled --quiet "$service"; then
        printf "${COLOR_LABEL}%-22s${COLOR_YELLOW}%s${RESET}\n" "$service:" "inactive"
      else
        printf "${COLOR_LABEL}%-22s${COLOR_RED}%s${RESET}\n" "$service:" "disabled/not installed"
      fi
    else
      printf "${COLOR_LABEL}%-22s${COLOR_VALUE}%s${RESET}\n" "$service:" "systemctl not available"
    fi
  done
}

main() {
    show_logo
    show_session_info
    show_system_info
    show_cpu_info
    show_memory_info
    show_docker_info
    show_security_info
    show_services_info
    show_updates_info 
    echo
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]] || [[ $- == *i* ]]; then
    main
fi
MOTD_EOF
    chmod +x /etc/profile.d/motd.sh
    install -m 0755 /etc/profile.d/motd.sh /usr/local/bin/motd
    ui_ok "MOTD установлен (distillium, логотип 68, 160/88/242)"
}

setup_rkn() {
    ui_section "RKN-GUARD"
    if (( WITH_RKN == 0 )); then
        ui_info "пропущено (--no-rkn)"
        return
    fi
    apt-get -o DPkg::Lock::Timeout=120 install -y rsyslog ipset whois >/dev/null 2>&1 || true
    systemctl enable --now rsyslog >/dev/null 2>&1 || true

    if ! command -v rkn-guard >/dev/null 2>&1; then
        spin_run "установка rkn-guard" bash -c "curl -fsSL '$RKN_APP_URL' | bash" || fail "rkn-guard install"
        spin_run "правила rkn-guard" rkn-guard full -u "$RKN_LIST_GOV" -u "$RKN_LIST_SCAN" -u "$RKN_LIST_SKIPA" --enable-logging || ui_warn "rkn-guard: проверь списки"
    else
        spin_run "обновление списков rkn-guard" rkn-guard update -u "$RKN_LIST_GOV" -u "$RKN_LIST_SCAN" -u "$RKN_LIST_SKIPA" || ui_warn "rkn-guard update"
    fi

    spin_run "менеджер rkn" curl -fsSL "$RKN_MANAGER_URL" -o /opt/rkn-guard-manager.sh || true
    chmod +x /opt/rkn-guard-manager.sh 2>/dev/null || true
    cat > /usr/local/bin/rkn <<'EOF'
#!/usr/bin/env bash
exec /opt/rkn-guard-manager.sh "$@"
EOF
    chmod +x /usr/local/bin/rkn

    mkdir -p /var/log
    touch /var/log/iptables-scanners-{ipv4,ipv6}.log /opt/rkn-guard-manual.list
    chown syslog:adm /var/log/iptables-scanners-*.log 2>/dev/null || true
    chmod 640 /var/log/iptables-scanners-*.log 2>/dev/null || true
    systemctl restart antiscan-aggregate.service >/dev/null 2>&1 || true
    systemctl restart antiscan-aggregate.timer >/dev/null 2>&1 || true
    ui_ok "rkn-guard готов (rkn — меню)"
}

setup_cron() {
    ui_section "Cron"
    local tmp
    tmp=$(mktemp)
    crontab -l 2>/dev/null | grep -v 'certbot renew' | grep -v '/sbin/reboot' > "$tmp"
    echo '0 5 * * 0 /usr/bin/certbot renew --quiet --deploy-hook "docker restart remnawave-nginx remnawave-caddy 2>/dev/null || true" > /dev/null 2>&1' >> "$tmp"
    if (( DAILY_REBOOT == 1 )); then
        echo '0 6 * * * /sbin/reboot' >> "$tmp"
    fi
    crontab "$tmp"
    rm -f "$tmp"
    ui_ok "cron: certbot 05:00 Вс$( (( DAILY_REBOOT == 1 )) && echo ', reboot 06:00')"
}

summary() {
    ui_section "Готово"
    ui_ok "сервер настроен"
    ui_info "SSH: $SSH_PORT/tcp | UFW: $SSH_PORT,80,443,443/udp"
    ui_info "Docker: $(docker --version 2>/dev/null | awk '{print $3}')"
    ui_info "Fail2ban: $(fail2ban-client status 2>/dev/null | awk -F: '/Jail list/{print $2}' | xargs)"
    command -v rkn-guard >/dev/null 2>&1 && ui_info "rkn-guard: $(rkn-guard --version 2>/dev/null | awk '{print $NF}')"
    ui_hr
    ui_warn "если менял SSH-порт — проверь новый вход, затем закрой старый порт"
}

setup_packages
setup_timezone
setup_network
setup_swap
setup_docker
setup_ufw
setup_ssh
setup_fail2ban
setup_unattended
setup_qsh
setup_motd
setup_rkn
setup_cron
summary
