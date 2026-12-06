#!/usr/bin/env bash
# Developer checks; not part of the five delivery entry points.
set -Eeuo pipefail
usage() { printf '用法: %s [--help]\n执行分析器与样例生成器的本地回归检查。\n' "$0"; }
case "${1:-}" in --help) usage; exit 0 ;; '') ;; *) usage >&2; exit 2 ;; esac
(( $# == 0 )) || { usage >&2; exit 2; }
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
pass=0
ok() { pass=$((pass+1)); printf 'PASS %s\n' "$*"; }
expect_rc() {
    local want=$1 got; shift
    if "$@" >"$work/stdout" 2>"$work/stderr"; then got=0; else got=$?; fi
    [[ "$got" == "$want" ]] || { printf 'FAIL expected=%s actual=%s\n' "$want" "$got"; cat "$work/stderr"; exit 1; }
}
for file in "$ROOT"/*.sh "$ROOT"/lib/*.sh; do bash -n "$file"; done
ok 'all production Bash syntax'
for file in init analyze deploy check generate-log; do expect_rc 0 bash "$ROOT/$file.sh" --help; done
ok 'five entry points --help work before dependency checks'
expect_rc 2 bash "$ROOT/analyze.sh"
expect_rc 2 bash "$ROOT/analyze.sh" --log
expect_rc 2 bash "$ROOT/analyze.sh" --log x --top 0 --out "$work/out"
expect_rc 2 bash "$ROOT/check.sh" --unknown
expect_rc 2 bash "$ROOT/deploy.sh" --unknown
ok 'missing and invalid arguments return 2'
cat > "$work/access.log" <<'LOG'
192.0.2.1 - - [01/Nov/2026:01:00:00 +0800] "GET /a HTTP/1.1" 200 12 "-" "test"
192.0.2.2 - - [01/Nov/2026:01:01:00 +0800] "GET /a HTTP/1.1" 200 12 "-" "test"
192.0.2.1 - - [01/Nov/2026:01:02:00 +0800] "GET /b HTTP/1.1" 404 12 "-" "test"
192.0.2.3 - - [01/Nov/2026:01:03:00 +0800] "GET /a HTTP/1.1" 500 12 "-" "test"
192.0.2.4 - - [01/Nov/2026:01:04:00 +0800] "GET /b HTTP/1.1" 502 12 "-" "test"
192.0.2.4 - - [01/Nov/2026:02:00:00 +0800] "GET /q?a=1&b=<x>|z HTTP/1.1" 503 12 "-" "test"
192.0.2.2 - - [02/Nov/2026:01:00:00 +0800] "GET /late HTTP/1.1" 200 12 "-" "test"
192.0.2.2 - - [02/Nov/2026:01:02:00 +0800] "GET /b HTTP/1.1" 301 12 "-" "test"
LOG
bash "$ROOT/analyze.sh" --log "$work/access.log" --top 2 --out "$work/out"
for expected in '"total","requests",8' '"unique_ip","ips",4' '"total_5xx","errors",3' '"status","200",3' '"hour","2026-11-01T01:00:00+0800",5' '"hour","2026-11-02T01:00:00+0800",2'; do
    grep -Fq "$expected" "$work/out/summary.csv"
done
ok 'total, IP, status, 5xx and separate calendar days are exact'
awk -F, '$1=="\"top_url\"" {print $2}' "$work/out/summary.csv" | tr -d '\r' > "$work/top"
printf '"/a"\n"/b"\n' > "$work/top.expected"
cmp "$work/top" "$work/top.expected"
ok 'TOP ties are deterministic and --top is respected'
grep -Fq '&amp;' "$work/out/report.md"
grep -Fq '&lt;x&gt;&#124;z' "$work/out/report.md"
grep -Fq '&lt;x&gt;|z' "$work/out/index.html"
grep -Fq '数据来源：summary.csv' "$work/out/index.html"
ok 'HTML and Markdown table content is escaped'
cp "$work/out/report.md" "$work/report.before"
printf 'bad line\n' >> "$work/access.log"
expect_rc 1 bash "$ROOT/analyze.sh" --log "$work/access.log" --top 2 --out "$work/out"
cmp "$work/report.before" "$work/out/report.md"
ok 'malformed input fails without overwriting previous report'
: > "$work/empty.log"
bash "$ROOT/analyze.sh" --log "$work/empty.log" --top 10 --out "$work/empty"
grep -Fq '"total","requests",0' "$work/empty/summary.csv"
grep -Fq '"unique_ip","ips",0' "$work/empty/summary.csv"
ok 'empty file gives zero totals'
printf '192.0.2.1 - - [01/Nov/2026:23:59:59 +0800] "GET /last HTTP/1.1" 200 0' > "$work/no-newline.log"
bash "$ROOT/analyze.sh" --log "$work/no-newline.log" --top 1 --out "$work/no-newline"
grep -Fq '"total","requests",1' "$work/no-newline/summary.csv"
ok 'final line without newline is counted'
bash "$ROOT/generate-log.sh" --lines 100000 --out "$work/sample.log"
bash "$ROOT/analyze.sh" --log "$work/sample.log" --top 10 --out "$work/large"
for expected in '"total","requests",100000' '"unique_ip","ips",200' '"total_5xx","errors",30000'; do grep -Fq "$expected" "$work/large/summary.csv"; done
ok '100000-line fixture: 100000 requests, 200 IPs, 30000 5xx'
before=$(sha256sum "$work/sample.log")
bash "$ROOT/generate-log.sh" --lines 10 --out "$work/sample.log"
[[ "$(sha256sum "$work/sample.log")" == "$before" ]]
ok 'generator is idempotent and preserves existing logs'
printf 'PASS groups: %s\n' "$pass"
