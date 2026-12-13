#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Helpers compartidos para la suite BATS de entorno-desechable.

init_bats_env() {
  bats_require_minimum_version 1.5.0
  export _USER="${_USER:-$(id -un 2>/dev/null || id -u)}"
  load '/opt/bats-libs/bats-support/load.bash'
  load '/opt/bats-libs/bats-assert/load.bash'
  load '/opt/bats-libs/bats-mock/load.bash'
  REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/../.." && pwd)"
  export REPO_ROOT
}

write_valid_env() {
  local dest="$1"
  cat >"${dest}" <<'EOF'
VMID="200"
TEMPLATE_STORAGE="local"
TEMPLATE_FILE="ubuntu-26.04-standard_26.04-1_amd64.tar.zst"
TEMPLATE_SHA512=""
CT_HOSTNAME="runner-test"
SSH_PUBLIC_KEYS=""
CLAVE_ROOT="ClaveSuperSegura2026!"
NET_BRIDGE="vmbr1"
NET_VLAN=""
NET_FIREWALL="1"
NET_RATE=""
FW_ALLOW_OUT=""
DIRECCION_IP="192.168.50.99/24"
PUERTA_ENLACE="192.168.50.1"
SERVIDOR_DNS="192.168.50.1"
MEMORIA_RAM="1024"
MEMORIA_SWAP="512"
CORES="2"
CPU_LIMIT=""
PIDS_MAX="512"
DISCO="50"
DONDE="local-lvm"
MOUNT_OPTIONS=""
FEATURES_NESTING="1"
FEATURES_KEYCTL="1"
PPA_GPG_FINGERPRINT=""
PRECICD_VERSION=""
APT_FAST_VERSION=""
APPLY_SECURITY_UPDATES="0"
START_TIMEOUT="5"
NETWORK_TIMEOUT="5"
R_NOMBRE="runner-test"
R_URL="https://gitlab.example.com"
R_TOKEN="glrt-dummy-token-12345"
R_TAGS="linux,docker"
EOF
  chmod 0600 "${dest}"
}

write_valid_ssh_key() {
  local dest="$1"
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl test@proxmox\n' >"${dest}"
  chmod 0600 "${dest}"
}

setup_mock_proxmox_env() {
  MOCK_BIN="${BATS_TEST_TMPDIR}/mock-bin"
  MOCK_LOG="${BATS_TEST_TMPDIR}/mock-calls.log"
  MOCK_STDIN_LOG="${BATS_TEST_TMPDIR}/mock-stdin.log"
  MOCK_PVE_ETC="${BATS_TEST_TMPDIR}/etc/pve"
  MOCK_LOCK_DIR="${BATS_TEST_TMPDIR}/run/desechable"
  MOCK_APL_DIR="${BATS_TEST_TMPDIR}/apl-info"
  MOCK_TPL_DIR="${BATS_TEST_TMPDIR}/tpl-cache"

  mkdir -p "${MOCK_BIN}" "${MOCK_PVE_ETC}/lxc" "${MOCK_PVE_ETC}/firewall" "${MOCK_PVE_ETC}/nodes/pve1/lxc" "${MOCK_PVE_ETC}/nodes/pve1/qemu-server" "${MOCK_APL_DIR}" "${MOCK_TPL_DIR}"
  : >"${MOCK_LOG}"
  : >"${MOCK_STDIN_LOG}"

  # Stub de sleep instantáneo para pruebas deterministas y rápidas
  cat >"${MOCK_BIN}/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

  cat >"${MOCK_BIN}/pvesm" <<EOF
#!/usr/bin/env bash
printf 'pvesm %s\n' "\$*" >>"${MOCK_LOG}"
case "\$1" in
  status)
    if [[ -n "\${MOCK_PVESM_STATUS_OUT:-}" ]]; then
      printf '%s\n' "\${MOCK_PVESM_STATUS_OUT}"
    else
      printf 'Name             Type     Status           Total            Used       Available        %%\n'
      printf '%s        %s     %s       100000000        10000000        90000000   10.00%%\n' "\${3:-local-lvm}" "\${MOCK_STORAGE_TYPE:-lvmthin}" "\${MOCK_STORAGE_STATE:-active}"
    fi
    ;;
  path)
    vol="\$2"
    fname="\${vol##*/}"
    printf '%s/%s\n' "${MOCK_TPL_DIR}" "\${fname}"
    ;;
esac
EOF

  cat >"${MOCK_BIN}/pveam" <<EOF
#!/usr/bin/env bash
printf 'pveam %s\n' "\$*" >>"${MOCK_LOG}"
if [[ "\$1" == "download" && "\${MOCK_PVEAM_CREATE_FILE:-1}" == "1" ]]; then
  fname="\${@: -1}"
  printf '%s' "\${MOCK_TPL_CONTENT:-valid-template-bytes}" >"${MOCK_TPL_DIR}/\${fname}"
fi
EOF

  cat >"${MOCK_BIN}/pvesh" <<EOF
#!/usr/bin/env bash
printf 'pvesh %s\n' "\$*" >>"${MOCK_LOG}"
case "\$2" in
  /cluster/nextid)
    printf '%s\n' "\${MOCK_NEXTID:-205}"
    ;;
  /cluster/resources)
    printf '%s\n' "\${MOCK_CLUSTER_RESOURCES:-[]}"
    ;;
esac
EOF

  cat >"${MOCK_BIN}/pct" <<EOF
#!/usr/bin/env bash
printf 'pct %s\n' "\$*" >>"${MOCK_LOG}"
case "\$1" in
  create)
    vmid="\$2"
    if [[ "\${MOCK_PCT_CREATE_FAIL:-0}" == "1" ]]; then
      if [[ "\${MOCK_PCT_CREATE_PARTIAL:-0}" == "1" ]]; then
        printf 'hostname: partial\n' >"${MOCK_PVE_ETC}/lxc/\${vmid}.conf"
      fi
      exit 1
    fi
    printf 'hostname: created\n' >"${MOCK_PVE_ETC}/lxc/\${vmid}.conf"
    ;;
  start)
    if [[ "\${MOCK_PCT_START_FAIL:-0}" == "1" ]]; then
      exit 1
    fi
    ;;
  status)
    vmid="\$2"
    if [[ "\${MOCK_PCT_STATUS_MODE:-}" == "missing" ]]; then
      exit 2
    elif [[ "\${MOCK_PCT_STATUS_MODE:-}" == "stopped" ]]; then
      printf 'status: stopped\n'
    elif [[ "\${MOCK_PCT_STATUS_MODE:-}" == "exists_if_conf" ]]; then
      if [[ -f "${MOCK_PVE_ETC}/lxc/\${vmid}.conf" ]]; then
        printf 'status: running\n'
      else
        exit 2
      fi
    else
      printf 'status: running\n'
    fi
    ;;
  exec)
    if [[ "\$*" == *"systemctl is-system-running"* ]]; then
      printf '%s\n' "\${MOCK_SYSTEMD_STATE:-running}"
      exit 0
    fi
    if [[ "\$*" == *"getent hosts"* ]]; then
      if [[ "\${MOCK_DNS_FAIL:-0}" == "1" ]]; then
        exit 2
      fi
      printf '127.0.0.1 host\n'
      exit 0
    fi
    if [[ "\$*" == *"chpasswd"* ]]; then
      cat >>"${MOCK_STDIN_LOG}"
      exit 0
    fi
    if [[ "\$*" == *"gitlab-runner verify"* ]]; then
      if [[ "\${MOCK_HEALTH_FAIL:-0}" == "1" ]]; then
        exit 1
      fi
      exit 0
    fi
    if [[ "\$*" == *"gitlab-runner unregister"* ]]; then
      exit 0
    fi
    # Provision command: capture stdin without executing apt inside mock
    cat >>"${MOCK_STDIN_LOG}"
    if [[ "\${MOCK_PROVISION_FAIL:-0}" == "1" ]]; then
      exit 1
    fi
    ;;
  stop)
    exit 0
    ;;
  destroy)
    vmid="\$2"
    rm -f "${MOCK_PVE_ETC}/lxc/\${vmid}.conf"
    exit 0
    ;;
esac
EOF

  chmod +x "${MOCK_BIN}/sleep" "${MOCK_BIN}/pvesm" "${MOCK_BIN}/pveam" "${MOCK_BIN}/pvesh" "${MOCK_BIN}/pct"
  export PATH="${MOCK_BIN}:${PATH}"
  export MOCK_BIN MOCK_LOG MOCK_STDIN_LOG MOCK_PVE_ETC MOCK_LOCK_DIR MOCK_APL_DIR MOCK_TPL_DIR
}

source_desechable_for_test() {
  # shellcheck source=../../desechable
  source "${REPO_ROOT}/desechable"
  export PVE_ETC_DIR="${MOCK_PVE_ETC}"
  export LOCK_DIR="${MOCK_LOCK_DIR}"
  export APL_INFO_DIR="${MOCK_APL_DIR}"
  is_root() { return 0; }
  get_file_stat() { printf '%s' "${MOCK_FILE_STAT:-0:0:600}"; }
}

invoke_mocked() {
  "${REPO_ROOT}/tests/bats/run_mocked.sh" "${REPO_ROOT}" mocked "$@"
}

invoke_mocked_env() {
  "${REPO_ROOT}/tests/bats/run_mocked.sh" "${REPO_ROOT}" env "$@"
}
