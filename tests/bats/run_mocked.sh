#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Ejecutor auxiliar en subproceso para pruebas BATS bajo kcov + set -u.

# shellcheck enable=check-extra-masked-returns
set -Eeuo pipefail
shopt -s inherit_errexit 2>/dev/null || true

REPO_ROOT="$1"
MODE="$2"
shift 2

if [[ "${MODE}" == "raw" ]]; then
  # shellcheck source=../../desechable
  source "${REPO_ROOT}/desechable"
  "$@"
elif [[ "${MODE}" == "raw_path" ]]; then
  new_path="$1"
  shift
  # shellcheck source=../../desechable
  source "${REPO_ROOT}/desechable"
  export PATH="${new_path}"
  if [[ "$1" == "print_sbin_path" ]]; then
    ensure_sbin_in_path
    printf '%s\n' "${PATH}"
  else
    "$@"
  fi
else
  # shellcheck source=helpers.bash
  source "${REPO_ROOT}/tests/bats/helpers.bash"
  source_desechable_for_test
  if [[ "${MODE}" == "env" ]]; then
    while [[ "$#" -gt 0 && "$1" == *=* ]]; do
      key="${1%%=*}"
      val="${1#*=}"
      printf -v "${key}" '%s' "${val}"
      shift
    done
  fi
  "$@"
fi
