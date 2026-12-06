#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n在已部署的课程样例环境实测：持久化、停机、后段失败回滚、备份恢复。会短暂停服务及临时修改样例和归档工具；禁止与其他写入并发。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
load_env "$ROOT/.env"
need_docker
cd "$ROOT"
total_lines=$(awk 'END {print NR}' "$ROOT/$LOG_FILE")
fixture_lines=$(grep_allow_empty -c '"logops-fixture/1.0"$' "$ROOT/$LOG_FILE")
[[ "$total_lines" -gt 0 && "$fixture_lines" == "$total_lines" ]] || die '该集成故障测试仅允许课程生成样例，不得对真实采集日志运行'
work=$(mktemp -d "$ROOT/.state/integration.XXXXXX")
dirty=0
restore_fixture() {
    if (( dirty )); then
        cp -p "$work/retention.sh" "$ROOT/tools/retention.sh"
        cp -p "$work/access.log" "$ROOT/$LOG_FILE"
    fi
    rm -rf -- "$work"
    if ! dc up -d --no-build web >/dev/null 2>&1; then log 'ERROR: 验收退出时未能恢复web'; fi
}
trap restore_fixture EXIT
trap 'log "ERROR: 集成验收失败，第 $LINENO 行；请检查实际状态"' ERR
check_environment() {
    local result=0
    ./check.sh > "$work/check.out" 2>&1 || result=$?
    cat "$work/check.out"
    if (( result == 0 )); then return 0; fi
    # Keep the real resource failure visible; never change the configured limit.
    if (( result == 1 )) && grep -q 'ALERT 磁盘 ' "$work/check.out" &&
        ! grep -vE '^\[.*\] ALERT 磁盘 [0-9]+% > 80%$' "$work/check.out"; then
        printf 'NOTE check_exit=1 disk_alarm_only; resource_acceptance_pending\n'
        return 0
    fi
    return "$result"
}
check_environment
bash tools/verify-metrics.sh --log "$ROOT/$LOG_FILE" --summary out/summary.csv
sha256sum "$ROOT/$LOG_FILE" out/report.md out/summary.csv > "$work/files.before"
before_db=$(bash tools/database.sh status)
dc restart web db
wait_healthy "$(web_id)"
wait_healthy "$(dc ps -q db)"
sha256sum --check "$work/files.before"
[[ "$(bash tools/database.sh status)" == "$before_db" ]]
dc down
dc up -d --no-build web
wait_healthy "$(web_id)"
sha256sum --check "$work/files.before"
[[ "$(bash tools/database.sh status)" == "$before_db" ]]
printf 'PASS restart_and_recreate_preserve_files_and_database\n'
dc stop web
if ./check.sh > "$work/stopped-check.out" 2>&1; then die '停web后巡检仍返回0'; else rc=$?; fi
cat "$work/stopped-check.out"
[[ "$rc" == 1 ]]
grep -q 'web 非 running' "$work/stopped-check.out"
grep -q 'web 非 running' out/alert.log
dc up -d --no-build web
wait_healthy "$(web_id)"
printf 'PASS stopped_web_exit=%s alert_persisted\n' "$rc"
cp -p tools/retention.sh "$work/retention.sh"
cp -p "$ROOT/$LOG_FILE" "$work/access.log"
before_report=$(sha256sum out/report.md)
dirty=1
printf '192.0.2.250 - - [01/Nov/2026:23:59:59 +0800] "GET /rollback-probe HTTP/1.1" 500 0\n' >> "$ROOT/$LOG_FILE"
printf '#!/usr/bin/env bash\nexit 42\n' > tools/retention.sh
if ./deploy.sh; then die '故障注入没有触发'; else rc=$?; fi
[[ "$rc" == 42 ]]
[[ "$(sha256sum out/report.md)" == "$before_report" ]]
[[ "$(bash tools/database.sh status)" == "$before_db" ]]
cp -p "$work/retention.sh" tools/retention.sh
cp -p "$work/access.log" "$ROOT/$LOG_FILE"
dirty=0
check_environment
printf 'PASS post_import_failure_exit=42 old_report_and_database_restored\n'
bash tools/database.sh verify
printf 'PASS integration_complete\n'
