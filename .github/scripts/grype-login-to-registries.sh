#!/usr/bin/env bash

if ! (return 0 2>/dev/null); then
  echo This must be sourced, not executed. >&2
  exit 1
fi

declare -A IMAGE_PULL_TOKENS=(
  ["registry-gitlab.teuto.net"]="${TEUTO_PORTAL_WORKER_PULL_TOKEN?}"
  ["ghcr.io"]="${GHCR_PULL_TOKEN}"
)

if command -v grype &>/dev/null; then
  grype db update -q
fi

echo -n '{}' >"$DOCKER_CONFIG/config.json"
for registry in "${!IMAGE_PULL_TOKENS[@]}"; do
  jq --arg username github-cve-scanning --rawfile password <(echo -n "${IMAGE_PULL_TOKENS["$registry"]}") --arg registry "$registry" '. |= . * {auths: {$registry: {username: $username, password: $password}}}' "$DOCKER_CONFIG/config.json" | sponge "$DOCKER_CONFIG/config.json"
done

function retryUnlessDenied() {
  local logDir result
  logDir="$(mktemp -d)"
  for _ in {1..10}; do
    result=0
    bash -c '"$@"' bash "$@" >"$logDir/stdout" 2>"$logDir/stderr" || result=$?
    cat "$logDir/stderr" >&2
    if [[ "$result" == 0 ]] || grep -qE 'UNAUTHORIZED|DENIED|403 Forbidden' "$logDir/stderr"; then
      break
    fi
  done
  cat "$logDir/stdout"
  rm -rf "$logDir"
  return "$result"
}
export -f retryUnlessDenied
