#!/usr/bin/env bash
# Shared functions. This file is sourced, not an executable entry point.
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
export LC_ALL=C
log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >&2; }
die() { log "ERROR: $*"; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "缺少依赖: $1"; }
need_docker() {
    need docker
    docker compose version >/dev/null 2>&1 || die '缺少 docker compose v2'
    docker info >/dev/null 2>&1 || die 'Docker daemon 不可用，或当前用户没有访问权限'
}
load_env() {
    local env_path=${1:-"$ROOT/.env"}
    [[ -f "$env_path" && ! -L "$env_path" ]] || die '请先执行 ./init.sh，.env 必须是普通文件'
    local line key value
    local -A seen=()
    # Read data rather than sourcing executable shell code.
    while IFS= read -r line || [[ -n "$line" ]]; do
        line=${line%$'\r'}
        [[ -z "$line" || "$line" == \#* ]] && continue
        [[ "$line" == *=* ]] || die '.env 格式错误，应为 KEY=value'
        key=${line%%=*}; value=${line#*=}
        case "$key" in
            COMPOSE_PROJECT_NAME|BASE_IMAGE|IMAGE_NAME|WEB_BIND|WEB_PORT|CONTAINER_PORT|DB_IMAGE|DB_USER|DB_NAME|DB_PORT|DB_PASSWORD|BACKUP_DIR|RETENTION_DAYS|DISK_THRESHOLD|MEM_THRESHOLD|WAIT_SECONDS|TOP_N|LOG_FILE) ;;
            *) die ".env 存在不支持的字段: $key" ;;
        esac
        [[ -z "${seen[$key]:-}" ]] || die ".env 字段重复: $key"
        [[ "$value" =~ ^[A-Za-z0-9_./:@%+-]+$ ]] || die ".env 字段值无效: $key（不支持空值、引号、空格或命令）"
        seen[$key]=1
        printf -v "$key" '%s' "$value"
        export "${key?}"
    done < "$env_path"
    for key in COMPOSE_PROJECT_NAME BASE_IMAGE IMAGE_NAME WEB_BIND WEB_PORT CONTAINER_PORT DB_IMAGE DB_USER DB_NAME DB_PORT DB_PASSWORD BACKUP_DIR RETENTION_DAYS DISK_THRESHOLD MEM_THRESHOLD WAIT_SECONDS TOP_N LOG_FILE; do
        [[ -n "${seen[$key]:-}" ]] || die ".env 缺少字段: $key"
    done
    [[ "$COMPOSE_PROJECT_NAME" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die '项目名称必须使用小写字母、数字、下划线或连字符'
    [[ "$WEB_BIND" == 0.0.0.0 || "$WEB_BIND" == 127.0.0.1 ]] || die 'WEB_BIND 只支持 0.0.0.0 或 127.0.0.1'
    for key in WEB_PORT CONTAINER_PORT DB_PORT; do
        value=${!key}
        if [[ ! "$value" =~ ^[1-9][0-9]{0,4}$ ]] || (( value < 1024 || value > 65535 )); then
            die "$key 必须在 1024..65535 之间"
        fi
    done
    for key in DISK_THRESHOLD MEM_THRESHOLD; do
        value=${!key}
        [[ "$value" =~ ^(0|[1-9][0-9]?|100)$ ]] || die "$key 必须是 0..100 的整数"
    done
    if [[ ! "$WAIT_SECONDS" =~ ^[1-9][0-9]{0,2}$ ]] || (( WAIT_SECONDS > 600 )); then
        die 'WAIT_SECONDS 必须为 1..600'
    fi
    [[ "$TOP_N" =~ ^[1-9][0-9]{0,4}$ ]] || die 'TOP_N 必须为正整数且不超过 99999'
    [[ "$LOG_FILE" != /* && "$LOG_FILE" != *..* ]] || die 'LOG_FILE 必须是仓库内的相对路径，不能含 ..'
    [[ "$BACKUP_DIR" != /* && "$BACKUP_DIR" != *..* ]] || die 'BACKUP_DIR 必须是仓库内相对路径'
    [[ "$DB_USER" =~ ^[a-z_][a-z0-9_]{0,30}$ && "$DB_NAME" =~ ^[a-z_][a-z0-9_]{0,30}$ ]] || die '数据库名和用户名必须是小写SQL标识符'
    [[ "$RETENTION_DAYS" =~ ^[1-9][0-9]{0,2}$ ]] || die 'RETENTION_DAYS 必须是1..999的整数'
}
grep_allow_empty() {
    local result=0
    grep "$@" || result=$?
    case "$result" in 0|1) return 0 ;; *) return "$result" ;; esac
}
image_size_bytes() {
    local display
    display=$(docker image ls --format '{{.Size}}' "$1") || return 1
    awk -v raw="$display" 'BEGIN {
        gsub(/[[:space:]]/,"",raw)
        if(raw !~ /^[0-9]+([.][0-9]+)?(B|kB|MB|GB|TB)$/) exit 1
        unit=raw; sub(/^[0-9.]+/,"",unit)
        factor["B"]=1; factor["kB"]=1000; factor["MB"]=1000000; factor["GB"]=1000000000; factor["TB"]=1000000000000
        printf "%.0f\n", (raw+0)*factor[unit]
    }'
}
dc() { docker compose --project-directory "$ROOT" --env-file "$ROOT/.env" -p "$COMPOSE_PROJECT_NAME" -f "$ROOT/compose.yml" "$@"; }
container_http() {
    # Variables in the quoted command are expanded by the container shell.
    # shellcheck disable=SC2016
    docker exec "$1" sh -c 'if command -v wget >/dev/null 2>&1; then wget -q -O /dev/null "$1"; else curl -fsS -o /dev/null "$1"; fi' sh "$2"
}
web_id() { dc ps -aq web; }
wait_healthy() {
    local cid=$1 start=$SECONDS state health
    while (( SECONDS - start < WAIT_SECONDS )); do
        state=$(docker inspect -f '{{.State.Status}}' "$cid") || return 1
        health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$cid") || return 1
        [[ "$state" == running && "$health" == healthy ]] && return 0
        [[ "$state" == exited || "$state" == dead || "$health" == unhealthy ]] && return 1
        sleep 2
    done
    log "等待 healthy 超时（${WAIT_SECONDS}s）"
    return 1
}
