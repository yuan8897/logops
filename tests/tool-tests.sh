#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
usage() { printf '用法: %s [--help]\n检查工具参数、独立指标核对和CSV看板的特殊字符。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
expect() {
    local wanted=$1 got; shift
    if "$@" > "$work/stdout" 2> "$work/stderr"; then got=0; else got=$?; fi
    [[ "$got" == "$wanted" ]] || { cat "$work/stderr" >&2; printf 'FAIL expected=%s actual=%s\n' "$wanted" "$got" >&2; exit 1; }
}
for tool in "$ROOT"/tools/*.sh; do expect 0 bash "$tool" --help; done
expect 2 bash "$ROOT/deploy.sh" --offline
expect 2 bash "$ROOT/deploy.sh" --offline --unknown
expect 2 bash "$ROOT/tools/timers.sh" unknown
# A damaged archive must fail before invoking Docker or changing any settings.
mkdir -p "$work/.state"
printf 'damaged archive' > "$work/damaged.tar.gz"
expect 1 bash -c '
    source "$1/lib/common.sh"
    source "$1/lib/offline.sh"
    ROOT=$2
    docker() { touch "$ROOT/docker-called"; return 1; }
    prepare_offline_images "$ROOT/damaged.tar.gz"
' bash "$ROOT" "$work"
[[ ! -e "$work/docker-called" && ! -e "$work/.env" ]]
if [[ "$(uname -sm)" == "Linux x86_64" ]]; then grep -q SHA-256 "$work/stderr"; fi
expect 2 bash "$ROOT/tools/database.sh"
expect 2 bash "$ROOT/tools/database.sh" restore --file
expect 2 bash "$ROOT/tools/verify-metrics.sh" --log
expect 2 bash "$ROOT/tools/retention.sh" --unknown
printf '192.0.2.1 - - [01/Nov/2026:01:00:00 +0800] "GET /a,b?x=<script> HTTP/1.1" 200 0\n' > "$work/input.log"
bash "$ROOT/analyze.sh" --log "$work/input.log" --top 1 --out "$work/out"
bash "$ROOT/tools/verify-metrics.sh" --log "$work/input.log" --summary "$work/out/summary.csv"
grep -Fq '/a,b?x=&lt;script&gt;' "$work/out/index.html"
if grep -Fq '<script>' "$work/out/index.html"; then echo 'FAIL unescaped HTML'; exit 1; fi
sed -i 's/"requests",1/"requests",2/' "$work/out/summary.csv"
expect 1 bash "$ROOT/tools/verify-metrics.sh" --log "$work/input.log" --summary "$work/out/summary.csv"
: > "$work/empty.log"
bash "$ROOT/analyze.sh" --log "$work/empty.log" --top 1 --out "$work/empty"
bash "$ROOT/tools/verify-metrics.sh" --log "$work/empty.log" --summary "$work/empty/summary.csv"
printf 'PASS tool arguments, CSV commas, HTML escaping, mismatch detection and empty/no-5xx input\n'
