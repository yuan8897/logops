#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--verify-minutely] [--help]\n幂等安装本用户的巡检与日报cron，保留其他任务；验证选项额外添加临时每分钟实测。\n' "$0"; }
verify=0
case "${1:-}" in --help) usage; exit 0 ;; --verify-minutely) verify=1; shift ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $# == 0 )) || { usage >&2; exit 2; }
need crontab
load_env "$ROOT/.env"
[[ "$ROOT" != *%* && "$ROOT" != *$'\n'* ]] || die 'cron路径不能包含百分号或换行'
mkdir -p "$ROOT/.state" "$ROOT/out"
work=$(mktemp -d "$ROOT/.state/cron.XXXXXX")
trap 'rm -rf -- "$work"' EXIT
if crontab -l > "$work/old" 2> "$work/error"; then
    :
elif grep -q 'no crontab for' "$work/error"; then
    : > "$work/old"
else
    cat "$work/error" >&2
    die '读取crontab失败'
fi
[[ -f "$ROOT/.state/crontab.before" ]] || cp "$work/old" "$ROOT/.state/crontab.before"
sed '/^# BEGIN LOGOPS$/,/^# END LOGOPS$/d' "$work/old" > "$work/new"
printf -v check '%q' "$ROOT/check.sh"
printf -v daily '%q' "$ROOT/tools/daily-report.sh"
printf -v database '%q' "$ROOT/tools/database.sh"
printf -v out '%q' "$ROOT/out"
printf -v lock '%q' "$ROOT/.state/daily.lock"
prefix='/usr/bin/env PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C'
{
    printf '\n# BEGIN LOGOPS\n'
    printf '*/5 * * * * %s /bin/bash %s >> %s/check-cron.log 2>&1\n' "$prefix" "$check" "$out"
    printf '0 2 * * * %s /usr/bin/flock -n %s /bin/bash %s >> %s/report-cron.log 2>&1\n' "$prefix" "$lock" "$daily" "$out"
    printf '10 2 * * * %s /bin/bash %s backup >> %s/backup-cron.log 2>&1\n' "$prefix" "$database" "$out"
    if (( verify )); then
        # Run both probes even if the check reports a genuine resource alarm.
        # The done marker proves daily-report completed; inspect check output too.
        printf '* * * * * %s /bin/bash %s >> %s/cron-probe.log 2>&1; %s /bin/bash %s >> %s/cron-probe.log 2>&1 && /bin/date -Is >> %s/cron-probe.done\n' "$prefix" "$check" "$out" "$prefix" "$daily" "$out" "$out"
    fi
    printf '# END LOGOPS\n'
} >> "$work/new"
crontab "$work/new"
crontab -l
log 'cron已安装：每5分钟巡检、每日02:00报告；临时验证完成后不带参数重装'
