#!/usr/bin/env bash
# Source-only implementation; use ../deploy.sh as the executable interface.
deploy_main() (
    set -Eeuo pipefail
    usage() { printf '用法: %s [--offline 镜像包路径] [--help]\n初始化、构建、启动、分析和验证；可使用 LogOps-ECS.tar 或配套镜像 tar.gz。\n' "$0"; }
    local archive=''
    case "${1:-}" in
        --help) usage; exit 0 ;;
        --offline)
            [[ $# == 2 && -n "$2" && "$2" != --* ]] || { usage >&2; exit 2; }
            archive=$2 ;;
        *) (( $# == 0 )) || { usage >&2; exit 2; } ;;
    esac
    "$ROOT/init.sh"
    load_env "$ROOT/.env"
    mkdir -p "$ROOT/.state"
    exec 8>"$ROOT/.state/deploy.lock"; flock -x 8
    dc config -q
    local service existing owner
    for service in web db; do
        existing=$(dc ps -aq "$service")
        if [[ -n "$existing" ]]; then
            owner=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$existing")
            [[ "$owner" == "$ROOT" ]] || die "同名 $service 属于其他目录，请切回原目录或使用独立项目名和端口"
        fi
    done
    old_cid=$(web_id)
    old_state=''; old_image=''
    if [[ -n "$old_cid" ]]; then
        [[ -f "$ROOT/.state/good/compose.yml" ]] || die '发现未由 deploy.sh 管理的已有容器，缺少可回滚快照；请先人工核对'
        old_state=$(docker inspect -f '{{.State.Status}}' "$old_cid")
        old_image=$(docker inspect -f '{{.Image}}' "$old_cid")
    fi
    if [[ -n "$archive" ]]; then
        # shellcheck source=lib/offline.sh
        source "$ROOT/lib/offline.sh"
        prepare_offline_images "$archive"
        load_env "$ROOT/.env"
    fi
    if [[ "$BASE_IMAGE" == logops-offline/* ]]; then
        if ! docker buildx version >/dev/null 2>&1; then
            log '未检测到 Buildx，本次尝试经典构建器'
            export DOCKER_BUILDKIT=0
        elif [[ "$(docker context show)" == default ]]; then
            export BUILDX_BUILDER=default
        fi
    fi
    if [[ ! -e "$ROOT/$LOG_FILE" ]]; then "$ROOT/generate-log.sh" --out "$ROOT/$LOG_FILE"; fi
    [[ -f "$ROOT/$LOG_FILE" && -r "$ROOT/$LOG_FILE" ]] || die '日志不存在或不可读'
    docker image inspect "$BASE_IMAGE" >/dev/null 2>&1 || die "Web 基础镜像未缓存。请提前缓存或执行 ./deploy.sh --offline ~/LogOps-ECS.tar"
    docker image inspect "$DB_IMAGE" >/dev/null 2>&1 || die '数据库镜像未缓存。请提前缓存或执行 ./deploy.sh --offline ~/LogOps-ECS.tar'
    work=$(mktemp -d "$ROOT/.state/deploy.XXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    mkdir -p "$work/reports" "$work/candidate/conf"
    for file in report.md summary.csv index.html; do [[ ! -f "$ROOT/out/$file" ]] || cp -p -- "$ROOT/out/$file" "$work/reports/$file"; done
    dc config > "$work/candidate/compose.yml"
    cp -p "$ROOT/.env" "$work/candidate/.env"
    cp -p "$ROOT/conf/nginx.conf" "$ROOT/conf/default.conf.template" "$work/candidate/conf/"
    touched=0
    db_backup=""
    # Invoked by the ERR trap below, including failures from sourced helpers.
    # shellcheck disable=SC2329
    rollback() {
        local status=$1 line=$2 restored=0 cid file
        trap - ERR
        set +e
        log "ERROR: lib/deployment.sh 第 $line 行失败，退出码=$status"
        dc logs --no-color --tail 80 web db >> "$ROOT/out/deploy.log" 2>&1
        if [[ -n "$old_image" ]]; then
            cp -p "$ROOT/.env" "$ROOT/.state/failed.env"
            chmod 600 "$ROOT/.state/failed.env"
            cp -p "$ROOT/conf/default.conf.template" "$ROOT/.state/failed.default.conf.template"
            cp -p "$ROOT/.state/good/.env" "$ROOT/.env"
            cp -p "$ROOT/.state/good/conf/nginx.conf" "$ROOT/.state/good/conf/default.conf.template" "$ROOT/conf/"
            load_env "$ROOT/.env"
            docker image tag "$old_image" "$IMAGE_NAME"
            if (( touched )); then
                printf 'services:\n  web:\n    image: %s-rollback:previous\n' "$COMPOSE_PROJECT_NAME" > "$work/rollback.yml"
                if docker compose --project-directory "$ROOT" --env-file "$ROOT/.env" -p "$COMPOSE_PROJECT_NAME" -f "$ROOT/.state/good/compose.yml" -f "$work/rollback.yml" up -d --no-build --pull never --force-recreate web; then
                    cid=$(web_id)
                    if [[ "$old_state" == running ]]; then wait_healthy "$cid" && restored=1
                    else dc stop web && restored=1; fi
                fi
                if [[ -n "$db_backup" ]]; then "$ROOT/tools/database.sh" recover --file "$db_backup" || restored=0; fi
            else restored=1; fi
            (( restored )) && log '已恢复上次镜像、配置及容器运行状态'
        elif (( touched )); then
            dc down && restored=1
            (( restored )) && log '首次部署失败，已撤下本次容器与网络；保留日志、报告和数据库卷'
        else restored=1; fi
        if (( touched )); then
            for file in report.md summary.csv index.html; do
                if [[ -f "$work/reports/$file" ]]; then cp -p -- "$work/reports/$file" "$ROOT/out/$file"
                else rm -f -- "$ROOT/out/$file"; fi
            done
        fi
        (( restored )) || log 'ERROR: 自动回滚未完成，请根据out/deploy.log人工恢复'
        printf '[%s] 部署失败，退出码=%s，回滚状态=%s\n' "$(date -Is)" "$status" "$restored" >> "$ROOT/out/deploy.log"
        exit "$status"
    }
    trap 'rollback "$?" "$LINENO"' ERR
    if [[ -n "$old_image" ]]; then docker image tag "$old_image" "$COMPOSE_PROJECT_NAME-rollback:previous"; fi
    if [[ -n "$old_image" ]]; then db_backup=$("$ROOT/tools/database.sh" backup); fi
    log '构建镜像（使用本地基础镜像）'
    dc build --pull=false web
    size=$(image_size_bytes "$IMAGE_NAME")
    if (( size >= 100000000 )); then log "ERROR: 镜像显示体积 $size 字节，未达到选做<100MB"; false; fi
    touched=1
    dc up -d --no-build --pull never web
    cid=$(web_id)
    [[ -n "$cid" ]]
    wait_healthy "$cid"
    "$ROOT/analyze.sh" --log "$ROOT/$LOG_FILE" --top "$TOP_N" --out "$ROOT/out"
    "$ROOT/tools/database.sh" import
    "$ROOT/tools/retention.sh" --archive
    # Full report accessibility must succeed in addition to /healthz.
    container_http "$cid" "http://127.0.0.1:$CONTAINER_PORT/index.html"
    container_http "$cid" "http://127.0.0.1:$CONTAINER_PORT/summary.csv"
    # Keep last-success snapshot. GNU mv -T avoids nesting a new good directory.
    if [[ -d "$ROOT/.state/good" ]]; then mv -T "$ROOT/.state/good" "$work/previous-good"; fi
    mv -T "$work/candidate" "$ROOT/.state/good"
    printf '[%s] 部署成功，image=%s，size=%s\n' "$(date -Is)" "$IMAGE_NAME" "$size" >> "$ROOT/out/deploy.log"
    log "部署成功: http://127.0.0.1:$WEB_PORT/"
    log "宿主机浏览器访问: http://<虚拟机IP>:$WEB_PORT/（WEB_BIND=0.0.0.0 时可从宿主访问）"
)
