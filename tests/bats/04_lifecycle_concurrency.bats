#!/usr/bin/env bats
# SPDX-License-Identifier: GPL-2.0-or-later

setup() {
  load 'helpers.bash'
  init_bats_env
  setup_mock_proxmox_env
}

@test "Storage y rootfs: valida rootdir/activo, advierte local y omite lazytime en ZFS" {
  MOCK_PVESM_STATUS_OUT="Name Type Status" run --separate-stderr invoke_mocked_env "DONDE=local-lvm" check_storage_backend
  assert_failure
  [[ "${stderr}" == *"rootdir"* ]]

  MOCK_STORAGE_STATE="inactive" run --separate-stderr invoke_mocked_env "DONDE=local-lvm" check_storage_backend
  assert_failure
  [[ "${stderr}" == *"activo"* ]]

  MOCK_STORAGE_TYPE="dir" run invoke_mocked_env "DONDE=local" check_storage_backend
  assert_success
  assert_output --partial "arriesga llenar"

  run invoke_mocked_env "DONDE=local-zfs" "DISCO=50" "DETECTED_STORAGE_TYPE=zfspool" "MOUNT_OPTIONS=" build_rootfs_arg
  assert_success
  assert_output "local-zfs:50,mountoptions=noatime"

  run --separate-stderr invoke_mocked_env "DONDE=local-zfs" "DISCO=50" "DETECTED_STORAGE_TYPE=zfspool" "MOUNT_OPTIONS=noatime;lazytime" build_rootfs_arg
  assert_failure
  [[ "${stderr}" == *"incompatible con storage ZFS"* ]]

  run invoke_mocked_env "DONDE=local-lvm" "DISCO=50" "DETECTED_STORAGE_TYPE=lvmthin" "MOUNT_OPTIONS=" build_rootfs_arg
  assert_success
  assert_output "local-lvm:50,mountoptions=noatime;lazytime"
}

@test "Ciclo de vida create: VMID auto, dhcp, firewall 1, FW_ALLOW_OUT, pids.max, SSH keys y degraded" {
  local env_file="${BATS_TEST_TMPDIR}/auto.env"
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
    -e 's|^NET_VLAN=.*|NET_VLAN="42"|' \
    -e 's|^NET_RATE=.*|NET_RATE="50"|' \
    -e 's|^FW_ALLOW_OUT=.*|FW_ALLOW_OUT="10.99.0.5"|' \
    -e 's|^CPU_LIMIT=.*|CPU_LIMIT="1.5"|' \
    "${env_file}"

  MOCK_NEXTID="207" MOCK_SYSTEMD_STATE="degraded" run invoke_mocked main create "${env_file}"
  assert_success
  assert_output --partial "systemd=degraded"
  assert_output --partial "Proceso Finalizado."

  [ "$(stat -c '%a' "${MOCK_LOCK_DIR}")" = "700" ]
  grep -Fq "pct create 207" "${MOCK_LOG}"
  grep -Fq "tag=42,ip=dhcp,firewall=1,rate=50" "${MOCK_LOG}"
  ! grep -Fq "gw=" "${MOCK_LOG}"
  grep -Fq -- "--ssh-public-keys ${ssh_key}" "${MOCK_LOG}"
  grep -Fq -- "--cpulimit 1.5" "${MOCK_LOG}"
  grep -Fq "lxc.cgroup2.pids.max: 512" "${MOCK_PVE_ETC}/lxc/207.conf"

  [ -f "${MOCK_PVE_ETC}/firewall/207.fw" ]
  grep -Fq "policy_out: DROP" "${MOCK_PVE_ETC}/firewall/207.fw"
  grep -Fq "OUT ACCEPT -p tcp -dport 443 -dest 10.99.0.5" "${MOCK_PVE_ETC}/firewall/207.fw"
  grep -Fq "OUT DROP -dest 192.168.0.0/16" "${MOCK_PVE_ETC}/firewall/207.fw"
}

@test "Concurrencia y colisiones: detecta VMID ocupado en cluster, IP estatica duplicada y nextid invalido" {
  local env_file="${BATS_TEST_TMPDIR}/collide.env"
  write_valid_env "${env_file}"

  printf 'name: prod-vm\n' >"${MOCK_PVE_ETC}/nodes/pve1/qemu-server/200.conf"
  run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"ya existe en el cl"* ]]
  ! grep -Fq "pct destroy" "${MOCK_LOG}"
  rm -f "${MOCK_PVE_ETC}/nodes/pve1/qemu-server/200.conf"

  MOCK_CLUSTER_RESOURCES='[{"vmid":200,"type":"lxc"}]' run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"/cluster/resources"* ]]
  ! grep -Fq "pct destroy" "${MOCK_LOG}"

  printf 'net0: name=eth0,bridge=vmbr1,ip=192.168.50.99/24,gw=192.168.50.1\n' >"${MOCK_PVE_ETC}/nodes/pve1/lxc/201.conf"
  run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"IP est"* ]]
  rm -f "${MOCK_PVE_ETC}/nodes/pve1/lxc/201.conf"

  sed -i 's|^VMID=.*|VMID="auto"|' "${env_file}"
  MOCK_NEXTID="bad-id" run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"VMID"* ]]
}

@test "Resiliencia y rollback: timeouts, fallo post-registro con unregister, parcial en create, senal y keep-on-error" {
  local env_file="${BATS_TEST_TMPDIR}/rollback.env"
  write_valid_env "${env_file}"

  : >"${MOCK_LOG}"
  MOCK_PCT_STATUS_MODE="stopped" run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"Timeout (5s) esperando estado running"* ]]
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"
  [ ! -f "${MOCK_PVE_ETC}/firewall/200.fw" ]

  : >"${MOCK_LOG}"
  MOCK_DNS_FAIL=1 run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  [[ "${stderr}" == *"readiness de red/DNS"* ]]
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"

  : >"${MOCK_LOG}"
  MOCK_HEALTH_FAIL=1 run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  grep -Fq "gitlab-runner unregister" "${MOCK_LOG}"
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"

  : >"${MOCK_LOG}"
  MOCK_PCT_CREATE_FAIL=1 MOCK_PCT_CREATE_PARTIAL=1 MOCK_PCT_STATUS_MODE="exists_if_conf" run --separate-stderr invoke_mocked main create "${env_file}"
  assert_failure
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"

  : >"${MOCK_LOG}"
  MOCK_PROVISION_FAIL=1 run --separate-stderr invoke_mocked main create --keep-on-error "${env_file}"
  assert_failure
  assert_output --partial "--keep-on-error"
  grep -Fq "pct stop 200" "${MOCK_LOG}"
  ! grep -Fq "pct destroy" "${MOCK_LOG}"

  run invoke_mocked_env "ACTIVE_VMID=" rollback_container
  assert_success

  : >"${MOCK_LOG}"
  run invoke_mocked_env "ACTIVE_VMID=200" "CT_CREATED_BY_RUN=1" cleanup_on_signal
  assert_success
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"
}

@test "Ciclo de vida destroy y recreate: idempotente si no existe, elimina CT activo y rechaza VMID auto" {
  local env_file="${BATS_TEST_TMPDIR}/life.env"
  write_valid_env "${env_file}"

  sed -i 's|^VMID=.*|VMID="auto"|' "${env_file}"
  run --separate-stderr invoke_mocked main destroy "${env_file}"
  assert_failure
  [[ "${stderr}" == *"VMID"* ]]

  write_valid_env "${env_file}"
  MOCK_PCT_STATUS_MODE="missing" run invoke_mocked main destroy "${env_file}"
  assert_success
  assert_output --partial "no existe; nada que eliminar"

  : >"${MOCK_LOG}"
  printf '[OPTIONS]\n' >"${MOCK_PVE_ETC}/firewall/200.fw"
  run invoke_mocked main destroy "${env_file}"
  assert_success
  grep -Fq "gitlab-runner unregister" "${MOCK_LOG}"
  grep -Fq "pct stop 200" "${MOCK_LOG}"
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"
  [ ! -f "${MOCK_PVE_ETC}/firewall/200.fw" ]

  sed -i 's|^NET_FIREWALL=.*|NET_FIREWALL="0"|' "${env_file}"
  : >"${MOCK_LOG}"
  run invoke_mocked main recreate "${env_file}"
  assert_success
  grep -Fq "pct destroy 200 --purge" "${MOCK_LOG}"
  grep -Fq "pct create 200" "${MOCK_LOG}"
  [ ! -f "${MOCK_PVE_ETC}/firewall/200.fw" ]
}
