#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
}

@test "Parser: no ejecuta codigo arbitrario sin source ni eval y soporta comillas" {
  local env_file="${BATS_TEST_TMPDIR}/rce.env"
  local marker="${BATS_TEST_TMPDIR}/rce_triggered"
  write_valid_env "${env_file}"
  sed -i \
    -e "s|^R_NOMBRE=.*|R_NOMBRE='runner-\$(touch ${marker})'|" \
    -e "s|^R_TAGS=.*|R_TAGS=tag_sin_comillas|" \
    "${env_file}"

  run "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_success
  [ ! -e "${marker}" ]
}

@test "Parser: normaliza terminaciones CRLF con advertencia y valida correctamente" {
  local env_file="${BATS_TEST_TMPDIR}/crlf.env"
  write_valid_env "${env_file}"
  sed -i 's/$/\r/' "${env_file}"

  run "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_success
  assert_output --partial "CRLF"
}

@test "Parser: rechaza sintaxis invalida, claves legadas y claves fuera de lista blanca" {
  local env_file="${BATS_TEST_TMPDIR}/bad.env"

  write_valid_env "${env_file}"
  printf '# comentario valido\n\nLINEA_SIN_IGUAL\n' >>"${env_file}"
  run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_failure
  [[ "${stderr}" == *"Sintaxis"* ]]

  for legacy in 'PLANTILLA="local:vztmpl/x.tar.zst"' 'HOSTNAME="legacy"' 'nombretemplate="x"' 'rtoken="x"'; do
    write_valid_env "${env_file}"
    printf '%s\n' "${legacy}" >>"${env_file}"
    run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
    assert_failure
    [[ "${stderr}" == *"Clave legada"* ]]
  done

  write_valid_env "${env_file}"
  printf 'CLAVE_NO_AUTORIZADA="1"\n' >>"${env_file}"
  run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_failure
  [[ "${stderr}" == *"Clave no permitida"* ]]
}

@test "Validacion: omitir CT_HOSTNAME falla aunque HOSTNAME exista en el entorno de Bash" {
  local env_file="${BATS_TEST_TMPDIR}/nohost.env"
  write_valid_env "${env_file}"
  sed -i '/^CT_HOSTNAME=/d' "${env_file}"

  run --separate-stderr env HOSTNAME="hipervisor-proxmox" "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_failure
  [[ "${stderr}" == *"CT_HOSTNAME"* ]]
}

@test "Validacion: rechaza inyeccion de comas, traversal, prefijo guion y formatos core invalidos" {
  local env_file="${BATS_TEST_TMPDIR}/core.env"

  for patch in \
    's|^VMID=.*|VMID="99"|' \
    's|^TEMPLATE_STORAGE=.*|TEMPLATE_STORAGE="local,evil=1"|' \
    's|^TEMPLATE_FILE=.*|TEMPLATE_FILE="../../etc/passwd.tar.zst"|' \
    's|^TEMPLATE_FILE=.*|TEMPLATE_FILE="-evil.tar.zst"|' \
    's|^TEMPLATE_SHA512=.*|TEMPLATE_SHA512="not-a-sha512"|'; do
    write_valid_env "${env_file}"
    sed -i "${patch}" "${env_file}"
    run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
    assert_failure
  done
}

@test "Validacion: rechaza placeholders, contrasenas debiles o con dos puntos y SSH_PUBLIC_KEYS invalidos" {
  local env_file="${BATS_TEST_TMPDIR}/access.env"
  local bad_key="${BATS_TEST_TMPDIR}/bad.pub"
  local link_key="${BATS_TEST_TMPDIR}/link.pub"
  printf 'esto no es una llave ssh\n' >"${bad_key}"
  ln -s "${bad_key}" "${link_key}"

  for patch in \
    's|^CLAVE_ROOT=.*|CLAVE_ROOT=""|' \
    's|^CLAVE_ROOT=.*|CLAVE_ROOT="Reemplace_Con_Contrasena_Segura"|' \
    's|^CLAVE_ROOT=.*|CLAVE_ROOT="123456789"|' \
    's|^CLAVE_ROOT=.*|CLAVE_ROOT="corta123"|' \
    's|^CLAVE_ROOT=.*|CLAVE_ROOT="clave:con:dos:puntos123"|' \
    "s|^SSH_PUBLIC_KEYS=.*|SSH_PUBLIC_KEYS=\"${bad_key}\"|" \
    "s|^SSH_PUBLIC_KEYS=.*|SSH_PUBLIC_KEYS=\"${link_key}\"|"; do
    write_valid_env "${env_file}"
    sed -i "${patch}" "${env_file}"
    run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
    assert_failure
  done
}

@test "Validacion: rechaza parametros de red, recursos y runner invalidos" {
  local env_file="${BATS_TEST_TMPDIR}/netres.env"

  for patch in \
    's|^NET_BRIDGE=.*|NET_BRIDGE="vmbr0,firewall=0"|' \
    's|^NET_VLAN=.*|NET_VLAN="4095"|' \
    's|^NET_FIREWALL=.*|NET_FIREWALL="2"|' \
    's|^NET_RATE=.*|NET_RATE="abc"|' \
    's|^DIRECCION_IP=.*|DIRECCION_IP="192.168.1.999/24"|' \
    's|^DIRECCION_IP=.*|DIRECCION_IP="192.168.1.10"|' \
    's|^PUERTA_ENLACE=.*|PUERTA_ENLACE="invalida"|' \
    's|^SERVIDOR_DNS=.*|SERVIDOR_DNS="invalido"|' \
    's|^FW_ALLOW_OUT=.*|FW_ALLOW_OUT="10.0.0.1,evil"|' \
    's|^MEMORIA_RAM=.*|MEMORIA_RAM="128"|' \
    's|^MEMORIA_SWAP=.*|MEMORIA_SWAP="-1"|' \
    's|^CORES=.*|CORES="0"|' \
    's|^DISCO=.*|DISCO="2"|' \
    's|^DONDE=.*|DONDE="local-lvm,size=99"|' \
    's|^MOUNT_OPTIONS=.*|MOUNT_OPTIONS="noatime,evil=1"|' \
    's|^CPU_LIMIT=.*|CPU_LIMIT="uno"|' \
    's|^PIDS_MAX=.*|PIDS_MAX="32"|' \
    's|^FEATURES_NESTING=.*|FEATURES_NESTING="yes"|' \
    's|^START_TIMEOUT=.*|START_TIMEOUT="2"|' \
    's|^R_NOMBRE=.*|R_NOMBRE=""|' \
    's|^R_URL=.*|R_URL="http://inseguro.example.com"|' \
    's|^R_TOKEN=.*|R_TOKEN="proyectotoken"|' \
    's|^PPA_GPG_FINGERPRINT=.*|PPA_GPG_FINGERPRINT="1234"|' \
    's|^PRECICD_VERSION=.*|PRECICD_VERSION="1.0;rm -rf /"|' \
    's|^APT_FAST_VERSION=.*|APT_FAST_VERSION="1.0 bad"|'; do
    write_valid_env "${env_file}"
    sed -i "${patch}" "${env_file}"
    run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
    assert_failure
  done
}

@test "Validacion: acepta dhcp con SSH_PUBLIC_KEYS, VMID auto, FW_ALLOW_OUT y versiones pinneadas" {
  local env_file="${BATS_TEST_TMPDIR}/dhcp.env"
  local ssh_key="${BATS_TEST_TMPDIR}/id_ed25519.pub"
  write_valid_env "${env_file}"
  write_valid_ssh_key "${ssh_key}"

  sed -i \
    -e 's|^VMID=.*|VMID="auto"|' \
    -e "s|^SSH_PUBLIC_KEYS=.*|SSH_PUBLIC_KEYS=\"${ssh_key}\"|" \
    -e 's|^CLAVE_ROOT=.*|CLAVE_ROOT=""|' \
    -e 's|^DIRECCION_IP=.*|DIRECCION_IP="dhcp"|' \
    -e 's|^PUERTA_ENLACE=.*|PUERTA_ENLACE=""|' \
    -e 's|^SERVIDOR_DNS=.*|SERVIDOR_DNS=""|' \
    -e 's|^NET_VLAN=.*|NET_VLAN="50"|' \
    -e 's|^NET_RATE=.*|NET_RATE="20.5"|' \
    -e 's|^FW_ALLOW_OUT=.*|FW_ALLOW_OUT="10.20.0.10 10.20.1.0/24"|' \
    -e 's|^CPU_LIMIT=.*|CPU_LIMIT="1.5"|' \
    -e 's|^PPA_GPG_FINGERPRINT=.*|PPA_GPG_FINGERPRINT="0123456789ABCDEF0123456789ABCDEF01234567"|' \
    -e 's|^PRECICD_VERSION=.*|PRECICD_VERSION="1.2.3-1ubuntu1"|' \
    -e 's|^APT_FAST_VERSION=.*|APT_FAST_VERSION="1.9.10-1"|' \
    "${env_file}"

  run "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_success

  sed -i 's|^SERVIDOR_DNS=.*|SERVIDOR_DNS="no-ip"|' "${env_file}"
  run --separate-stderr "${REPO_ROOT}/desechable" --validate "${env_file}"
  assert_failure
  [[ "${stderr}" == *"SERVIDOR_DNS"* ]]
}
