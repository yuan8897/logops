#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n按课程六步演示；会短暂停止本项目web并随后恢复。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $# == 0 )) || { usage >&2; exit 2; }
cd "$ROOT"
load_env "$ROOT/.env"
paused=0
restore() {
    if (( paused )); then
        log '演示被中断，尝试恢复web'
        dc up -d --no-build web
    fi
}
trap restore EXIT
printf '\n[1/6] 仓库、提交和README三条命令\n'
git --no-pager log --oneline -5
find . -maxdepth 2 -type f ! -path './.git/*' ! -path './.state/*' ! -name .env ! -path './data/*' | sort
printf './init.sh\n./deploy.sh\n./check.sh\n'
printf '\n[2/6] 两次初始化，证明.env不变\n'
./init.sh
before=$(sha256sum .env)
./init.sh
[[ "$(sha256sum .env)" == "$before" ]]
printf 'PASS .env hash unchanged\n'
printf '\n[3/6] 分析与指标核对\n'
./analyze.sh --log "$ROOT/$LOG_FILE" --top "$TOP_N" --out out
bash tools/verify-metrics.sh --log "$ROOT/$LOG_FILE" --summary out/summary.csv
cat out/report.md
printf '\nCSV前8行：\n'
sed -n '1,8p' out/summary.csv
printf '\n[4/6] 一键部署，等待healthy\n'
./deploy.sh
dc ps
printf '\n[5/6] 停机、告警、退出码、恢复\n'
paused=1
docker stop "$(web_id)"
if ./check.sh; then die '故障注入后巡检错误地返回0'; else rc=$?; fi
[[ "$rc" == 1 ]] || die "巡检返回异常退出码: $rc"
printf 'PASS fault_check_exit=%s\n' "$rc"
tail -n 3 out/alert.log
dc up -d --no-build web
wait_healthy "$(web_id)"
paused=0
if check_output=$(./check.sh 2>&1); then
    printf '%s\n' "$check_output"
else
    rc=$?
    printf '%s\n' "$check_output"
    if [[ "$rc" == 1 ]] && grep -q 'ALERT 磁盘 ' <<< "$check_output" &&
        ! grep -vE '^\[.*\] ALERT 磁盘 [0-9]+% > 80%$' <<< "$check_output"; then
        log '仅有磁盘告警，继续展示持久化；资源项仍需处理'
    else exit "$rc"; fi
fi
printf '\n[6/6] 挂载与非root身份\n'
docker inspect "$(web_id)" --format '{{json .Mounts}}'
docker inspect "$(dc ps -q db)" --format '{{json .Mounts}}'
dc exec -T web whoami
sha256sum "$ROOT/$LOG_FILE" out/report.md out/summary.csv > .state/demo-persistence.sha256
before_db=$(bash tools/database.sh status)
paused=1
dc restart web db
wait_healthy "$(web_id)"
wait_healthy "$(dc ps -q db)"
paused=0
sha256sum --check .state/demo-persistence.sha256
[[ "$(bash tools/database.sh status)" == "$before_db" ]]
printf 'PASS 日志、报告与数据库重启后保持一致\n'
printf '\nPASS 六步终端演示完成；另需现场浏览器打开网页及录制屏幕视频。\n'
