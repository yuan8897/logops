#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s --log FILE --summary CSV [--help]\n独立核对总请求、IP和5xx；只接受已通过analyze格式校验的标准日志。\n' "$0"; }
input=''; summary=''
while (( $# )); do
    case "$1" in
        --help) usage; exit 0 ;;
        --log|--summary)
            if (( $#<2 )) || [[ "$2" == --* || -z "$2" ]]; then usage >&2; exit 2; fi
            if [[ "$1" == --log ]]; then input=$2; else summary=$2; fi
            shift 2 ;;
        *) usage >&2; exit 2 ;;
    esac
done
[[ -n "$input" && -n "$summary" ]] || { usage >&2; exit 2; }
[[ -f "$input" && -r "$input" && -f "$summary" && -r "$summary" ]] || die '输入日志或CSV不可读'
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
trap 'log "ERROR: 独立指标核对失败，第 $LINENO 行"' ERR
# Keep grep exit 1 (no match) distinct from exit 2 (I/O or regex error).
grep_allow_empty -v '^[[:space:]]*$' -- "$input" > "$work/requests"
total=$(grep_allow_empty -c . -- "$work/requests")
ips=$(grep_allow_empty -oE '^[^[:space:]]+' -- "$work/requests" | sort | uniq | awk 'END {print NR}')
awk '{print $9}' "$work/requests" | cut -c1 > "$work/classes"
errors=$(grep_allow_empty -c '^5$' -- "$work/classes")
csv_value() {
    awk -F, -v category="$1" -v key="$2" '$1=="\"" category "\"" && $2=="\"" key "\"" {gsub(/\r/,"",$3);n++;v=$3} END {if(n!=1 || v !~ /^[0-9]+$/) exit 1;print v}' "$summary"
}
[[ "$total" == "$(csv_value total requests)" ]] || die '总请求不一致'
[[ "$ips" == "$(csv_value unique_ip ips)" ]] || die '独立IP不一致'
[[ "$errors" == "$(csv_value total_5xx errors)" ]] || die '5xx不一致'
printf 'PASS total=%s unique_ip=%s 5xx=%s；三项与CSV差值均为0\n' "$total" "$ips" "$errors"
printf '状态码类别（次数、类别）：\n'
sort "$work/classes" | uniq -c | sed 's/^ */  /'
