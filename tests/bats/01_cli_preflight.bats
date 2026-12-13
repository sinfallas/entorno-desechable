#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
}

@test "CLI: --help y -h funcionan sin root y retornan 0" {
  run "${REPO_ROOT}/desechable" --help
  assert_success
  assert_output --partial "Subcomandos:"
  assert_output --partial "--validate"

  run "${REPO_ROOT}/desechable" -h
  assert_success
  assert_output --partial "desechable destroy"

  run "${REPO_ROOT}/desechable" create --help
  assert_success
  assert_output --partial "Uso:"
}

@test "CLI: --version y -V funcionan sin root y muestran 2.0.0" {
  run "${REPO_ROOT}/desechable" --version
  assert_success
  assert_output "desechable 2.0.0"

  run "${REPO_ROOT}/desechable" -V
  assert_success
  assert_output "desechable 2.0.0"

  run "${REPO_ROOT}/desechable" create --version
  assert_success
  assert_output "desechable 2.0.0"
}

@test "CLI: sin argumentos, opcion desconocida o argumento extra fallan con error en stderr" {
  run --separate-stderr "${REPO_ROOT}/desechable"
  assert_failure
  [ -z "${output}" ]
  [[ "${stderr}" == *"[ERROR]"* ]]

  run --separate-stderr "${REPO_ROOT}/desechable" --desconocida archivo.env
  assert_failure
  [[ "${stderr}" == *"desconocida"* ]]

  run --separate-stderr "${REPO_ROOT}/desechable" create
  assert_failure
  [[ "${stderr}" == *"Debe indicar la ruta"* ]]

  run --separate-stderr "${REPO_ROOT}/desechable" create a.env extra.env
  assert_failure
  [[ "${stderr}" == *"Argumento adicional inesperado"* ]]
}

@test "CLI: ejecucion desatendida sin TTY ni TERM y PATH minimo sin /usr/sbin no falla por clear" {
  local env_file="${BATS_TEST_TMPDIR}/headless.env"
  write_valid_env "${env_file}"

  run env -i PATH=/usr/bin:/bin bash "${REPO_ROOT}/desechable" --validate "${env_file}" </dev/null
  assert_success
  assert_output --partial "Configuraci"
}

@test "CLI: ensure_sbin_in_path agrega /usr/sbin y /sbin si faltan en PATH" {
  run "${REPO_ROOT}/tests/bats/run_mocked.sh" "${REPO_ROOT}" raw_path "/usr/bin:/bin" print_sbin_path
  assert_success
  [[ "${output}" == *":/usr/sbin"* ]]
  [[ "${output}" == *":/sbin"* ]]
}

@test "CLI: ejecucion directa sin root es rechazada antes de leer el .env" {
  local env_file="${BATS_TEST_TMPDIR}/nonroot.env"
  write_valid_env "${env_file}"

  run --separate-stderr "${REPO_ROOT}/desechable" create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"privilegios de superusuario"* ]]
}

@test "CLI: check_dependencies reporta binarios Proxmox ausentes en PATH" {
  local empty_bin="${BATS_TEST_TMPDIR}/empty-bin"
  mkdir -p "${empty_bin}"

  run --separate-stderr "${REPO_ROOT}/tests/bats/run_mocked.sh" "${REPO_ROOT}" raw_path "${empty_bin}:/usr/bin:/bin" check_dependencies
  assert_failure
  [[ "${stderr}" == *"Dependencias requeridas ausentes"* ]]
  [[ "${stderr}" == *"pct"* ]]
}

@test "CLI: ruta relativa sin slash nunca busca senuelos en PATH" {
  local decoy_dir="${BATS_TEST_TMPDIR}/decoy-path"
  local work_dir="${BATS_TEST_TMPDIR}/work"
  mkdir -p "${decoy_dir}" "${work_dir}"

  printf 'touch "%s/pwned"\n' "${BATS_TEST_TMPDIR}" >"${decoy_dir}/entorno.env"
  write_valid_env "${work_dir}/entorno.env"

  run bash -c 'cd "$1" && PATH="$2:$PATH" "$3/desechable" --validate entorno.env' _ \
    "${work_dir}" "${decoy_dir}" "${REPO_ROOT}"
  assert_success
  [ ! -e "${BATS_TEST_TMPDIR}/pwned" ]
}
