#!/bin/bash

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root"
   exit 1
fi

ENV_FILE="/opt/.env"
if [[ -f "$ENV_FILE" ]]; then
    # shellcheck source=/dev/null
    set -a
    source "$ENV_FILE"
    set +a
fi

# --- palette (Lucent Pink) --------------------------------------------------
# Claude Code-like typography and motion, colors synced with visual.sh.
UI_TTY=0
UI_UNICODE=0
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
    BOLD=$'\033[1m'
    DIM=$'\033[2m'
    NC=$'\033[0m'
else
    PINK='' HOT='' DARK='' MUTED='' OK='' WARN='' ERR='' TEXT=''
    BOLD='' DIM='' NC=''
fi

if [[ "$(locale charmap 2>/dev/null || true)" == "UTF-8" ]]; then
    UI_UNICODE=1
    ICON_OK='✓'
    ICON_ERR='✗'
    ICON_INFO='·'
    ICON_WARN='!'
    ICON_MARK='✻'
    SPIN_FRAMES=( '✢' '✳' '✶' '✻' '✽' )
else
    ICON_OK='+'
    ICON_ERR='x'
    ICON_INFO='*'
    ICON_WARN='!'
    ICON_MARK='*'
    SPIN_FRAMES=( '|' '/' '-' '\\' )
fi

SUCCESS="${OK}${ICON_OK}${NC}"
ERROR="${ERR}${ICON_ERR}${NC}"
ARROW="${PINK}>${NC}"

# --- i18n (RU/EN; persisted in ~/.q-lang) ----------------------------------
LANG_FILE="${Q_LANG_FILE:-$HOME/.q-lang}"
case "${Q_LANG:-}" in
    en|EN|En) Q_LANG=en ;;
    ru|RU|Ru) Q_LANG=ru ;;
    *)
        if [[ -r "$LANG_FILE" ]]; then
            IFS= read -r _q_lang < "$LANG_FILE" || true
            case "${_q_lang:-}" in en|EN|En) Q_LANG=en ;; *) Q_LANG=ru ;; esac
        else
            Q_LANG=ru
        fi
        ;;
esac

declare -A MSG_RU=(
    [banner_subtitle]='host control / services / cleanup / backup'
    [banner_subtitle_short]='host control'
    [tip]='q.sh — меню | q.sh status | q.sh start all | q.sh opn'
    [whitelist_need_path]='Укажи путь: %s white add /root/bot'
    [whitelist_already]='уже в белом списке: %s'
    [whitelist_added]='добавлено в белый список: %s'
    [whitelist_need_del_path]='Укажи путь: %s white del /root/bot'
    [whitelist_builtin]='встроенная защита, удалить нельзя: %s'
    [whitelist_removed]='удалено из белого списка: %s'
    [whitelist_notfound]='не найдено в белом списке: %s'
    [whitelist_builtin_title]='ВСТРОЕННЫЕ ЗАЩИТЫ'
    [whitelist_user_title]='ПОЛЬЗОВАТЕЛЬСКИЙ СПИСОК'
    [whitelist_empty]='(пусто)'
    [clean_skip]='(белый список)'
    [clean_removed]='удалено: %s'
    [cleanup_system]='Система'
    [cleanup_tmp]='временные файлы: /tmp, /var/tmp'
    [cleanup_containers]='Контейнеры и пакеты'
    [cleanup_no_docker]='docker не установлен'
    [cleanup_snap]='snap: удаление устаревших ревизий'
    [cleanup_caches_title]='Кэши и мусор проектов'
    [cleanup_caches]='кэши Python/Node и __pycache__'
    [cleanup_root_title]='Очистка /root'
    [cleanup_root_info]='настройки и данные OpenCode защищены'
    [cleanup_zombies]='зомби-процессы'
    [cleanup_done]='ОЧИСТКА ЗАВЕРШЕНА'
    [cleanup_removed]='удалено'
    [cleanup_skipped]='пропущено'
    [cleanup_freed]='освобождено'
    [backup_env_missing]='Не заданы переменные в %s (нужны TG_BOT_TOKEN и TG_CHAT_ID)'
    [backup_section]='Архив'
    [backup_tar]='создание tar.gz'
    [backup_tar_err]='ошибка создания архива'
    [backup_archive]='архив: %s'
    [backup_zip]='упаковка в zip'
    [backup_zip_err]='ошибка создания zip'
    [backup_sending]='отправка...'
    [backup_split]='архив больше 45 MB - делю на части'
    [backup_prep_err]='не удалось подготовить файл к отправке'
    [backup_sent_part]='отправлено: %s'
    [backup_send_err]='ошибка отправки %s: %s'
    [backup_sent]='бэкап отправлен в Telegram'
    [backup_left]='часть файлов оставлена для повторной отправки: %s'
    [cron_daily]='ежедневно в 04:00'
    [no_tmux]='tmux не установлен'
    [no_opencode]='opencode не найден в PATH'
    [session_exists]='сессия уже существует, подключаюсь'
    [session_fail]='не удалось создать сессию (opencode завершился?)'
    [session_created]='сессия создана: %s'
    [pbackup_db]='База данных'
    [pbackup_pgdump_warn]='pg_dump не удался — архив будет без базы'
    [pbackup_files]='Файлы'
    [pbackup_pack]='Упаковка'
    [pbackup_zip]='zip (AES, пароль)'
    [pbackup_zip_big]='zip: %s — больше цели 30 MB'
    [pbackup_zip_ok]='zip: %s (%s MB · цель < 30 MB)'
    [pbackup_nosend]='режим nosend — файл оставлен: %s'
    [pbackup_split]='архив больше 45 MB — делю на части'
    [hint_select]='↑↓ выбор'
    [hint_run]='Enter выполнить'
    [hint_quick]='1-9 быстрый выбор'
    [hint_lang]='L язык'
    [hint_exit]='0/q выход'
    [menu_pause_arrow]='Нажмите любую клавишу, чтобы вернуться в меню...'
    [menu_pause_text]='Нажмите Enter, чтобы вернуться в меню...'
    [menu_choose_text]='Выберите действие [0-10, L]: '
    [menu_invalid]='неверный выбор: %s'
    [menu_confirm_cleanup]='Очистить систему (apt, journal, docker, кэши)?'
    [menu_registry_empty]='services_registry пуст — добавь сервис в q.sh'
    [menu_pick_service]='ID или all [0 — назад]: '
    [menu_service_not_found]='сервис не найден: %s'
    [wl_add]='Добавить путь'
    [wl_del]='Удалить путь'
    [wl_back]='Назад'
    [wl_choose]='Выберите действие: '
    [wl_path]='Путь: '
    [hdr_services]='СЕРВИСЫ'
    [hdr_opencode]='OPENCODE'
    [hdr_maintenance]='ОБСЛУЖИВАНИЕ'
    [hdr_whitelist]='WHITELIST'
    [hdr_settings]='НАСТРОЙКИ'
    [hdr_exit]='ВЫХОД'
    [help_intro]='Запуск без аргументов — интерактивное меню (широкий терминал: стрелки, узкий: цифры)'
    [help_services_desc]='управление сервисами'
    [help_status_desc]='статус и аптайм'
    [help_opn_desc]='открыть tmux-сессию opencode'
    [help_clear_desc]='очистка (настройки OpenCode защищены)'
    [help_zip_desc]='essentials: БД + конфиги + бот -> Telegram (цель <30 MB)'
    [help_cron_desc]='автобэкап в 04:00'
    [help_white_desc]='защищённые пути'
    [help_lang_desc]='язык интерфейса (сохраняется)'
    [lang_current]='Язык: %s (%s)'
    [lang_set]='Язык: %s (сохранено)'
)
declare -A MSG_EN=(
    [banner_subtitle]='host control / services / cleanup / backup'
    [banner_subtitle_short]='host control'
    [tip]='q.sh — menu | q.sh status | q.sh start all | q.sh opn'
    [whitelist_need_path]='Specify a path: %s white add /root/bot'
    [whitelist_already]='already whitelisted: %s'
    [whitelist_added]='added to whitelist: %s'
    [whitelist_need_del_path]='Specify a path: %s white del /root/bot'
    [whitelist_builtin]='built-in protection, cannot remove: %s'
    [whitelist_removed]='removed from whitelist: %s'
    [whitelist_notfound]='not in whitelist: %s'
    [whitelist_builtin_title]='BUILT-IN PROTECTION'
    [whitelist_user_title]='USER WHITELIST'
    [whitelist_empty]='(empty)'
    [clean_skip]='(whitelist)'
    [clean_removed]='removed: %s'
    [cleanup_system]='System'
    [cleanup_tmp]='temp files: /tmp, /var/tmp'
    [cleanup_containers]='Containers and packages'
    [cleanup_no_docker]='docker is not installed'
    [cleanup_snap]='snap: removing old revisions'
    [cleanup_caches_title]='Project caches & junk'
    [cleanup_caches]='Python/Node caches and __pycache__'
    [cleanup_root_title]='Cleaning /root'
    [cleanup_root_info]='OpenCode settings and data are protected'
    [cleanup_zombies]='zombie processes'
    [cleanup_done]='CLEANUP COMPLETE'
    [cleanup_removed]='removed'
    [cleanup_skipped]='skipped'
    [cleanup_freed]='freed'
    [backup_env_missing]='Missing variables in %s (TG_BOT_TOKEN and TG_CHAT_ID required)'
    [backup_section]='Archive'
    [backup_tar]='creating tar.gz'
    [backup_tar_err]='failed to create archive'
    [backup_archive]='archive: %s'
    [backup_zip]='packing zip'
    [backup_zip_err]='failed to create zip'
    [backup_sending]='sending...'
    [backup_split]='archive > 45 MB — splitting into parts'
    [backup_prep_err]='failed to prepare file for upload'
    [backup_sent_part]='sent: %s'
    [backup_send_err]='upload failed for %s: %s'
    [backup_sent]='backup sent to Telegram'
    [backup_left]='some files left for retry: %s'
    [cron_daily]='daily at 04:00'
    [no_tmux]='tmux is not installed'
    [no_opencode]='opencode not found in PATH'
    [session_exists]='session already exists, attaching'
    [session_fail]='failed to create session (did opencode exit?)'
    [session_created]='session created: %s'
    [pbackup_db]='Database'
    [pbackup_pgdump_warn]='pg_dump failed — archive will not include the database'
    [pbackup_files]='Files'
    [pbackup_pack]='Packing'
    [pbackup_zip]='zip (AES, password)'
    [pbackup_zip_big]='zip: %s — over the 30 MB target'
    [pbackup_zip_ok]='zip: %s (%s MB · target < 30 MB)'
    [pbackup_nosend]='nosend mode — file kept at: %s'
    [pbackup_split]='archive > 45 MB — splitting into parts'
    [hint_select]='↑↓ select'
    [hint_run]='Enter run'
    [hint_quick]='1-9 quick'
    [hint_lang]='L language'
    [hint_exit]='0/q exit'
    [menu_pause_arrow]='Press any key to return to the menu...'
    [menu_pause_text]='Press Enter to return to the menu...'
    [menu_choose_text]='Select action [0-10, L]: '
    [menu_invalid]='invalid choice: %s'
    [menu_confirm_cleanup]='Clean the system (apt, journal, docker, caches)?'
    [menu_registry_empty]='services_registry is empty — add a service to q.sh'
    [menu_pick_service]='ID or all [0 — back]: '
    [menu_service_not_found]='service not found: %s'
    [wl_add]='Add path'
    [wl_del]='Remove path'
    [wl_back]='Back'
    [wl_choose]='Select action: '
    [wl_path]='Path: '
    [hdr_services]='SERVICES'
    [hdr_opencode]='OPENCODE'
    [hdr_maintenance]='MAINTENANCE'
    [hdr_whitelist]='WHITELIST'
    [hdr_settings]='SETTINGS'
    [hdr_exit]='EXIT'
    [help_intro]='Run without arguments for the interactive menu (wide terminal: arrows, narrow: numbers)'
    [help_services_desc]='manage services'
    [help_status_desc]='status and uptime'
    [help_opn_desc]='open the OpenCode tmux session'
    [help_clear_desc]='cleanup (OpenCode settings protected)'
    [help_zip_desc]='essentials: DB + configs + bot -> Telegram (target <30 MB)'
    [help_cron_desc]='auto-backup at 04:00'
    [help_white_desc]='whitelisted paths'
    [help_lang_desc]='interface language (persisted)'
    [lang_current]='Language: %s (%s)'
    [lang_set]='Language: %s (saved)'
)

t() {
    local key="$1" fmt
    shift || true
    if [[ "$Q_LANG" == "en" ]]; then fmt="${MSG_EN[$key]:-$key}"; else fmt="${MSG_RU[$key]:-$key}"; fi
    if (( $# > 0 )); then printf -- "$fmt" "$@"; else printf '%s' "$fmt"; fi
}

set_language() {
    Q_LANG="$1"
    printf '%s\n' "$Q_LANG" > "$LANG_FILE" 2>/dev/null || true
    menu_labels_init
}

toggle_language() {
    if [[ "$Q_LANG" == "en" ]]; then set_language ru; else set_language en; fi
}


# --- ui helpers ------------------------------------------------------------
ui_hr() {
    local width
    width=$(tput cols 2>/dev/null || true)
    [[ -z "$width" || "$width" -le 0 ]] 2>/dev/null && width=${COLUMNS:-56}
    (( width > 72 )) && width=72
    (( width < 24 )) && width=24
    printf '%s\n' "${DARK}$(printf '%*s' "$((width - 2))" '' | tr ' ' '-')${NC}"
}

ui_cols() {
    local c="" sz="" _rows=""
    if sz=$(stty size 2>/dev/null </dev/tty); then
        read -r _rows c <<< "$sz"
    fi
    if [[ ! "$c" =~ ^[0-9]+$ && -t 1 ]]; then c=$(tput cols 2>/dev/null || true); fi
    [[ "$c" =~ ^[0-9]+$ ]] || c=${COLUMNS:-80}
    [[ "$c" =~ ^[0-9]+$ ]] || c=80
    printf '%s' "$c"
}

ui_lines() {
    local l="" sz="" _cols=""
    if sz=$(stty size 2>/dev/null </dev/tty); then
        read -r l _cols <<< "$sz"
    fi
    if [[ ! "$l" =~ ^[0-9]+$ && -t 1 ]]; then l=$(tput lines 2>/dev/null || true); fi
    [[ "$l" =~ ^[0-9]+$ ]] || l=${LINES:-24}
    [[ "$l" =~ ^[0-9]+$ ]] || l=24
    printf '%s' "$l"
}

menu_detect_arrows() {
    local cols lines
    cols=$(ui_cols); lines=$(ui_lines)
    (( cols >= 76 && lines >= 20 ))
}

ui_banner() {
    local title="${1:-Q.SH}"
    local subtitle="${2:-$(t banner_subtitle)}"
    local cols width pad hline
    cols=$(ui_cols)
    width=$((cols - 4))
    (( width > 56 )) && width=56
    (( width < 24 )) && width=24
    (( ${#title} > width - 16 )) && title="${title:0:width-16}"
    if (( ${#subtitle} > width - 2 )); then
        if (( width < 44 )); then
            subtitle="$(t banner_subtitle_short)"
        else
            subtitle="${subtitle:0:width-2}"
        fi
    fi
    printf -v hline '%*s' "$width" ''
    echo
    if [[ "$UI_UNICODE" -eq 1 ]]; then
        hline=${hline// /─}
        printf -v pad '%*s' "$((width - 15 - ${#title}))" ''
        printf '  %s╭%s╮%s
' "$DARK" "$hline" "$NC"
        printf '  %s│%s %s◈%s %s@x1lagent%s %s·%s %s%s%s%s%s│%s
' \
            "$DARK" "$NC" "$HOT" "$NC" "$BOLD$TEXT" "$NC" "$MUTED" "$NC" "$BOLD$TEXT" "$title" "$NC" "$pad" "$DARK" "$NC"
        printf -v pad '%*s' "$((width - 1 - ${#subtitle}))" ''
        printf '  %s│%s %s%s%s%s%s│%s
' \
            "$DARK" "$NC" "$MUTED" "$subtitle" "$NC" "$pad" "$DARK" "$NC"
        printf '  %s╰%s╯%s
' "$DARK" "$hline" "$NC"
    else
        hline=${hline// /-}
        printf -v pad '%*s' "$((width - 15 - ${#title}))" ''
        printf '  %s+%s+%s
' "$DARK" "$hline" "$NC"
        printf '  %s|%s %s*%s %s@x1lagent%s %s.%s %s%s%s%s%s|%s
' \
            "$DARK" "$NC" "$HOT" "$NC" "$BOLD$TEXT" "$NC" "$MUTED" "$NC" "$BOLD$TEXT" "$title" "$NC" "$pad" "$DARK" "$NC"
        printf -v pad '%*s' "$((width - 1 - ${#subtitle}))" ''
        printf '  %s|%s %s%s%s%s%s|%s
' \
            "$DARK" "$NC" "$MUTED" "$subtitle" "$NC" "$pad" "$DARK" "$NC"
        printf '  %s+%s+%s
' "$DARK" "$hline" "$NC"
    fi
    echo
}

ui_section() {
    local title="$1"
    echo
    if [[ "$UI_UNICODE" -eq 1 ]]; then
        printf '  %s▸%s %s\n' "${HOT}" "${NC}" "${BOLD}${TEXT}${title}${NC}"
    else
        printf '  %s>%s %s\n' "${HOT}" "${NC}" "${BOLD}${TEXT}${title}${NC}"
    fi
}

ui_ok()   { printf '  %s %s\n' "${OK}${ICON_OK}${NC}" "$*"; }
ui_warn() { printf '  %s %s\n' "${WARN}${ICON_WARN}${NC}" "$*"; }
ui_err()  { printf '  %s %s\n' "${ERR}${ICON_ERR}${NC}" "$*"; }
ui_info() { printf '  %s %s\n' "${MUTED}${ICON_INFO}${NC}" "$*"; }

spin_run() {
    local label="$1"
    shift
    local frame=0 pid rc start elapsed

    if [[ "$UI_TTY" -ne 1 ]]; then
        "$@" >/dev/null 2>&1
        rc=$?
        if [[ $rc -eq 0 ]]; then
            ui_ok "$label"
        else
            ui_err "$label"
        fi
        return $rc
    fi

    start=$SECONDS
    "$@" >/dev/null 2>&1 &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        elapsed=$((SECONDS - start))
        printf '\r  %s %s %s\033[K' \
            "${PINK}${SPIN_FRAMES[frame]}${NC}" "$label" "${DIM}${elapsed}s${NC}"
        frame=$(( (frame + 1) % ${#SPIN_FRAMES[@]} ))
        sleep 0.09
    done
    wait "$pid"
    rc=$?
    elapsed=$((SECONDS - start))
    if [[ $rc -eq 0 ]]; then
        printf '\r  %s %s %s\033[K\n' "${OK}${ICON_OK}${NC}" "$label" "${DIM}${elapsed}s${NC}"
    else
        printf '\r  %s %s %s\033[K\n' "${ERR}${ICON_ERR}${NC}" "$label" "${DIM}${elapsed}s${NC}"
    fi
    return $rc
}

WHITELIST_FILE="/opt/.whitelist"

services_registry() {
    echo "we|weather|app|/root/bot/weather|python3 main.py|@weatcybot"
}

app_running() { tmux has-session -t "$1" 2>/dev/null; }
app_start() {
    local sname=$1
    local sdir=$2
    local scmd=$3
    tmux new-session -d -s "$sname" "cd '$sdir' && $scmd"
}
app_stop() {
    local sname=$1
    tmux kill-session -t "$sname" 2>/dev/null || true
}

update_line() {
    local line_num=$1
    local text=$2
    echo -ne "\033[${line_num}A\r\033[2K${text}"
    echo -ne "\033[${line_num}B\r"
}

manage_service() {
    local action=$1
    local target_id=$2
    local output_msg=""

    while read -r line; do
        IFS='|' read -r sid sname stype sdir scmd sinfo <<< "$line"
        if [[ "$sid" == "$target_id" || "$sname" == "$target_id" ]]; then
            case $action in
                start)
                    if [[ "$stype" == "app" ]]; then
                        if app_running "$sname"; then
                            output_msg="${WARN}[!]${NC} $sname ${MUTED}already running${NC}"
                        else
                            app_start "$sname" "$sdir" "$scmd"
                            sleep 0.5
                            app_running "$sname" && output_msg="${OK}[+]${NC} $sname ${MUTED}started${NC} ${DARK}($sinfo)${NC}" || output_msg="${ERR}[x]${NC} $sname ${ERR}start failed${NC}"
                        fi
                    else
                        systemctl start "$sname" 2>/dev/null
                        output_msg="${OK}[+]${NC} $sname ${MUTED}started${NC} ${DARK}($sinfo)${NC}"
                    fi
                    ;;
                stop)
                    if [[ "$stype" == "app" ]]; then
                        app_stop "$sname"
                    else
                        systemctl stop "$sname" 2>/dev/null
                    fi
                    output_msg="${ERR}[-]${NC} $sname ${MUTED}stopped${NC}"
                    ;;
                restart)
                    if [[ "$stype" == "app" ]]; then
                        app_stop "$sname"
                        sleep 0.3
                        app_start "$sname" "$sdir" "$scmd"
                        sleep 0.5
                        app_running "$sname" && output_msg="${PINK}[~]${NC} $sname ${MUTED}restarted${NC} ${DARK}($sinfo)${NC}" || output_msg="${ERR}[x]${NC} $sname ${ERR}restart failed${NC}"
                    else
                        systemctl restart "$sname" 2>/dev/null
                        output_msg="${PINK}[~]${NC} $sname ${MUTED}restarted${NC} ${DARK}($sinfo)${NC}"
                    fi
                    ;;
            esac
            echo -e "$output_msg"
            return
        fi
    done < <(services_registry)
}

bulk_action() {
    local action=$1
    local services=()
    while read -r line; do services+=("$line"); done < <(services_registry)
    local total=${#services[@]}
    ui_banner "SERVICES" "action: $action / total: $total"

    if [[ "$action" == "start" ]]; then
        for line in "${services[@]}"; do
            IFS='|' read -r sid sname stype sdir scmd sinfo <<< "$line"
            manage_service "$action" "$sid"
        done
    else
        for line in "${services[@]}"; do
            IFS='|' read -r sid sname stype sdir scmd sinfo <<< "$line"
            echo -e "${TEXT}[wait]${NC} ..."
        done
        local idx=0
        for line in "${services[@]}"; do
            IFS='|' read -r sid sname stype sdir scmd sinfo <<< "$line"
            local offset=$((total - idx))
            local res=$(manage_service "$action" "$sid")
            update_line "$offset" "$res"
            ((idx++))
        done
    fi
}

show_status() {
    ui_banner "SYSTEM STATUS" "live services & processes"
    echo
    while read -r line; do
        IFS='|' read -r sid sname stype sdir scmd sinfo <<< "$line"
        if [[ "$stype" == "app" ]]; then
            if app_running "$sname"; then
                printf '  %s %s  %s  %s\n' \
                    "${OK}${ICON_OK}${NC}" "${BOLD}${TEXT}${sname}${NC}" \
                    "${MUTED}${sinfo}${NC}" "${OK}RUNNING${NC} ${DARK}(tmux)${NC}"
            else
                printf '  %s %s  %s  %s\n' \
                    "${ERR}${ICON_ERR}${NC}" "${BOLD}${TEXT}${sname}${NC}" \
                    "${MUTED}${sinfo}${NC}" "${ERR}OFFLINE${NC}"
            fi
        else
            if systemctl is-active --quiet "$sname"; then
                active=$(systemctl show "$sname" --property=ActiveEnterTimestamp --value | awk '{print $1" "$2}')
                printf '  %s %s  %s  %s %s\n' \
                    "${OK}${ICON_OK}${NC}" "${BOLD}${TEXT}${sname}${NC}" \
                    "${MUTED}${sinfo}${NC}" "${OK}ACTIVE${NC}" "${DARK}${active}${NC}"
            else
                printf '  %s %s  %s  %s\n' \
                    "${ERR}${ICON_ERR}${NC}" "${BOLD}${TEXT}${sname}${NC}" \
                    "${MUTED}${sinfo}${NC}" "${ERR}OFFLINE${NC}"
            fi
        fi
    done < <(services_registry)
    echo
    ui_hr
    printf '  %s %s\n' "${MUTED}tip:${NC}" "${TEXT}$(t tip)${NC}"
    echo
}

# ---------- WHITELIST ----------

whitelist_init() { touch "$WHITELIST_FILE"; }

whitelist_add() {
    local raw="$1"
    if [[ -z "$raw" ]]; then
        ui_err "$(t whitelist_need_path "$0")"
        return 1
    fi
    local p
    p=$(realpath -m "$raw")
    whitelist_init
    if grep -qxF "$p" "$WHITELIST_FILE"; then
        ui_warn "$(t whitelist_already "$p")"
    else
        echo "$p" >> "$WHITELIST_FILE"
        ui_ok "$(t whitelist_added "$p")"
    fi
}

whitelist_del() {
    local raw="$1"
    if [[ -z "$raw" ]]; then
        ui_err "$(t whitelist_need_del_path "$0")"
        return 1
    fi
    local p
    p=$(realpath -m "$raw")
    whitelist_init
    if is_always_whitelisted "$p"; then
        ui_warn "$(t whitelist_builtin "$p")"
        return 1
    fi
    if grep -qxF "$p" "$WHITELIST_FILE"; then
        grep -vxF "$p" "$WHITELIST_FILE" > "${WHITELIST_FILE}.tmp" && mv "${WHITELIST_FILE}.tmp" "$WHITELIST_FILE"
        ui_ok "$(t whitelist_removed "$p")"
    else
        ui_warn "$(t whitelist_notfound "$p")"
    fi
}

whitelist_show() {
    whitelist_init
    ui_banner "WHITELIST" "protected paths & user entries"
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t whitelist_builtin_title)${NC}"
    local p
    for p in "${ALWAYS_WHITELIST_PATHS[@]}"; do
        printf '    %s %s\n' "${OK}+${NC}" "$p"
    done
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t whitelist_user_title)${NC}"
    if [[ ! -s "$WHITELIST_FILE" ]]; then
        printf "    ${MUTED}%s${NC}\n" "$(t whitelist_empty)"
    else
        nl -w2 -s'. ' "$WHITELIST_FILE"
    fi
    echo
}

# Постоянный белый список (системно защищённые имена)
ALWAYS_WHITELIST_NAMES=(
    "q.sh"
    ".bashrc"
    ".profile"
    "key.json"
    ".secrets"
    "bot"
    "remnawave"
    "remnawave-bot"
    "Heroku"
    "pornbot"
    ".ssh"
)

# Критичные пути OpenCode: настройки и данные не должны удаляться.
# Кэш (/root/.cache/opencode) и /tmp/opencode сюда не входят — это мусор.
ALWAYS_WHITELIST_PATHS=(
    "/root/.config/opencode"
    "/root/.local/share/opencode"
    "/root/.local/state/opencode"
    "/root/.opencode"
)

is_always_whitelisted() {
    local target
    target=$(realpath -m "$1")
    local p
    for p in "${ALWAYS_WHITELIST_PATHS[@]}"; do
        [[ "$target" == "$p" || "$target" == "$p"/* ]] && return 0
    done

    local base
    base=$(basename -- "$target")
    local n
    for n in "${ALWAYS_WHITELIST_NAMES[@]}"; do
        [[ "$base" == "$n" ]] && return 0
    done
    return 1
}

# Проверка нахождения пути в белом списке
is_whitelisted() {
    local target
    target=$(realpath -m "$1")
    whitelist_init

    # Защита самого скрипта и файла белого списка
    [[ "$target" == "$WHITELIST_FILE" ]] && return 0
    [[ "$target" == "$(realpath -m "$0")" ]] && return 0

    is_always_whitelisted "$target" && return 0

    local w
    while IFS= read -r w; do
        [[ -z "$w" ]] && continue
        if [[ "$target" == "$w" || "$target" == "$w"/* ]]; then
            return 0
        fi
    done < "$WHITELIST_FILE"
    return 1
}

# Путь является родителем защищённого пути? Тогда его нельзя удалять целиком,
# нужно зайти внутрь и вычистить только лишнее.
is_ancestor_of_protected() {
    local target
    target=$(realpath -m "$1")
    local p
    for p in "${ALWAYS_WHITELIST_PATHS[@]}"; do
        [[ "$p" == "$target"/* ]] && return 0
    done

    whitelist_init
    local w
    while IFS= read -r w; do
        [[ -z "$w" ]] && continue
        [[ "$w" == "$target"/* ]] && return 0
    done < "$WHITELIST_FILE"
    return 1
}

CLEAN_REMOVED=0
CLEAN_SKIPPED=0

clean_dir() {
    local dir="$1"
    local item target

    shopt -s dotglob nullglob
    for item in "$dir"/*; do
        [[ -e "$item" || -L "$item" ]] || continue
        target=$(realpath -m "$item")

        if is_whitelisted "$target"; then
            printf '  %s %s\n' "${TEXT}[skip]${NC}" "${item} ${DARK}$(t clean_skip)${NC}"
            ((CLEAN_SKIPPED++))
            continue
        fi

        if is_ancestor_of_protected "$target"; then
            clean_dir "$item"
            continue
        fi

        rm -rf -- "$item"
        printf '  %s %s\n' "${OK}${ICON_OK}${NC}" "$(t clean_removed "$item")"
        ((CLEAN_REMOVED++))
    done
    shopt -u dotglob nullglob
}

# ---------- CLEAN ----------

clear_system() {
    whitelist_init
    CLEAN_REMOVED=0
    CLEAN_SKIPPED=0
    ui_banner "CLEANUP" "safe system & cache cleanup"

    local disk_before
    disk_before=$(df -m / | awk 'NR==2 {print $3}')

    ui_section "$(t cleanup_system)"
    spin_run "apt autoremove / autoclean / clean" \
        bash -c 'apt-get autoremove --purge -y >/dev/null 2>&1; apt-get autoclean -y >/dev/null 2>&1; apt-get clean >/dev/null 2>&1'

    spin_run "journalctl: 1d / 20M" \
        bash -c 'journalctl --vacuum-time=1d >/dev/null 2>&1; journalctl --vacuum-size=20M >/dev/null 2>&1'

    spin_run "$(t cleanup_tmp)" \
        bash -c 'rm -rf /var/log/*.gz /var/log/*.1 /var/log/*.old /var/log/journal/*/*.journal~ /tmp/* /var/tmp/* 2>/dev/null; find /var/log -type f -name "*.log" -exec truncate -s 0 {} \; 2>/dev/null'

    ui_section "$(t cleanup_containers)"
    if command -v docker >/dev/null 2>&1; then
        spin_run "docker system prune" docker system prune -f
    else
        ui_info "$(t cleanup_no_docker)"
    fi
    if command -v snap >/dev/null 2>&1; then
        spin_run "$(t cleanup_snap)" \
            bash -c 'snap list --all 2>/dev/null | awk "/disabled/{print \$1, \$3}" | while read -r n r; do snap remove "$n" --revision="$r" >/dev/null 2>&1; done'
    fi

    ui_section "$(t cleanup_caches_title)"
    spin_run "$(t cleanup_caches)" \
        bash -c 'find /root/bot -type d -name "__pycache__" -prune -exec rm -rf -- {} + 2>/dev/null; find /root/bot -type d \( -name ".pytest_cache" -o -name ".ruff_cache" \) -prune -exec rm -rf -- {} + 2>/dev/null; rm -rf /root/.npm/_cacache /root/.npm/_logs /root/.cache/pip /root/.cache/uv /root/.cache/yarn /root/.cache/node-gyp /root/.local/share/Trash /root/.thumbnails 2>/dev/null'

    ui_section "$(t cleanup_root_title)"
    ui_info "$(t cleanup_root_info)"
    clean_dir /root

    echo
    spin_run "$(t cleanup_zombies)" \
        bash -c 'ps -A -o stat,ppid | grep -e "^[Zz]" | awk "{print \$2}" | xargs -r kill -9 2>/dev/null || true'

    local disk_after
    disk_after=$(df -m / | awk 'NR==2 {print $3}')
    local freed_disk=$((disk_before - disk_after))
    [[ $freed_disk -lt 0 ]] && freed_disk=0

    echo
    ui_hr
    printf '  %s %s\n' "${OK}${ICON_OK}${NC}" "${BOLD}${TEXT}$(t cleanup_done)${NC}"
    printf "    ${MUTED}$(t cleanup_removed):${NC} ${PINK}%s${NC}   ${MUTED}$(t cleanup_skipped):${NC} ${HOT}%s${NC}   ${MUTED}$(t cleanup_freed):${NC} ${OK}%s MB${NC}\n" \
        "$CLEAN_REMOVED" "$CLEAN_SKIPPED" "$freed_disk"
    ui_hr
}

create_backup() {
    local mode="${1:-send}"
    if [[ "$mode" != "nosend" && ( -z "$TG_BOT_TOKEN" || -z "$TG_CHAT_ID" ) ]]; then
        ui_banner "BACKUP" "essentials archive"
        ui_err "$(t backup_env_missing "$ENV_FILE")"
        return 1
    fi

    ui_banner "BACKUP" "essentials -> Telegram · цель < 30 MB"

    local timestamp
    timestamp=$(date +"%d.%m_%H.%M")
    local backup_dir="/root/backup"
    local staging
    staging=$(mktemp -d /tmp/xila-backup.XXXXXX)
    local tar_path="$backup_dir/backup_$timestamp.tar.gz"
    local zip_path="$backup_dir/backup_$timestamp.zip"
    mkdir -p "$backup_dir"

    # --- 1. База данных -----------------------------------------------------
    ui_section "$(t pbackup_db)"
    local db_dump="$staging/remnawave-db.sql.gz"
    if spin_run "pg_dump remnawave_bot" bash -c \
        'docker exec remnawave_bot_db sh -lc "pg_dump -U \$POSTGRES_USER \$POSTGRES_DB" | gzip -9 > "$1"' _ "$db_dump"; then
        ui_ok "dump: $(du -h "$db_dump" | cut -f1)"
    else
        ui_warn "$(t pbackup_pgdump_warn)"
        rm -f "$db_dump"
    fi

    # --- 2. Только essentials ----------------------------------------------
    ui_section "$(t pbackup_files)"

    local include=()
    include+=("/root"/*.sh)
    [[ -d /root/bot/remnawave-bot ]] && include+=("/root/bot/remnawave-bot")
    for f in /opt/.env \
             /opt/remnawave \
             /opt/rw-backup-restore/config.env \
             /opt/rw-backup-restore/backup-restore.sh \
             /opt/rw-backup-restore/translations \
             /opt/remnawave-cabinet/.env \
             /opt/remnawave-cabinet/docker-compose.yml \
             /opt/remnawave-cabinet/nginx.conf; do
        [[ -e "$f" ]] && include+=("$f")
    done
    [[ -f "$db_dump" ]] && include+=("$db_dump")

    spin_run "tar.gz" tar --warning=no-file-changed \
        --exclude='*/.venv' --exclude='*/.venv/*' \
        --exclude='*/venv' --exclude='*/venv/*' \
        --exclude='*/node_modules' --exclude='*/node_modules/*' \
        --exclude='*/__pycache__' --exclude='*/__pycache__/*' \
        --exclude='*/.git' --exclude='*/.git/*' \
        --exclude='*/.pytest_cache' --exclude='*/.pytest_cache/*' \
        --exclude='*/.ruff_cache' --exclude='*/.ruff_cache/*' \
        --exclude='*/.mypy_cache' --exclude='*/.mypy_cache/*' \
        --exclude='*/.cache' --exclude='*/.cache/*' \
        --exclude='*/.claude' --exclude='*/.claude/*' \
        --exclude='*/vault' --exclude='*/vault/*' \
        --exclude='*/logs' --exclude='*/logs/*' \
        --exclude='*/backups' --exclude='*/backups/*' \
        --exclude='*/data/*.db' --exclude='*/data/*.db-*' \
        --exclude='*/bot.tar.gz' \
        --exclude='*/.env.bak*' --exclude='*.swp' --exclude='*/.env.swp' \
        --exclude='*/node_modules/*' \
        --exclude='*.log' \
        -czf "$tar_path" "${include[@]}"

    if [[ ! -f "$tar_path" ]]; then
        ui_err "$(t backup_tar_err)"
        rm -rf "$staging"
        return 1
    fi
    ui_ok "tar.gz: $(du -h "$tar_path" | cut -f1)"

    # --- 3. Шифрованный zip -------------------------------------------------
    ui_section "$(t pbackup_pack)"
    spin_run "$(t pbackup_zip)" zip -j -P "1808" "$zip_path" "$tar_path"
    rm -f "$tar_path"
    rm -rf "$staging"

    if [[ ! -f "$zip_path" ]]; then
        ui_err "$(t backup_zip_err)"
        return 1
    fi
    local bytes size size_mb
    bytes=$(stat -c%s "$zip_path" 2>/dev/null || echo 0)
    size_mb=$(( (bytes + 1048575) / 1048576 ))
    size=$(du -h "$zip_path" | cut -f1)
    if (( size_mb > 30 )); then
        ui_warn "$(t pbackup_zip_big "$size")"
    else
        ui_ok "$(t pbackup_zip_ok "$size" "$size_mb")"
    fi

    if [[ "$mode" == "nosend" ]]; then
        ui_info "$(t pbackup_nosend "$zip_path")"
        return 0
    fi

    # --- 4. Telegram --------------------------------------------------------
    ui_section "Telegram"
    ui_info "$(t backup_sending)"

    local max_part=$((45 * 1024 * 1024))
    local parts=()
    if (( bytes > max_part )); then
        ui_info "$(t pbackup_split)"
        split -b 45M -d -a 2 "$zip_path" "${zip_path}.part"
        for part in "${zip_path}".part*; do
            [[ -e "$part" ]] && parts+=("$part")
        done
    else
        parts=("$zip_path")
    fi

    local total=${#parts[@]} idx=0 failed=0 part tg_result
    for part in "${parts[@]}"; do
        ((idx++))
        local caption
        caption="<tg-emoji emoji-id=\"5883973610606956186\">🗂</tg-emoji> <b>@x1lagent · backup</b>"
        caption+=$'\n'"<blockquote>▣ <b>Состав:</b> файлы + база данных"
        caption+=$'\n'"◷ <b>Дата:</b> ${timestamp}"
        caption+=$'\n'"≡ <b>Размер:</b> ${size}"
        (( total > 1 )) && caption+=$'\n'"▥ <b>Часть:</b> ${idx}/${total}"
        caption+="</blockquote>"
        local curl_params=(
            -F "document=@$part"
            --form-string "chat_id=$TG_CHAT_ID"
            --form-string "caption=$caption"
            --form-string "parse_mode=HTML"
            --form-string 'reply_markup={"inline_keyboard":[[{"text":"◈ @x1lagent","url":"https://t.me/x1lagent"}]]}'
        )
        [[ -n "$TG_THREAD_ID" ]] && curl_params+=(--form-string "message_thread_id=$TG_THREAD_ID")
        tg_result=$(curl -s "${curl_params[@]}" "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument")
        if ! echo "$tg_result" | grep -q '"ok":true' && [[ -n "$TG_THREAD_ID" ]]; then
            # закрытый/удалённый топик — шлём в общий чат
            local no_thread=()
            for ((i=0; i<${#curl_params[@]}; i++)); do
                [[ "${curl_params[i]}" == "message_thread_id="* ]] && continue
                no_thread+=("${curl_params[i]}")
            done
            tg_result=$(curl -s "${no_thread[@]}" "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendDocument")
        fi
        if echo "$tg_result" | grep -q '"ok":true'; then
            ui_ok "$(t backup_sent_part "$(basename "$part")")"
        else
            ui_err "$(t backup_send_err "$(basename "$part")" "$(echo "$tg_result" | head -c 160)")"
            failed=1
        fi
    done

    if (( failed == 0 )); then
        rm -f "$zip_path" "${zip_path}".part*
        ui_ok "$(t backup_sent)"
    else
        ui_warn "$(t backup_left "$zip_path")"
        return 1
    fi
}

install_cron() {
    local script_path
    script_path=$(realpath "$0")
    local cron_line="0 4 * * * $script_path zip >> /root/backup/cron.log 2>&1"
    (crontab -l 2>/dev/null | grep -v "$script_path zip"; echo "$cron_line") | crontab -
    ui_banner "CRON" "automatic backup"
    ui_ok "$(t cron_daily)"
}

open_opencode() {
    local session="${1:-${OPENCODE_TMUX_SESSION:-opencode}}"
    local dir="${OPENCODE_DIR:-$PWD}"
    local cmd="${OPENCODE_CMD:-opencode}"

    ui_banner "OPENCODE" "tmux session: $session"

    if ! command -v tmux >/dev/null 2>&1; then
        ui_err "$(t no_tmux)"
        return 1
    fi
    if ! command -v "$cmd" >/dev/null 2>&1; then
        ui_err "$(t no_opencode)"
        return 1
    fi

    if tmux has-session -t "$session" 2>/dev/null; then
        ui_info "$(t session_exists)"
    else
        tmux new-session -d -s "$session" -n opencode -c "$dir" "$cmd"
        sleep 0.4
        if ! tmux has-session -t "$session" 2>/dev/null; then
            ui_err "$(t session_fail)"
            return 1
        fi
        ui_ok "$(t session_created "$session")"
    fi

    if [[ -n "${TMUX:-}" ]]; then
        tmux switch-client -t "$session"
    else
        tmux attach-session -t "$session"
    fi
}

menu_labels_init() {
    MENU_ACTIONS=(status start stop restart opencode cleanup backup cron whitelist language exit)
    if [[ "$Q_LANG" == "en" ]]; then
        MENU_LABELS=(
            "Service status"
            "Start service"
            "Stop service"
            "Restart service"
            "Open OpenCode (tmux)"
            "System cleanup"
            "Backup to Telegram"
            "Auto-backup (cron 04:00)"
            "Whitelist"
            "Language: English"
            "Exit"
        )
        MENU_GROUPS=(SERVICES SERVICES SERVICES SERVICES OPENCODE MAINTENANCE MAINTENANCE MAINTENANCE WHITELIST SETTINGS EXIT)
    else
        MENU_LABELS=(
            "Статус сервисов"
            "Запустить сервис"
            "Остановить сервис"
            "Перезапустить сервис"
            "Открыть OpenCode (tmux)"
            "Очистка системы"
            "Бэкап в Telegram"
            "Автобэкап (cron 04:00)"
            "Whitelist"
            "Язык: Русский"
            "Выход"
        )
        MENU_GROUPS=(СЕРВИСЫ СЕРВИСЫ СЕРВИСЫ СЕРВИСЫ OPENCODE ОБСЛУЖИВАНИЕ ОБСЛУЖИВАНИЕ ОБСЛУЖИВАНИЕ WHITELIST НАСТРОЙКИ ВЫХОД)
    fi
}
menu_labels_init

menu_pause() {
    local mode="${1:-text}" _
    echo
    if [[ "$mode" == "arrow" ]]; then
        printf '  %s%s%s' "$MUTED" "$(t menu_pause_arrow)" "$NC"
        IFS= read -rsn1 _ || true
    else
        printf '  %s%s%s' "$MUTED" "$(t menu_pause_text)" "$NC"
        read -r _ || true
    fi
    echo
}

menu_confirm() {
    local prompt="$1" reply
    printf '  %s%s%s [y/N]: ' "$WARN" "$prompt" "$NC"
    read -r reply || return 1
    [[ "$reply" == "y" || "$reply" == "Y" || "$reply" == "д" || "$reply" == "Д" ]]
}

menu_draw_arrow() {
    local cur="$1" i num prev="" grp label bold_pink="${BOLD}${PINK}"
    local total=${#MENU_LABELS[@]}
    ui_banner "Q.SH" "$(t banner_subtitle)"
    for i in "${!MENU_LABELS[@]}"; do
        grp="${MENU_GROUPS[$i]}"
        if [[ "$grp" != "$prev" ]]; then
            [[ -n "$prev" ]] && echo
            if [[ "$UI_UNICODE" -eq 1 ]]; then
                printf '  %s▸ %s%s\n' "$HOT" "$grp" "$NC"
            else
                printf '  %s> %s%s\n' "$HOT" "$grp" "$NC"
            fi
            prev="$grp"
        fi
        num=$((i + 1))
        (( i == total - 1 )) && num=0
        label="${MENU_LABELS[$i]}"
        if (( i == cur )); then
            if [[ "$UI_UNICODE" -eq 1 ]]; then
                printf '    %s❯ %s %s%s\n' "$bold_pink" "$num." "$label" "$NC"
            else
                printf '    %s> %s %s%s\n' "$bold_pink" "$num." "$label" "$NC"
            fi
        else
            printf '    %s%s.%s %s%s%s\n' "$MUTED" "$num" "$NC" "$TEXT" "$label" "$NC"
        fi
    done
    echo
    printf '  %s%s%s  %s%s%s  %s%s%s  %s%s%s  %s%s%s\n' \
        "$HOT" "$(t hint_select)" "$NC" \
        "$HOT" "$(t hint_run)" "$NC" \
        "$HOT" "$(t hint_quick)" "$NC" \
        "$HOT" "$(t hint_lang)" "$NC" \
        "$HOT" "$(t hint_exit)" "$NC"
    echo
}

menu_draw_text() {
    local i num prev="" grp label total=${#MENU_LABELS[@]}
    ui_banner "Q.SH" "$(t banner_subtitle)"
    for i in "${!MENU_LABELS[@]}"; do
        grp="${MENU_GROUPS[$i]}"
        if [[ "$grp" != "$prev" ]]; then
            [[ -n "$prev" ]] && echo
            if [[ "$UI_UNICODE" -eq 1 ]]; then
                printf '  %s▸ %s%s\n' "$HOT" "$grp" "$NC"
            else
                printf '  %s> %s%s\n' "$HOT" "$grp" "$NC"
            fi
            prev="$grp"
        fi
        num=$((i + 1))
        (( i == total - 1 )) && num=0
        label="${MENU_LABELS[$i]}"
        printf '    %s%s.%s %s%s%s\n' "$PINK" "$num" "$NC" "$TEXT" "$label" "$NC"
    done
    echo
}

menu_service_action() {
    local action="$1" target state
    ui_banner "SERVICES" "$action"
    if [[ -z "$(services_registry)" ]]; then
        ui_warn "$(t menu_registry_empty)"
        return 0
    fi
    echo
    while IFS='|' read -r sid sname stype sdir scmd sinfo; do
        if [[ "$stype" == "app" ]]; then
            app_running "$sname" && state="${OK}online${NC}" || state="${ERR}offline${NC}"
        else
            systemctl is-active --quiet "$sname" && state="${OK}active${NC}" || state="${ERR}offline${NC}"
        fi
        printf '  %s%-10s%s %s%-18s%s %s%s%s %s\n' \
            "$PINK" "$sid" "$NC" "$BOLD$TEXT" "$sname" "$NC" "$MUTED" "$sinfo" "$NC" "$state"
    done < <(services_registry)
    echo
    printf '  %s%s%s' "$HOT" "$(t menu_pick_service)" "$NC"
    read -r target || return 0
    case "$target" in
        ''|0) return 0 ;;
        all|ALL) bulk_action "$action" all ;;
        *)
            if ! services_registry | awk -F'|' -v t="$target" '$1==t || $2==t {found=1} END {exit !found}'; then
                ui_err "$(t menu_service_not_found "$target")"
                return 1
            fi
            manage_service "$action" "$target"
            ;;
    esac
}

menu_whitelist() {
    local choice path
    while true; do
        whitelist_show
        echo
        printf '  %s1.%s %s\n' "$HOT" "$NC" "$(t wl_add)"
        printf '  %s2.%s %s\n' "$HOT" "$NC" "$(t wl_del)"
        printf '  %s0.%s %s\n' "$HOT" "$NC" "$(t wl_back)"
        echo
        printf '  %s›%s %s' "$PINK" "$NC" "$(t wl_choose)"
        read -r choice || return 0
        case "$choice" in
            1) printf '  %s' "$(t wl_path)"; read -r path || return 0; whitelist_add "$path" ;;
            2) printf '  %s' "$(t wl_path)"; read -r path || return 0; whitelist_del "$path" ;;
            0|'') return 0 ;;
            *) ui_warn "$(t menu_invalid "$choice")" ;;
        esac
        echo
    done
}

menu_execute() {
    local idx="$1" action="${MENU_ACTIONS[$1]}"
    case "$action" in
        status) show_status ;;
        start|stop|restart) menu_service_action "$action" ;;
        opencode) open_opencode ;;
        cleanup)
            if menu_confirm "$(t menu_confirm_cleanup)"; then
                clear_system
            fi
            ;;
        backup) create_backup ;;
        cron) install_cron ;;
        whitelist) menu_whitelist ;;
        language) toggle_language ;;
        exit) return 0 ;;
    esac
}

menu_loop() {
    local key seq cur=0 choice total mode
    total=${#MENU_LABELS[@]}
    trap 'printf "\033[?25h"' EXIT INT TERM
    while true; do
        total=${#MENU_LABELS[@]}
        if menu_detect_arrows; then mode=arrow; else mode=text; fi
        clear 2>/dev/null || true
        choice=0
        if [[ "$mode" == "arrow" ]]; then
            printf '\033[?25l'
            menu_draw_arrow "$cur"
            IFS= read -rsn1 key || break
            case "$key" in
                '') choice=1 ;;
                $'\e')
                    IFS= read -rsn2 -t 0.1 seq || true
                    case "$seq" in
                        '[A'|'OA') cur=$(( (cur - 1 + total) % total )) ;;
                        '[B'|'OB') cur=$(( (cur + 1) % total )) ;;
                    esac
                    ;;
                k|K) cur=$(( (cur - 1 + total) % total )) ;;
                j|J) cur=$(( (cur + 1) % total )) ;;
                l|L|я|Я) toggle_language; continue ;;
                q|Q) break ;;
                [1-9])
                    if (( key - 1 < total - 2 )); then
                        cur=$((key - 1)); choice=1
                    fi
                    ;;
                0) cur=$((total - 1)); choice=1 ;;
            esac
        else
            printf '\033[?25h'
            menu_draw_text
            printf '  %s›%s %s' "$PINK" "$NC" "$(t menu_choose_text)"
            IFS= read -r key || break
            echo
            case "$key" in
                0|q|Q) break ;;
                l|L|я|Я) toggle_language; continue ;;
                10) cur=$((total - 2)); choice=1 ;;
                [1-9])
                    if (( key - 1 < total - 2 )); then
                        cur=$((key - 1)); choice=1
                    else
                        ui_warn "$(t menu_invalid "$key")"
                        menu_pause text
                    fi
                    ;;
                *) ui_warn "$(t menu_invalid "$key")"; menu_pause text ;;
            esac
        fi
        if (( choice == 1 )); then
            [[ "${MENU_ACTIONS[$cur]}" == "exit" ]] && break
            if [[ "${MENU_ACTIONS[$cur]}" == "language" ]]; then
                toggle_language
                continue
            fi
            clear 2>/dev/null || true
            menu_execute "$cur"
            menu_pause "$mode"
        fi
    done
    printf '\033[?25h'
    trap - EXIT INT TERM
}

show_help() {
    ui_banner "Q.SH" "$(t banner_subtitle)"
    printf '  %s%s%s\n' "$BOLD$TEXT" "$(t help_intro)" "$NC"
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t hdr_services)${NC}"
    printf '    %s  %s\n' "${TEXT}start|stop|restart <id|all>${NC}" "${MUTED}- $(t help_services_desc)${NC}"
    printf '    %s  %s\n' "${TEXT}status | st${NC}" "${MUTED}- $(t help_status_desc)${NC}"
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t hdr_opencode)${NC}"
    printf '    %s  %s\n' "${TEXT}opn [session]${NC}" "${MUTED}- $(t help_opn_desc)${NC}"
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t hdr_maintenance)${NC}"
    printf '    %s  %s\n' "${TEXT}clear${NC}" "${MUTED}- $(t help_clear_desc)${NC}"
    printf '    %s  %s\n' "${TEXT}zip${NC}" "${MUTED}- $(t help_zip_desc)${NC}"
    printf '    %s  %s\n' "${TEXT}cron${NC}" "${MUTED}- $(t help_cron_desc)${NC}"
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t hdr_whitelist)${NC}"
    printf '    %s  %s\n' "${TEXT}white add|del|list <path>${NC}" "${MUTED}- $(t help_white_desc)${NC}"
    echo
    printf '  %s %s\n' "${HOT}>${NC}" "${BOLD}${TEXT}$(t hdr_settings)${NC}"
    printf '    %s  %s\n' "${TEXT}lang [ru|en]${NC}" "${MUTED}- $(t help_lang_desc)${NC}"
    echo
}

case "${1:-}" in
    start|stop|restart)
        if [[ -z "${2:-}" ]]; then echo "Usage: $0 start <id|all>"; else
            [[ "$2" == "all" ]] && bulk_action "$1" all || manage_service "$1" "$2"
        fi
        ;;
    status|st) show_status ;;
    clear)     clear_system ;;
    white)
        case "${2:-}" in
            add)        whitelist_add "${3:-}" ;;
            del|remove) whitelist_del "${3:-}" ;;
            list|"")    whitelist_show ;;
            *) echo "Usage: $0 white [add|del|list] <path>" ;;
        esac
        ;;
    zip)       create_backup "${2:-}" ;;
    cron)      install_cron ;;
    opn|open)  open_opencode "${2:-}" ;;
    lang|language)
        case "${2:-}" in
            ru|RU|en|EN) set_language "${2,,}"; printf '%s\n' "$(t lang_set "$Q_LANG")" ;;
            *) printf '%s\n' "$(t lang_current "$Q_LANG" "$LANG_FILE")" ;;
        esac
        ;;
    help)      show_help ;;
    menu)      menu_loop ;;
    "")
        if [[ -t 0 && -t 1 ]]; then menu_loop; else show_help; fi
        ;;
    *) show_help ;;
esac
