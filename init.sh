#!/usr/bin/env bash
set -Eeuo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
usage() { printf '用法: %s [--help]\n初始化目录、检查依赖、生成 .env；不自动安装软件。\n' "$0"; }
case "${1:-}" in
    --help) usage; exit 0 ;;
    '') ;;
    *) usage >&2; exit 2 ;;
esac
(( $# == 0 )) || { usage >&2; exit 2; }
trap 'log "ERROR: init.sh 第 $LINENO 行失败"' ERR
for cmd in bash awk sed grep sort uniq cut wc od tr chmod mktemp realpath flock timeout df free ss; do need "$cmd"; done
need_docker
mkdir -p "$ROOT/data/logs" "$ROOT/data/backups" "$ROOT/out" "$ROOT/conf" "$ROOT/.state"
chmod 700 "$ROOT/.state"
exec 9>"$ROOT/.state/init.lock"
flock -x 9
if [[ -e "$ROOT/.env" || -L "$ROOT/.env" ]]; then
    log '.env 已存在，跳过'
else
    [[ -f "$ROOT/.env.example" ]] || die '缺少 .env.example'
    password=$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
    tmp=$(mktemp "$ROOT/.state/env.XXXXXX")
    trap 'rm -f -- "${tmp:-}"' EXIT
    sed "s/__RANDOM_PASSWORD__/$password/" "$ROOT/.env.example" > "$tmp"
    chmod 600 "$tmp"
    mv -- "$tmp" "$ROOT/.env"
    log '.env 已生成，随机密码不在终端打印'
fi
load_env "$ROOT/.env"
# nginx only reads these mounts; no chmod 777 or host chown is needed.
chmod 755 "$ROOT/out" "$ROOT/data" "$ROOT/data/logs" "$ROOT/conf"
chmod 644 "$ROOT/conf/nginx.conf" "$ROOT/conf/default.conf.template" "$ROOT/conf/crontab.template"
log '初始化完成'
