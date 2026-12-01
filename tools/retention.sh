#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--archive] [--help]\n按.env保留最近RETENTION_DAYS天的报告与容器日志日归档；不删除原始access.log或当前报告。\n' "$0"; }
archive=0
case "${1:-}" in --help) usage; exit 0 ;; --archive) archive=1; shift ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
load_env "$ROOT/.env"
trap 'log "ERROR: 归档清理失败，第 $LINENO 行"' ERR
today=$(date +%F)
cutoff=$(date -d "$today -$(( RETENTION_DAYS-1 )) days" +%F)
reports="$ROOT/out/history"; logs="$ROOT/data/logs/container"
mkdir -p "$reports" "$logs"
if (( archive )); then
    mkdir -p "$reports/$today" "$logs/$today"
    for file in report.md summary.csv index.html; do cp -- "$ROOT/out/$file" "$reports/$today/$file"; done
    for service in web db; do
        tmp=$(mktemp "$logs/$today/.${service}.XXXXXX")
        if dc logs --no-color --since "${today}T00:00:00" "$service" > "$tmp" 2>&1; then
            mv -- "$tmp" "$logs/$today/$service.log"
        else rm -f -- "$tmp"; die "导出容器日志失败: $service"; fi
    done
fi
for directory in "$reports" "$logs"; do
    while IFS= read -r -d '' candidate; do
        name=${candidate##*/}
        [[ "$name" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || continue
        [[ "$(date -d "$name" +%F 2>/dev/null)" == "$name" ]] || continue
        resolved=$(realpath -- "$candidate")
        [[ "$resolved" == "$directory/$name" && ! -L "$candidate" ]] || die '拒绝清理异常归档路径'
        if [[ "$name" < "$cutoff" ]]; then rm -rf -- "$resolved"; log "已清理过期归档: $resolved"; fi
    done < <(find "$directory" -mindepth 1 -maxdepth 1 -type d -print0)
done
log "归档保留范围: $cutoff 至 $today（${RETENTION_DAYS}天）"
