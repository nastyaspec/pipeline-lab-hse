#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-}
export IMAGE_TAG=${2:-}
[[ "$IMAGE_TAG" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$mode" =~ ^(promote|deploy|rollback)$ ]] || {
  echo "Usage: bash scripts/release.sh promote|deploy|rollback X.Y.Z" >&2
  exit 2
}
export PATH="$HOME/.local/bin:$PATH"
rt() { jf rt "$@" --server-id=pipeline-lab; }
compose() { docker compose -p pipeline-deploy -f docker-compose.deploy.yml "$@"; }
stage=docker-staging-local
release=docker-release-local
source_image=localhost:8081/docker/nastyaspec/pipeline-lab-hse:$IMAGE_TAG
staged=localhost:8081/$stage/pipeline-lab:$IMAGE_TAG
target=localhost:8081/$release/pipeline-lab:$IMAGE_TAG
[[ "$(compose config --images)" == "$target" ]]
if [[ "$mode" == promote ]]; then
  repos=$(rt curl -sS --fail-with-body /api/repositories) || {
    echo "$repos" >&2
    exit 1
  }
  jq -e 'type=="array"' <<< "$repos" >/dev/null
  missing=0
  for key in "$stage" "$release"; do
    if jq -e --arg k "$key" 'any(.[]; .key==$k and ((.type // .rclass // "")|ascii_downcase)=="local" and ((.packageType // "")|ascii_downcase)=="docker")' <<< "$repos" >/dev/null; then
      echo "$key OK (Local Docker)"
    else
      echo "Проверь в JFrog UI репозиторий Local Docker с ключом $key" >&2
      missing=1
    fi
  done
  [[ "$missing" == 0 ]] || exit 1
  if ! docker pull --platform linux/amd64 "$source_image"; then
    sleep 3
    if ! docker pull --platform linux/amd64 "$source_image"; then
      # A new version tag may still be cached as missing by Artifactory.
      origin="ghcr.io/nastyaspec/pipeline-lab-hse:$IMAGE_TAG"
      docker pull --platform linux/amd64 "$origin"
      commit=$(git rev-parse --verify "v$IMAGE_TAG^{commit}")
      source_image="${source_image%:*}:sha-${commit:0:7}"
      docker pull --platform linux/amd64 "$source_image"
      [[ "$(docker image inspect -f '{{.Id}}' "$source_image")" == "$(docker image inspect -f '{{.Id}}' "$origin")" ]] || {
        echo "Cached commit image differs from GHCR release" >&2
        exit 1
      }
    fi
  fi
  docker tag "$source_image" "$staged"
  docker push "$staged"
  docker pull --platform linux/amd64 "$staged"
  docker run --rm --platform linux/amd64 -e EXPECTED="$IMAGE_TAG" "$staged" python -c '
from app import app
import os
c = app.test_client()
h, r = c.get("/health"), c.get("/")
print("staging", h.json, r.json)
assert h.status_code == r.status_code == 200 and h.json["status"] == "ok" and r.json["version"] == os.environ["EXPECTED"]'
  existing=$(rt s "$release/pipeline-lab/$IMAGE_TAG/*")
  if jq -e 'type=="array" and length==0' <<< "$existing" >/dev/null; then
    echo "jf rt docker-promote pipeline-lab $stage $release --source-tag=$IMAGE_TAG --copy=true"
    rt docker-promote pipeline-lab "$stage" "$release" --source-tag="$IMAGE_TAG" --target-tag="$IMAGE_TAG" --copy=true
  else
    echo "Release already exists, skipping promotion"
  fi
  rt s "$release/pipeline-lab/$IMAGE_TAG/*" | jq -er '.[].path'
  docker pull --platform linux/amd64 "$target"
  [[ "$(docker image inspect -f '{{.Id}}' "$staged")" == "$(docker image inspect -f '{{.Id}}' "$target")" ]] || {
    echo "Release image differs from staging" >&2
    exit 1
  }
fi
compose up -d --no-build --pull missing
health=$(curl -fsS --retry 10 --retry-all-errors --retry-delay 1 --max-time 3 http://127.0.0.1:8080/health)
echo "$health"
echo "$health" | jq -e '.status=="ok"'
response=$(curl -fsS --max-time 3 http://127.0.0.1:8080/)
echo "$response"
echo "$response" | jq -e --arg v "$IMAGE_TAG" '.version==$v'
compose ps
echo "$mode $IMAGE_TAG OK ($SECONDS s)"
