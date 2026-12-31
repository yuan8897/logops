#!/usr/bin/env bash
# Sourced by deploy.sh under the project deployment lock.
prepare_offline_images() (
    set -Eeuo pipefail
    local archive=$1 work backup
    local web=logops-offline/nginx:caf4e1e-amd64
    local db=logops-offline/postgres:f2f9872-amd64
    local digest=f1303916ad7a7555991cda2746a9d3493bd50154bcbe76eb08632bd353b1f781
    [[ "$(uname -sm)" == 'Linux x86_64' ]] || die '本离线包只适用于 Linux x86_64'
    [[ -f "$archive" && -r "$archive" ]] || die "无法读取镜像包：$archive"
    work=$(mktemp -d "$ROOT/.state/offline.XXXXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    # Extract only the image archive. Never execute code from the uploaded tar.
    if [[ "$archive" == *.tar ]]; then
        tar -xOf "$archive" LogOps-ECS/logops-images-linux-amd64.tar.gz > "$work/images.tar.gz"
        archive="$work/images.tar.gz"
    fi
    [[ "$(sha256sum < "$archive" | cut -d' ' -f1)" == "$digest" ]] ||
        die '离线镜像包 SHA-256 不匹配，未导入，请检查传输或版本'
    # Docker stores may report either the config ID or the manifest ID.
    verify_image() {
        local expected identity
        identity=$(docker image inspect -f '{{.Os}}/{{.Architecture}} {{.Id}}' "$1")
        [[ "$identity" == 'linux/amd64 sha256:'* ]] || die "$1 架构不匹配"
        expected=${identity#* }
        awk -v section="$2" -v id="$expected" '
            $1 == "\"" section "\":" { active=1 }
            /}/ { active=0 }
            active && ($1=="\"config_digest\":" || $1=="\"amd64_manifest\":") {
                gsub(/[",]/,"",$2); if ($2==id) found=1
            }
            END { exit !found }
        ' "$ROOT/conf/images.lock.json" || die "$1 与镜像锁记录不一致"
    }
    # Refuse to overwrite unrelated images that use the same offline names.
    if docker image inspect "$web" >/dev/null 2>&1; then verify_image "$web" nginx; fi
    if docker image inspect "$db" >/dev/null 2>&1; then verify_image "$db" postgres; fi
    docker load -i "$archive"
    verify_image "$web" nginx
    verify_image "$db" postgres
    if [[ "$BASE_IMAGE" != "$web" || "$DB_IMAGE" != "$db" ]]; then
        sed -e "s|^BASE_IMAGE=.*|BASE_IMAGE=$web|" -e "s|^DB_IMAGE=.*|DB_IMAGE=$db|" \
            "$ROOT/.env" > "$work/env"
        chmod 600 "$work/env"
        load_env "$work/env"
        [[ "$BASE_IMAGE" == "$web" && "$DB_IMAGE" == "$db" ]] || die '未能更新镜像配置'
        dc config -q
        backup=$(mktemp "$ROOT/.state/env-before-offline.XXXXXXXX")
        cat "$ROOT/.env" > "$backup"
        mv -- "$work/env" "$ROOT/.env"
        log "仅切换 BASE_IMAGE 和 DB_IMAGE，原配置备份在 $backup"
    fi
    log '离线镜像校验通过'
)
