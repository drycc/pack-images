#!/usr/bin/env bash
# Shared helpers for the e2e smoke harness.

E2E_RED=$'\e[1;31m'
E2E_BLUE=$'\e[1;34m'
E2E_RESET=$'\e[0m'

e2e_log() {
  printf '%s[e2e]%s %s\n' "${E2E_BLUE}" "${E2E_RESET}" "$*"
}

# fail <message> <logfile?>: report and dump the log tail for diagnosis
e2e_fail() {
  local message="$1" logfile="${2:-}"
  printf '%s[e2e FAIL]%s %s\n' "${E2E_RED}" "${E2E_RESET}" "${message}" >&2
  if [ -n "${logfile}" ] && [ -f "${logfile}" ]; then
    echo "--- tail of ${logfile} ---" >&2
    tail -50 "${logfile}" >&2
  fi
  return 1
}
