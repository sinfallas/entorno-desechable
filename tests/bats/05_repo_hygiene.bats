#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
}

@test "Higiene repo: permisos correctos desechable ejecutable, AUTHORS no ejecutable y archivos clave" {
  [ -x "${REPO_ROOT}/desechable" ]
  [ -f "${REPO_ROOT}/src/desechable.sh" ]
  [ -f "${REPO_ROOT}/src/provision_lxc.sh" ]
  [ ! -x "${REPO_ROOT}/AUTHORS" ]
  [ ! -e "${REPO_ROOT}/desechable.env" ]
  [ ! -e "${REPO_ROOT}/changelog" ]
  [ -f "${REPO_ROOT}/desechable.env.example" ]
  [ -f "${REPO_ROOT}/.gitignore" ]
  [ -f "${REPO_ROOT}/CHANGELOG.md" ]
  [ -f "${REPO_ROOT}/TESTING.md" ]
  [ -f "${REPO_ROOT}/SECURITY.md" ]
  grep -Eq '^\*\.env$' "${REPO_ROOT}/.gitignore"
  grep -Eq '^!\*\.env\.example$' "${REPO_ROOT}/.gitignore"
}

@test "Contrato sincronizado: toda variable de desechable.env.example es permitida y documentada en README" {
  # shellcheck source=../../desechable
  source "${REPO_ROOT}/desechable"

  local line key
  local count=0
  while IFS= read -r line; do
    if [[ "${line}" =~ ^([A-Z0-9_]+)= ]]; then
      key="${BASH_REMATCH[1]}"
      count=$((count + 1))
      is_allowed_env_key "${key}"
      grep -Fq "\`${key}\`" "${REPO_ROOT}/README.md"
    fi
  done <"${REPO_ROOT}/desechable.env.example"

  [ "${count}" -ge 30 ]
}
