#!/usr/bin/env bash
set -Eeuo pipefail
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/lib/common.sh"
# shellcheck source=lib/dashboard.sh
source "$ROOT/lib/dashboard.sh"
# shellcheck source=lib/analysis.sh
source "$ROOT/lib/analysis.sh"
analyze_main "$@"
