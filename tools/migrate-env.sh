#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n显式将旧版.env迁移至web+db版本；保留已有密码和端口，更新基础镜像并补充缺失字段。init.sh不会自动改写已有.env。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
[[ -f "$ROOT/.env" && ! -L "$ROOT/.env" ]] || die '请先执行init.sh'
mkdir -p "$ROOT/.state"
chmod 700 "$ROOT/.state"
[[ -f "$ROOT/.state/env-before-v2" ]] || cp -p "$ROOT/.env" "$ROOT/.state/env-before-v2"
temp=$(mktemp "$ROOT/.state/env-upgrade.XXXXXX")
trap 'rm -f -- "$temp"' EXIT
cp "$ROOT/.env.example" "$temp"

declare -A old=() seen=()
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
    [[ "$value" =~ ^[A-Za-z0-9_./:@%+-]+$ ]] || die ".env 字段值无效: $key"
    seen[$key]=1
    old[$key]=$value
done < "$ROOT/.env"

for key in COMPOSE_PROJECT_NAME IMAGE_NAME WEB_BIND WEB_PORT CONTAINER_PORT DB_IMAGE DB_USER DB_NAME DB_PORT DB_PASSWORD BACKUP_DIR RETENTION_DAYS DISK_THRESHOLD MEM_THRESHOLD WAIT_SECONDS TOP_N LOG_FILE; do
    if [[ -n "${old[$key]:-}" ]]; then
        sed -i "s|^${key}=.*|${key}=${old[$key]}|" "$temp"
    fi
done

password=${old[DB_PASSWORD]:-}
if [[ -z "$password" || "$password" == __RANDOM_PASSWORD__ ]]; then
    password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    sed -i "s|^DB_PASSWORD=.*|DB_PASSWORD=$password|" "$temp"
fi
load_env "$temp"
chmod 600 "$temp"
mv -- "$temp" "$ROOT/.env"
log '环境配置已迁移；原配置保存在.state/env-before-v2'
