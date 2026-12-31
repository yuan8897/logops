#!/usr/bin/env bash
# Install only on the Linux host, under the account used to deploy LogOps.
set -Eeuo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/lib/common.sh"
usage() {
    printf '用法: bash tools/timers.sh install|status|demo|logs|remove|--help\n'
    printf 'install 启用三项定时任务，demo 只定时触发一次真实巡检，remove 移除本项目定时器。\n'
}
[[ $# == 1 ]] || { usage >&2; exit 2; }
case "$1" in --help) usage; exit 0;; install|status|demo|logs|remove) ;; *) usage >&2; exit 2;; esac
need systemctl
[[ -d /run/systemd/system ]] || die '请在运行 systemd 的 ECS 宿主机执行，不要在容器内执行'
load_env "$ROOT/.env"
[[ "$ROOT" != *[[:cntrl:]]* && "$ROOT" != *'\'* ]] || die '项目路径不能包含控制字符或反斜杠'
scope=()
dir=/etc/systemd/system
if (( EUID != 0 )); then
    scope=(--user)
    dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
fi
ctl() { systemctl "${scope[@]}" --no-pager "$@"; }
ctl show-environment >/dev/null || die '当前账户无法访问 systemd，请直接用部署账号登录宿主机'
base="logops-${COMPOSE_PROJECT_NAME}"
marker="# managed by LogOps in $ROOT"
timers=("$base-check.timer" "$base-report.timer" "$base-backup.timer")
units=("${timers[@]}" "${timers[@]/%.timer/.service}")
status() {
    ctl list-timers --all "${timers[@]}"
    local t rc=0
    for t in "${timers[@]}"; do
        if ! ctl is-active --quiet "$t" || ! ctl is-enabled --quiet "$t"; then
            log "$t 未启用或未运行"; rc=1
        fi
    done
    return "$rc"
}
case "$1" in
    status) status; exit $? ;;
    logs) exec journalctl "${scope[@]}" --no-pager -n 40 -u "$base-check.service" -u "$base-report.service" -u "$base-backup.service" ;;
    demo)
        need_docker
        need systemd-run
        mkdir -p "$ROOT/.state"
        probe=$(mktemp -d "$ROOT/.state/probe.XXXXXXXX")
        # A transient timer, independent of the three production schedules.
        systemd-run "${scope[@]}" --collect --on-active=10s --timer-property=AccuracySec=1s \
            --working-directory="$ROOT" /bin/bash -c '
                rc=0
                /bin/bash ./check.sh > "$1/check.log" 2>&1 || rc=$?
                printf "%s\n" "$rc" > "$1/result.tmp"
                mv "$1/result.tmp" "$1/result"
            ' bash "$probe"
        log "等待 systemd 在约 10 秒后触发一次巡检，记录位于 $probe"
        for ((i=0; i<60; i++)); do
            if [[ -s "$probe/result" ]]; then
                cat "$probe/check.log"
                rc=$(<"$probe/result")
                log "定时触发完成，check.sh 退出码=$rc"
                exit "$rc"
            fi
            sleep 1
        done
        die '60 秒内没有收到巡检结果，请查 systemd 日志与 Docker 权限' ;;
esac
# Do not replace another checkout's units or follow symlinks.
for unit in "${units[@]}"; do
    target="$dir/$unit"
    if [[ -e "$target" || -L "$target" ]]; then
        [[ -f "$target" && ! -L "$target" && "$(head -n 1 "$target")" == "$marker" ]] ||
            die "拒绝覆盖其他项目文件 $target"
    fi
done
if [[ "$1" == remove ]]; then
    for timer in "${timers[@]}"; do
        if [[ -f "$dir/$timer" ]]; then ctl disable --now "$timer"; fi
    done
    for unit in "${units[@]}"; do rm -f -- "$dir/$unit"; done
    ctl daemon-reload
    log '本项目定时器已移除，容器、卷、备份和原有日志均保留'
    exit 0
fi
need_docker
if command -v crontab >/dev/null && crontab -l 2>/dev/null | grep -Fx '# BEGIN LOGOPS' >/dev/null; then
    die '当前账号已有 LogOps 的 cron 任务。请先核对并停用原任务，避免重复执行。'
fi
[[ -s "$ROOT/out/summary.csv" ]] || die '请先完成 ./deploy.sh'
mkdir -p "$dir" "$ROOT/.state"
work=$(mktemp -d "$ROOT/.state/timers.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
write_pair() {
    local name="$base-$1" calendar=$2 command=$3
    cat > "$work/$name.service" <<EOF
$marker
[Unit]
Description=LogOps $1 for $COMPOSE_PROJECT_NAME
After=docker.service

[Service]
Type=oneshot
WorkingDirectory=${ROOT//%/%%}
ExecStart=$command
EOF
    cat > "$work/$name.timer" <<EOF
$marker
[Unit]
Description=LogOps $1 schedule for $COMPOSE_PROJECT_NAME

[Timer]
OnCalendar=$calendar
AccuracySec=1s
Persistent=true

[Install]
WantedBy=timers.target
EOF
}
write_pair check '*-*-* *:00/5:00' '/bin/bash ./check.sh'
write_pair report '*-*-* 02:00:00' '/usr/bin/flock -n .state/daily.lock /bin/bash ./tools/daily-report.sh'
write_pair backup '*-*-* 02:10:00' '/bin/bash ./tools/database.sh backup'
for unit in "${units[@]}"; do install -m 0644 "$work/$unit" "$dir/$unit"; done
ctl daemon-reload
ctl enable --now "${timers[@]}"
status
if (( EUID != 0 )) && [[ $(loginctl show-user "$EUID" -p Linger --value 2>/dev/null || :) != yes ]]; then
    log "提示：当前为用户定时器，需在退出 SSH 后持续运行时，请管理员核对 loginctl enable-linger $(id -un)"
fi
