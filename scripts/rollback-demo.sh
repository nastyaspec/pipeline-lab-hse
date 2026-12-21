#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
new=${1:?Specify new version}
old=${2:?Specify previous version}
[[ "$new" != "$old" ]]
show_version() {
  local json
  json=$(curl -fsS --max-time 4 http://127.0.0.1:8080/)
  echo "$json" >&2
  jq -e --arg v "$1" '.version==$v' <<< "$json" >/dev/null
  echo "$json"
}
show_version "$old" >/dev/null
start=$SECONDS
bash scripts/release.sh promote "$new"
before=$(show_version "$new")
deploy=$((SECONDS-start))
start=$SECONDS
bash scripts/release.sh rollback "$old"
after=$(show_version "$old")
echo "Deploy including staging and promotion: $deploy s"
echo "Before rollback: $before"
echo "After rollback:  $after"
echo "Rollback including checks: $((SECONDS-start)) s"
