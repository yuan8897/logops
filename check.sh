#!/usr/bin/env bash
set -Eeuo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
usage() { printf '用法: %s [--help]\n读取 .env，巡检磁盘、内存、容器、健康状态和 HTTP；异常追加 out/alert.log 并返回 1。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $# == 0 )) || { usage >&2; exit 2; }
for cmd in awk df free timeout; do need "$cmd"; done
mkdir -p "$ROOT/out"
rc=0
alert() {
    printf '[%s] ALERT %s\n' "$(date -Is)" "$*" | tee -a "$ROOT/out/alert.log" >&2
    rc=1
}
trap 'printf "[%s] ALERT check.sh 第 %s 行执行异常\n" "$(date -Is)" "$LINENO" | tee -a "$ROOT/out/alert.log" >&2' ERR
load_env "$ROOT/.env"
disk=$(df -P "$ROOT" | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
# Linux available includes reclaimable caches; avoid treating cache as exhausted RAM.
memory_data=$(free -b | awk -v threshold="$MEM_THRESHOLD" '/^Mem:/ {if(NF<7 || $2==0) exit 1; printf "%.2f %d",100*($2-$7)/$2,(100*($2-$7)>threshold*$2)}')
read -r memory memory_exceeded <<< "$memory_data"
[[ "$disk" =~ ^[0-9]+$ && "$memory" =~ ^[0-9]+\.[0-9][0-9]$ && "$memory_exceeded" =~ ^[01]$ ]] || die '无法解析磁盘或内存用量'
if (( disk > DISK_THRESHOLD )); then alert "磁盘 ${disk}% > ${DISK_THRESHOLD}%"; fi
if (( memory_exceeded )); then alert "内存超过 ${MEM_THRESHOLD}%（显示值 ${memory}%，按原始字节比较）"; fi
if ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
    alert 'Docker 或 Compose 不可用，无法检查容器'
else
    for service in web db; do
    if cid=$(dc ps -aq "$service") && [[ -n "$cid" ]]; then
        if state=$(docker inspect -f '{{.State.Status}}' "$cid") && health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$cid"); then
            [[ "$state" == running ]] || alert "$service 非 running: $state"
            [[ "$health" == healthy ]] || alert "$service 非 healthy: $health"
        else
            alert "读取 $service 容器状态失败"
        fi
    else
        alert "$service 容器不存在或无法查询"
    fi
    done
fi
# Bash TCP + timeout: no dependency on host curl; verify HTTP 200 as well as TCP.
# The single quotes deliberately defer $1 and $status to the inner Bash.
# shellcheck disable=SC2016
if ! timeout 5 bash -e -c '
    exec 3<>"/dev/tcp/127.0.0.1/$1"
    printf "GET /healthz HTTP/1.0\r\nHost: localhost\r\n\r\n" >&3
    IFS= read -r status <&3
    [[ "$status" == HTTP/*\ 200\ * ]]
' bash "$WEB_PORT"; then
    alert "宿主机端口 ${WEB_PORT} 未返回 HTTP 200"
fi
(( rc != 0 )) || log "巡检通过: 磁盘=${disk}%，内存=${memory}%，容器与 HTTP 正常"
exit "$rc"
