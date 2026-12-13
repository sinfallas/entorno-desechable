#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
  setup_mock_proxmox_env
}

@test "Seguridad: check_env_file_security rechaza symlinks, inexistentes y permisos laxos" {
  local real_env="${BATS_TEST_TMPDIR}/real.env"
  local link_env="${BATS_TEST_TMPDIR}/link.env"
  write_valid_env "${real_env}"
  ln -s "${real_env}" "${link_env}"

  run "${REPO_ROOT}/tests/bats/run_mocked.sh" "${REPO_ROOT}" raw get_file_stat "${real_env}"
  assert_success
  [[ "${output}" == *":600" ]]

  run --separate-stderr invoke_mocked_env "ENV_FILE=${link_env}" check_env_file_security 1
  assert_failure
  [[ "${stderr}" == *"enlace"* ]]

  run --separate-stderr invoke_mocked_env "ENV_FILE=${BATS_TEST_TMPDIR}/no-existe.env" check_env_file_security 1
  assert_failure
  [[ "${stderr}" == *"no existe"* ]]

  MOCK_FILE_STAT="0:0:644" run --separate-stderr invoke_mocked_env "ENV_FILE=${real_env}" check_env_file_security 1
  assert_failure
  [[ "${stderr}" == *"Permisos inseguros"* ]]

  MOCK_FILE_STAT="1000:1000:600" run --separate-stderr invoke_mocked_env "ENV_FILE=${real_env}" check_env_file_security 1
  assert_failure
  [[ "${stderr}" == *"Permisos inseguros"* ]]

  MOCK_FILE_STAT="0:0:400" run invoke_mocked_env "ENV_FILE=${real_env}" check_env_file_security 1
  assert_success
}

@test "Seguridad: CLAVE_ROOT y R_TOKEN con caracteres especiales nunca aparecen en argv, stdout ni stderr" {
  local env_file="${BATS_TEST_TMPDIR}/secrets.env"
  local special_token='glrt-$1`id`"a\b!secret'
  local root_pass='SuperClaveNoLeak2026!'
  write_valid_env "${env_file}"
  sed -i -e "s|^CLAVE_ROOT=.*|CLAVE_ROOT=\"${root_pass}\"|" "${env_file}"
  grep -v '^R_TOKEN=' "${env_file}" >"${env_file}.tmp"
  printf "R_TOKEN='%s'\n" "${special_token}" >>"${env_file}.tmp"
  mv "${env_file}.tmp" "${env_file}"

  run --separate-stderr invoke_mocked main create "${env_file}"
  assert_success

  [[ "${output}" != *"${root_pass}"* ]]
  [[ "${stderr}" != *"${root_pass}"* ]]
  [[ "${output}" != *"${special_token}"* ]]
  [[ "${stderr}" != *"${special_token}"* ]]
  ! grep -Fq -- "${root_pass}" "${MOCK_LOG}"
  ! grep -Fq -- "${special_token}" "${MOCK_LOG}"
  ! grep -Fq -- "--password" "${MOCK_LOG}"

  grep -Fq -- "root:${root_pass}" "${MOCK_STDIN_LOG}"
  grep -Fq -- "${special_token}" "${MOCK_STDIN_LOG}"
}

@test "Integridad cache: valida SHA-512 desde TEMPLATE_SHA512 y aplinfo.dat y re-descarga manipulados" {
  local tpl_name="ubuntu-26.04-standard_26.04-1_amd64.tar.zst"
  local tpl_path="${MOCK_TPL_DIR}/${tpl_name}"
  printf '%s' "valid-template-bytes" >"${tpl_path}"
  local good_sha
  good_sha="$(sha512sum "${tpl_path}" | awk '{print $1}')"

  run invoke_mocked_env "TEMPLATE_STORAGE=local" "TEMPLATE_FILE=${tpl_name}" "TEMPLATE_SHA512=${good_sha}" ensure_template
  assert_success
  assert_output --partial "SHA-512 OK"
  ! grep -Fq "pveam download" "${MOCK_LOG}"

  cat >"${MOCK_APL_DIR}/aplinfo.dat" <<EOF
Package: ubuntu-26.04-standard
Location: system/${tpl_name}
sha512sum: ${good_sha}
EOF
  printf '%s' "tampered-payload" >"${tpl_path}"
  : >"${MOCK_LOG}"

  run invoke_mocked_env "TEMPLATE_STORAGE=local" "TEMPLATE_FILE=${tpl_name}" "TEMPLATE_SHA512=" ensure_template
  assert_success
  assert_output --partial "corrupta o manipulada"
  grep -Fq "pveam download local -- ${tpl_name}" "${MOCK_LOG}"

  rm -f "${tpl_path}"
  MOCK_TPL_CONTENT="still-corrupt" run --separate-stderr invoke_mocked_env "TEMPLATE_STORAGE=local" "TEMPLATE_FILE=${tpl_name}" "TEMPLATE_SHA512=" ensure_template
  assert_failure
  [[ "${stderr}" == *"Integridad SHA-512"* ]]

  rm -f "${tpl_path}"
  MOCK_PVEAM_CREATE_FILE=0 run --separate-stderr invoke_mocked_env "TEMPLATE_STORAGE=local" "TEMPLATE_FILE=${tpl_name}" "TEMPLATE_SHA512=" ensure_template
  assert_failure
  [[ "${stderr}" == *"ruta esperada"* ]]

  rm -f "${MOCK_APL_DIR}/aplinfo.dat"
  printf '%s' "valid-template-bytes" >"${tpl_path}"
  run invoke_mocked_env "TEMPLATE_STORAGE=local" "TEMPLATE_FILE=${tpl_name}" "TEMPLATE_SHA512=" ensure_template
  assert_success
  assert_output --partial "Sin digest SHA-512"

  run invoke_mocked_env "APL_INFO_DIR=/tmp/no-existe-apl-dir" "TEMPLATE_SHA512=" resolve_template_sha512
  assert_success
  [ -z "${output}" ]
}
