#!/usr/bin/env bash
set -Eeuo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
usage() { printf '用法: %s [--lines N] [--out FILE] [--help]\n已有文件保持不变，不覆盖实际日志；默认生成 100000 行。\n' "$0"; }
lines=100000; target="$ROOT/data/logs/access.log"
while (( $# )); do
    case "$1" in
        --help) usage; exit 0 ;;
        --lines|--out)
            if (( $# < 2 )) || [[ "$2" == --* ]]; then usage >&2; exit 2; fi
            if [[ "$1" == --lines ]]; then lines=$2; else target=$2; fi
            shift 2 ;;
        *) usage >&2; exit 2 ;;
    esac
done
[[ "$lines" =~ ^[1-9][0-9]{0,6}$ ]] || { usage >&2; exit 2; }
for cmd in awk mktemp flock; do need "$cmd"; done
mkdir -p -- "$(dirname -- "$target")"
exec 9>"${target}.lock"; flock -x 9
if [[ -e "$target" || -L "$target" ]]; then log "$target 已存在，跳过"; exit 0; fi
tmp=$(mktemp "${target}.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
awk -v n="$lines" 'BEGIN {
    split("200 200 200 200 200 301 404 500 502 503", statuses, " ")
    for (i=0; i<n; i++) {
        ip=sprintf("192.0.2.%d",i%200+1)
        url=(i%20==0 ? "/search?q=shell&lang=zh" : sprintf("/page/%d",i%30))
        printf "%s - - [01/Nov/2026:%02d:%02d:%02d +0800] \"GET %s HTTP/1.1\" %d 512 \"-\" \"logops-fixture/1.0\"\n", ip,i%24,i%60,i%60,url,statuses[i%10+1]
    }
}' > "$tmp"
chmod 644 "$tmp"
mv -- "$tmp" "$target"
log "已生成 $lines 行确定性样例日志: $target"
