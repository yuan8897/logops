#!/usr/bin/env bash
set -Eeuo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
# shellcheck source=../lib/common.sh
source "$ROOT/lib/common.sh"
usage() { printf '用法: %s import|status|backup|verify\n       %s restore --file FILE --target NEW_DB\n       %s recover --file PROJECT_BACKUP\n       %s --help\nbackup整库备份；verify在临时库核对后清理；restore不覆盖生产库；recover供部署回滚使用，会恢复当前项目库。\n' "$0" "$0" "$0" "$0"; }
if [[ "${1:-}" == --help ]]; then usage; exit 0; fi
action=${1:-}; (( $# )) && shift
case "$action" in import|status|backup|verify|restore|recover) ;; *) usage >&2; exit 2 ;; esac
file=''; target=''
while (( $# )); do
    case "$1" in
        --file|--target)
            if (( $#<2 )) || [[ "$2" == --* || -z "$2" ]]; then usage >&2; exit 2; fi
            if [[ "$1" == --file ]]; then file=$2; else target=$2; fi
            shift 2 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if [[ "$action" == recover ]]; then
    [[ -n "$file" && -z "$target" ]] || { usage >&2; exit 2; }
elif [[ "$action" == restore ]]; then
    [[ -n "$file" && "$target" =~ ^[a-z_][a-z0-9_]{0,50}$ ]] || { usage >&2; exit 2; }
elif [[ -n "$file" || -n "$target" ]]; then usage >&2; exit 2; fi
load_env "$ROOT/.env"
need_docker
trap 'log "ERROR: 数据库操作 $action 失败，第 $LINENO 行"' ERR
dbcmd() {
    # Password is expanded inside the container, not printed or passed in a URL.
    # shellcheck disable=SC2016
    dc exec -T db sh -c 'export PGPASSWORD="$POSTGRES_PASSWORD"; exec "$@"' sh "$@"
}
psql_db() { local db=$1; shift; dbcmd psql -X -v ON_ERROR_STOP=1 -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" -d "$db" "$@"; }
fingerprint() {
    psql_db "$1" -Atc "SELECT count(*)::text || ':' || md5(coalesce(string_agg(category || E'\\t' || metric_key || E'\\t' || metric_value::text,E'\\n' ORDER BY category,metric_key),'')) FROM metric_summary;"
}
backup() {
    local name temp
    mkdir -p "$ROOT/$BACKUP_DIR"
    chmod 700 "$ROOT/$BACKUP_DIR"
    name="$ROOT/$BACKUP_DIR/logops-$(date +%Y%m%dT%H%M%S)-$$.dump"
    temp=$(mktemp "$ROOT/$BACKUP_DIR/.dump.XXXXXX")
    if dbcmd pg_dump -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" -Fc > "$temp"; then
        chmod 600 "$temp"; mv -- "$temp" "$name"
    else rm -f -- "$temp"; return 1; fi
    printf '%s\n' "$name"
}
restore() {
    local archive=$1 destination=$2
    [[ -f "$archive" && -r "$archive" ]] || die '备份文件不可读'
    [[ "$destination" != "$DB_NAME" && "$destination" != postgres && "$destination" != template* ]] || die '禁止覆盖生产库或系统库'
    dbcmd createdb -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" --template=template0 "$destination"
    if ! dbcmd pg_restore -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" --no-owner --exit-on-error -d "$destination" < "$archive"; then
        dbcmd dropdb -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" "$destination"
        return 1
    fi
}
case "$action" in
    import)
        [[ -s "$ROOT/out/summary.csv" ]] || die '请先生成summary.csv'
        {
            printf 'BEGIN;\nCREATE TABLE IF NOT EXISTS metric_summary(category text NOT NULL,metric_key text NOT NULL,metric_value bigint NOT NULL CHECK(metric_value>=0),PRIMARY KEY(category,metric_key));\nCREATE TEMP TABLE staged(category text,metric_key text,metric_value bigint);\nCOPY staged FROM STDIN WITH (FORMAT csv, HEADER true);\n'
            # COPY data uses one newline style; the on-disk Excel CSV keeps CRLF.
            sed 's/\r$//' "$ROOT/out/summary.csv"
            printf '\\.\nTRUNCATE metric_summary;\nINSERT INTO metric_summary SELECT * FROM staged;\nCOMMIT;\n'
        } | psql_db "$DB_NAME" -q
        log "数据库指标已更新: $(fingerprint "$DB_NAME")" ;;
    backup) backup ;;
    status) fingerprint "$DB_NAME" ;;
    recover)
        [[ -f "$file" && ! -L "$file" ]] || die '回滚备份文件不可读'
        resolved=$(realpath -- "$file")
        case "$resolved" in "$ROOT/$BACKUP_DIR"/logops-*.dump) ;; *) die '只接受本项目备份目录内的dump文件' ;; esac
        dbcmd pg_restore -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" --clean --if-exists --no-owner --single-transaction --exit-on-error -d "$DB_NAME" < "$resolved"
        log '已从部署前全库备份恢复当前项目数据库' ;;
    restore) restore "$file" "$target"; log "已恢复至新库: $target" ;;
    verify)
        before=$(fingerprint "$DB_NAME")
        archive=$(backup)
        target="logops_restore_$(date +%s)_$$"
        restore "$archive" "$target"
        after=$(fingerprint "$target")
        dbcmd dropdb -h 127.0.0.1 -p "$DB_PORT" -U "$DB_USER" "$target"
        [[ "$before" == "$after" ]] || die '恢复前后指标行数或摘要不同'
        printf 'PASS backup_restore source=%s restored=%s file=%s\n' "$before" "$after" "$archive"
        ;;
esac
