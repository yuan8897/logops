#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n只读查看df/free/ps/ss/systemctl、容器、日志和挂载。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
load_env "$ROOT/.env"
trap 'log "ERROR: 系统检查命令失败，第 $LINENO 行"' ERR
printf '\n磁盘：\n'; df -h "$ROOT"
printf '\n内存：\n'; free -h
printf '\nNginx进程：\n'; ps -ef | grep_allow_empty '[n]ginx'
printf '\n发布端口：\n'; ss -ltn "sport = :$WEB_PORT"
printf '\n系统服务：\n'; systemctl is-active docker cron
printf '\nDocker容器：\n'; docker ps --filter "label=com.docker.compose.project=$COMPOSE_PROJECT_NAME"
printf '\n运行日志：\n'; dc logs --no-color --tail 8 web db
printf '\n实际挂载：\n'; docker inspect "$(web_id)" --format '{{json .Mounts}}'
