#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s [--help]\n生成日报、写入数据库、按天归档和七天清理。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $#==0 )) || { usage >&2; exit 2; }
load_env "$ROOT/.env"
"$ROOT/analyze.sh" --log "$ROOT/$LOG_FILE" --top "$TOP_N" --out "$ROOT/out"
"$ROOT/tools/database.sh" import
"$ROOT/tools/retention.sh" --archive
