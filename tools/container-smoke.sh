#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n原生docker build/run/ps/logs/exec演示；使用独立临时镜像与容器，不发布额外宿主端口。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
load_env "$ROOT/.env"
need_docker
name="$COMPOSE_PROJECT_NAME-smoke-$$"
image="$COMPOSE_PROJECT_NAME-smoke:$$"
cid=''
cleanup() {
    [[ -z "$cid" ]] || docker rm -f "$cid" >/dev/null
    docker image rm "$image" >/dev/null 2>&1 || :
}
trap cleanup EXIT
trap 'log "ERROR: 原生Docker验证失败，第 $LINENO 行"' ERR
docker build --pull=false --build-arg BASE_IMAGE="$BASE_IMAGE" --build-arg CONTAINER_PORT="$CONTAINER_PORT" -t "$image" "$ROOT"
size=$(image_size_bytes "$image")
(( size < 100000000 )) || die '选做镜像体积未达到100MB以内'
cid=$(docker run -d --name "$name" -e CONTAINER_PORT="$CONTAINER_PORT" -v "$ROOT/conf:/etc/nginx/templates:ro" -v "$ROOT/out:/usr/share/nginx/html:ro" -v "$ROOT/data/logs:/data/logs:ro" "$image")
wait_healthy "$cid"
docker ps --filter "id=$cid"
docker logs --tail 8 "$cid"
user=$(docker exec "$cid" whoami)
[[ "$user" != root ]] || die '容器仍以root运行'
container_http "$cid" "http://127.0.0.1:$CONTAINER_PORT/summary.csv"
printf 'PASS native_docker user=%s image_bytes=%s\n' "$user" "$size"
