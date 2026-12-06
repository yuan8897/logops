#!/usr/bin/env bash
# Source-only implementation; use ../analyze.sh as the executable interface.
analyze_main() (
    set -Eeuo pipefail
    usage() { printf '用法: %s --log FILE --top N --out DIR\n       %s --help\n支持标准 Nginx combined/common 格式的未压缩日志；按原日志日期、小时和时区分组。\n' "$0" "$0"; }
    input=''; top=''; out=''
    while (( $# )); do
        case "$1" in
            --help) usage; exit 0 ;;
            --log|--top|--out)
                if (( $# < 2 )) || [[ "$2" == --* || -z "$2" ]]; then usage >&2; exit 2; fi
                case "$1" in --log) input=$2 ;; --top) top=$2 ;; --out) out=$2 ;; esac
                shift 2 ;;
            *) usage >&2; exit 2 ;;
        esac
    done
    [[ -n "$input" && -n "$out" && "$top" =~ ^[1-9][0-9]{0,4}$ ]] || { usage >&2; exit 2; }
    for cmd in awk sort sed mktemp flock realpath; do need "$cmd"; done
    [[ -f "$input" && -r "$input" ]] || die "日志不可读: $input"
    [[ "$input" != *.gz ]] || die '本实现只接受明文日志；请先 gzip -dc input.gz > input.log'
    input=$(realpath -- "$input")
    mkdir -p -- "$out"
    out=$(realpath -- "$out")
    case "$input" in "$out/report.md"|"$out/summary.csv"|"$out/index.html") die '输入日志不能与输出文件同名' ;; esac
    exec 9>"$out/.analyze.lock"
    flock -x 9
    tmp=$(mktemp -d "$out/.analyze.XXXXXX")
    trap 'rm -rf -- "$tmp"' EXIT
    trap 'log "ERROR: analyze.sh 第 $LINENO 行失败，保留原报告"' ERR
    # Snapshot input first so a concurrently appended log cannot change the denominator.
    cp -- "$input" "$tmp/input.log"
    awk -v dest="$tmp" '
    function bad() { invalid++; if(invalid<=5) printf "无效日志，第 %d 行\n",NR > "/dev/stderr" }
    BEGIN {
        split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", months," ")
        for(i=1;i<=12;i++) month[months[i]]=sprintf("%02d",i)
    }
    {
        # Avoid interval expressions: Ubuntu 22.04 defaults to mawk 1.3.4.
        if (split($0,q,"\"") < 3 || q[1] !~ /^[^[:space:]]+ [^[:space:]]+ [^[:space:]]+ \[[0-9][0-9]\/[A-Za-z][A-Za-z][A-Za-z]\/[0-9][0-9][0-9][0-9]:[0-9][0-9]:[0-9][0-9]:[0-9][0-9] [+-][0-9][0-9][0-9][0-9]\] $/) { bad(); next }
        if (split(q[2],r," ") != 3 || r[1] !~ /^[A-Z]+$/ || r[3] !~ /^HTTP\/[0-9.]+$/) { bad(); next }
        suffix=q[3]; sub(/^[[:space:]]+/,"",suffix); split(suffix,s," ")
        if (s[1] !~ /^[1-5][0-9][0-9]$/ || s[2] !~ /^([0-9]+|-)$/) { bad(); next }
        split(q[1],p," "); timestamp=p[4]; sub(/^\[/,"",timestamp)
        split(timestamp,d,/[/ :]/); zone=p[5]; sub(/\]$/,"",zone)
        if (!(d[2] in month) || d[1]+0<1 || d[1]+0>31 || d[4]+0>23 || d[5]+0>59 || d[6]+0>59) { bad(); next }
        hour=d[3] "-" month[d[2]] "-" d[1] "T" d[4] ":00:00" zone
        total++; ips[p[1]]=1; urls[r[2]]++; codes[s[1]]++; hours[hour]++
        if(s[1] ~ /^5/) { errors++; detail[s[1] " " r[2]]++ }
    }
    END {
        if(invalid) { printf "拒绝生成报告: %d 行日志格式错误\n",invalid > "/dev/stderr"; exit 1 }
        for(ip in ips) distinct++
        printf "%d\t%d\t%d\n",total,distinct,errors > (dest "/totals")
        for(url in urls) printf "%d\t%s\n",urls[url],url > (dest "/urls")
        for(code in codes) printf "%s\t%d\n",code,codes[code] > (dest "/codes")
        for(k in detail) printf "%d\t%s\n",detail[k],k > (dest "/errors")
        for(h in hours) printf "%s\t%d\n",h,hours[h] > (dest "/hours")
    }' "$tmp/input.log"
    for file in urls codes errors hours; do [[ -f "$tmp/$file" ]] || : > "$tmp/$file"; done
    sort -t $'\t' -k1,1nr -k2,2 "$tmp/urls" | awk -v n="$top" 'NR<=n' > "$tmp/top"
    sort -t $'\t' -k1,1nr -k2,2 "$tmp/errors" > "$tmp/errors.sorted"
    sort -t $'\t' -k1,1 "$tmp/codes" > "$tmp/codes.sorted"
    sort -t $'\t' -k1,1 "$tmp/hours" > "$tmp/hours.sorted"
    IFS=$'\t' read -r total unique errors < "$tmp/totals"
    html_escape() { printf '%s' "$1" | sed 's/\&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g; s/"/\&quot;/g; s/|/\&#124;/g'; }
    csv_row() {
        local category=$1 key=$2 count=$3
        key=${key//\"/\"\"}
        # Prefix formula-like strings with an apostrophe for spreadsheet safety.
        case "$key" in [=+@-]*) key="'$key" ;; esac
        printf '"%s","%s",%s\r\n' "$category" "$key" "$count"
    }
    {
        printf '# 日志分析报告\n\n生成时间：%s\n\n' "$(date -Is)"
        printf '口径：标准 Nginx 请求日志；完整 URL 含查询串；每行算一次请求；小时保留日期和原时区；TOP 同数按 URL 升序。\n\n'
        printf '## 1. 总请求数\n\n%s\n\n## 2. 独立 IP 数\n\n%s\n\n' "$total" "$unique"
        printf '## 3. TOP %s URL\n\n| URL | 请求数 |\n|---|---:|\n' "$top"
        while IFS=$'\t' read -r count key; do printf '| <code>%s</code> | %s |\n' "$(html_escape "$key")" "$count"; done < "$tmp/top"
        printf '\n## 4. 状态码分布\n\n| 状态码 | 请求数 |\n|---|---:|\n'
        while IFS=$'\t' read -r key count; do printf '| %s | %s |\n' "$key" "$count"; done < "$tmp/codes.sorted"
        printf '\n## 5. 5xx 明细\n\n5xx 总数：%s\n\n| 状态码与 URL | 请求数 |\n|---|---:|\n' "$errors"
        while IFS=$'\t' read -r count key; do printf '| <code>%s</code> | %s |\n' "$(html_escape "$key")" "$count"; done < "$tmp/errors.sorted"
        printf '\n## 6. 按小时请求趋势\n\n| 日期、小时与时区 | 请求数 |\n|---|---:|\n'
        while IFS=$'\t' read -r key count; do printf '| %s | %s |\n' "$key" "$count"; done < "$tmp/hours.sorted"
        printf '\n仅输出出现过请求的小时；空文件各总数为 0，明细为空。\n'
    } > "$tmp/report.md"
    {
        # UTF-8 BOM + CRLF + quoted cells allow Excel to identify the encoding.
        printf '\357\273\277category,key,count\r\n'
        csv_row total requests "$total"; csv_row unique_ip ips "$unique"; csv_row total_5xx errors "$errors"
        while IFS=$'\t' read -r count key; do csv_row top_url "$key" "$count"; done < "$tmp/top"
        while IFS=$'\t' read -r key count; do csv_row status "$key" "$count"; done < "$tmp/codes.sorted"
        while IFS=$'\t' read -r count key; do csv_row error_5xx "$key" "$count"; done < "$tmp/errors.sorted"
        while IFS=$'\t' read -r key count; do csv_row hour "$key" "$count"; done < "$tmp/hours.sorted"
    } > "$tmp/summary.csv"
    render_dashboard "$tmp/summary.csv" "$tmp/index.html"
    chmod 644 "$tmp/report.md" "$tmp/summary.csv" "$tmp/index.html"
    for file in report.md summary.csv index.html; do mv -f -- "$tmp/$file" "$out/$file"; done
    log "分析完成: 请求=$total，独立IP=$unique，5xx=$errors，输出=$out"
)
