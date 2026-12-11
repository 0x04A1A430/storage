#!/bin/bash
#
# deploy.sh - server bootstrap in Claude Code style (blood-red).
# Reproduces the current server baseline: updates, snap certbot, network tuning,
# swap off, UFW, SSH, Docker, fail2ban, q.sh, MOTD, cron and rkn-guard.
#
set -uo pipefail

[ "$EUID" -ne 0 ] && { echo "Требуются права root"; exit 1; }

SSH_PORT=2244
CHANGE_SSH=1
WITH_RKN=1
DAILY_REBOOT=0
UPDATE_Q=0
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
        -h|--help) usage; exit 0 ;;
        *) echo "unknown option: $1"; usage; exit 1 ;;
    esac
done

# при --keep-ssh-port берём реальный порт из sshd_config, а не дефолт 2244
if (( CHANGE_SSH == 0 )); then
    SSH_PORT=$(awk 'tolower($1)=="port" {print $2; exit}' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null)
    SSH_PORT="${SSH_PORT:-22}"
fi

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
export NEEDRESTART_MODE=a
mkdir -p /var/log
LOG_FILE="/var/log/deploy-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

ui_banner "SERVER DEPLOY" "bootstrap / network / security / rkn"
ui_info "лог: $LOG_FILE"

# --- base packages + system update -----------------------------------------
setup_packages() {
    ui_section "Обновление и пакеты"
    # ookla speedtest repo on packagecloud is frequently broken and makes apt hang
    if [[ -f "/etc/apt/sources.list.d/ookla_speedtest-cli.list" ]]; then
        mv /etc/apt/sources.list.d/ookla_speedtest-cli.list /etc/apt/sources.list.d/ookla_speedtest-cli.list.disabled
        ui_info "отключена битая репа ookla speedtest"
    fi
    local apt_opts=(-o DPkg::Lock::Timeout=300 -o Acquire::http::Timeout=30 -o Acquire::Retries=3
                    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
    spin_run "apt update" apt-get "${apt_opts[@]}" update -y || fail "apt update"
    spin_run "apt full-upgrade" apt-get "${apt_opts[@]}" full-upgrade -y || ui_warn "apt full-upgrade завершился с ошибкой"
    # демоны/ядерные тулзы (ufw, fail2ban, ipset, cron, rsyslog) в snap не живут — они из apt
    # python3-systemd и nftables нужны fail2ban (backend=systemd, banaction=nftables)
    spin_run "установка пакетов" apt-get "${apt_opts[@]}" install -y --no-install-recommends \
        curl wget git jq unzip ca-certificates gnupg lsb-release \
        software-properties-common apt-transport-https ufw fail2ban nftables python3-systemd \
        unattended-upgrades htop tmux rsyslog ipset whois \
        dnsutils iproute2 cron snapd || fail "установка пакетов"
    spin_run "apt autoremove" apt-get "${apt_opts[@]}" autoremove -y || true
    systemctl enable --now rsyslog >/dev/null 2>&1 || true
}

setup_snap() {
    ui_section "Snap"
    command -v snap >/dev/null 2>&1 || fail "snap не найден"
    systemctl enable --now snapd.socket >/dev/null 2>&1 || true
    spin_run "ожидание snapd" snap wait system seed.loaded || true
    spin_run "snap refresh" snap refresh || ui_warn "snap refresh не прошёл"

    # certbot: официально рекомендуемый способ — snap (apt-версия удаляется)
    if ! snap list certbot >/dev/null 2>&1; then
        apt-get -y remove certbot >/dev/null 2>&1 || true
        if ! spin_run "certbot (snap)" snap install certbot --classic; then
            ui_warn "snap install certbot не сработал — ставлю из apt"
            spin_run "certbot (apt)" apt-get -o DPkg::Lock::Timeout=300 install -y certbot || fail "certbot"
        fi
    else
        ui_info "certbot (snap) уже установлен"
    fi
    [[ -x /snap/bin/certbot ]] && ln -sf /snap/bin/certbot /usr/local/bin/certbot

    # рестарт контейнеров после ЛЮБОГО продления (snap-timer, apt-timer или вручную)
    mkdir -p /etc/letsencrypt/renewal-hooks/deploy
    cat > /etc/letsencrypt/renewal-hooks/deploy/restart-containers.sh <<'EOF'
#!/bin/sh
docker restart remnawave-nginx remnawave-caddy >/dev/null 2>&1 || true
EOF
    chmod +x /etc/letsencrypt/renewal-hooks/deploy/restart-containers.sh
    ui_ok "certbot готов, продление по systemd-таймеру + deploy-hook"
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
    local avail cc=cubic mem_mb ct_max
    avail=$(sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null || true)
    echo "$avail" | grep -qw bbr && cc=bbr

    # conntrack под объём RAM
    mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
    if   (( mem_mb <= 1024 )); then ct_max=262144
    elif (( mem_mb <= 2048 )); then ct_max=524288
    else ct_max=1048576
    fi

    # модули грузятся при буте до применения sysctl, иначе nf_conntrack_* / bbr не применятся
    printf 'nf_conntrack\ntcp_bbr\n' > /etc/modules-load.d/99-vpn.conf
    echo "options nf_conntrack hashsize=$((ct_max / 4))" > /etc/modprobe.d/99-nf-conntrack.conf
    echo $((ct_max / 4)) > /sys/module/nf_conntrack/parameters/hashsize 2>/dev/null || true

    cat > /etc/sysctl.d/99-vpn-tuning.conf <<EOF
# congestion control / qdisc
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = $cc

# latency / throughput
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.tcp_notsent_lowat = 131072
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_no_metrics_save = 1

# buffers (TCP + UDP/QUIC)
net.core.rmem_max = 33554432
net.core.wmem_max = 33554432
net.core.rmem_default = 1048576
net.core.wmem_default = 1048576
net.core.optmem_max = 65536
net.ipv4.tcp_rmem = 4096 262144 33554432
net.ipv4.tcp_wmem = 4096 262144 33554432
net.ipv4.udp_rmem_min = 16384
net.ipv4.udp_wmem_min = 16384

# queues / backlog
net.core.netdev_max_backlog = 32768
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 16384
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_synack_retries = 2
net.ipv4.tcp_abort_on_overflow = 0

# connection lifecycle
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 15
net.ipv4.tcp_max_tw_buckets = 2000000
net.ipv4.tcp_max_orphans = 262144
net.ipv4.tcp_keepalive_time = 120
net.ipv4.tcp_keepalive_probes = 5
net.ipv4.tcp_keepalive_intvl = 15
net.ipv4.ip_local_port_range = 10240 65535
net.ipv4.tcp_rfc1337 = 1

# hygiene (rp_filter loose вместо полного отключения)
net.ipv4.conf.all.rp_filter = 2
net.ipv4.conf.default.rp_filter = 2
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1

# ipv6 off
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1

# conntrack
net.netfilter.nf_conntrack_max = $ct_max
net.netfilter.nf_conntrack_udp_timeout = 30
net.netfilter.nf_conntrack_udp_timeout_stream = 180
net.netfilter.nf_conntrack_tcp_timeout_established = 7440
net.netfilter.nf_conntrack_tcp_timeout_time_wait = 30
net.netfilter.nf_conntrack_tcp_timeout_close_wait = 30
net.netfilter.nf_conntrack_tcp_timeout_fin_wait = 30

# files / vm
fs.file-max = 2097152
fs.nr_open = 1048576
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
    ui_ok "TCP: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)+$(sysctl -n net.core.default_qdisc 2>/dev/null), conntrack_max=$ct_max"
}

disable_swap() {
    ui_section "Swap"
    if swapon --show 2>/dev/null | grep -q .; then
        spin_run "swapoff -a" swapoff -a || ui_warn "swapoff не удался"
    fi
    cp -a /etc/fstab "/etc/fstab.bak.$(date +%s)" 2>/dev/null || true
    sed -i -E '/^[[:space:]]*[^#[:space:]].*[[:space:]]swap[[:space:]]/ s/^/# /' /etc/fstab
    rm -f /swapfile /swap.img
    if swapon --show 2>/dev/null | grep -q .; then
        ui_warn "swap всё ещё активен (zram или своя swap-юнит?) — проверь swapon --show"
    else
        ui_ok "swap отключён, записи в fstab закомментированы"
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
    # 2222 (API ноды) не трогаем — откроется при установке ноды

    local current_port="${SSH_CONNECTION:-}"
    current_port="${current_port##* }"
    if [[ -n "$current_port" && "$current_port" != "$SSH_PORT" ]]; then
        ufw allow "$current_port/tcp" >/dev/null 2>&1 || true
        ui_warn "текущий SSH-порт $current_port оставлен открытым до проверки"
    fi
    ufw --force enable >/dev/null 2>&1
    ui_ok "UFW: $SSH_PORT,80,443,443/udp"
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
    # порты для бана: целевой SSH + текущий сеансовый + 22 (на случай, если порт не применился)
    local ports="$SSH_PORT" cur="${SSH_CONNECTION:-}"
    cur="${cur##* }"
    [[ -n "$cur" && "$cur" != "$ports" ]] && ports+=",$cur"
    [[ ",$ports," != *",22,"* ]] && ports+=",22"

    # fail2ban по умолчанию забывает историю банов через 1 день -> инкрементальный бан не копится
    cat > /etc/fail2ban/fail2ban.local <<'EOF'
[Definition]
dbpurgeage = 5w
EOF

    cat > /etc/fail2ban/jail.d/99-deploy.conf <<EOF
[DEFAULT]
backend = systemd
banaction = nftables
banaction_allports = nftables[type=allports]
ignoreip = 127.0.0.1/8 ::1

bantime = 1h
findtime = 10m
maxretry = 4

# повторные нарушители: бан растёт x2 за каждый повтор, максимум 4 недели
bantime.increment = true
bantime.factor = 1
bantime.maxtime = 4w

[sshd]
enabled = true
port = $ports
mode = aggressive
EOF

    if ! fail2ban-client -t >/dev/null 2>&1; then
        ui_err "конфиг fail2ban не прошёл проверку — убираю свои файлы"
        rm -f /etc/fail2ban/jail.d/99-deploy.conf /etc/fail2ban/fail2ban.local
        return
    fi

    systemctl enable fail2ban >/dev/null 2>&1 || true
    systemctl restart fail2ban >/dev/null 2>&1 || true
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        fail2ban-client status sshd >/dev/null 2>&1 && break
        sleep 1
    done
    if fail2ban-client status sshd >/dev/null 2>&1; then
        ui_ok "fail2ban: sshd [$ports], 4 попытки/10м -> бан 1ч (x2 за повтор, до 4 нед)"
    else
        ui_warn "fail2ban стартовал, но jail sshd не поднялся — journalctl -u fail2ban"
    fi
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

# --- theme -------------------------------------------------------------------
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

if [[ "${_THEME}" == "light" ]]; then
    COLOR_TITLE="\e[1;38;5;160m"
    COLOR_LABEL="\e[38;5;242m"
    COLOR_DIM="\e[38;5;252m"
    COLOR_VALUE="\e[38;5;88m"
    COLOR_GREEN="\e[38;5;28m"
    COLOR_RED="\e[38;5;160m"
    COLOR_YELLOW="\e[38;5;130m"
else
    COLOR_TITLE="\e[1;38;5;160m"
    COLOR_LABEL="\e[38;5;242m"
    COLOR_DIM="\e[38;5;238m"
    COLOR_VALUE="\e[38;5;88m"
    COLOR_GREEN="\e[38;5;77m"
    COLOR_RED="\e[38;5;203m"
    COLOR_YELLOW="\e[38;5;214m"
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
    ui_ok "MOTD установлен (Server / Resources, без CPU и updates)"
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
    # certbot renew теперь по systemd-таймеру (snap) + deploy-hook, из cron убираем
    crontab -l 2>/dev/null | grep -v 'certbot renew' | grep -v '/sbin/reboot' > "$tmp"
    if (( DAILY_REBOOT == 1 )); then
        echo '0 6 * * * /sbin/reboot' >> "$tmp"
    fi
    crontab "$tmp"
    rm -f "$tmp"
    ui_ok "cron: старый certbot-job убран$( (( DAILY_REBOOT == 1 )) && echo ', reboot 06:00')"
}

summary() {
    ui_section "Готово"
    ui_ok "сервер настроен"
    ui_info "SSH: $SSH_PORT/tcp | UFW: $SSH_PORT,80,443,443/udp"
    ui_info "Docker: $(docker --version 2>/dev/null | awk '{print $3}')"
    ui_info "Fail2ban: $(fail2ban-client status 2>/dev/null | awk -F: '/Jail list/{print $2}' | xargs)"
    ui_info "TCP: $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) | swap: $(swapon --show 2>/dev/null | grep -q . && echo on || echo off)"
    command -v rkn-guard >/dev/null 2>&1 && ui_info "rkn-guard: $(rkn-guard --version 2>/dev/null | awk '{print $NF}')"
    ui_hr
    ui_warn "если менял SSH-порт — проверь новый вход, затем закрой старый порт"
    [[ -f /var/run/reboot-required ]] && ui_warn "нужна перезагрузка (обновилось ядро/системные либы)"
}

setup_packages
setup_snap
setup_timezone
setup_network
disable_swap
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
