#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Creador de Entornos Desechables LXC en Proxmox VE.
# Copyright (C) 2026 Jesús Palencia <sinfallas@gmail.com>
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License along
# with this program; if not, write to the Free Software Foundation, Inc.,
# 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.

# shellcheck enable=check-extra-masked-returns
set -Eeuo pipefail
shopt -s inherit_errexit 2>/dev/null || true

export LC_ALL=C
IFS=$'\n\t'

readonly SCRIPT_VERSION="2.0.0"

# Rutas del nodo Proxmox VE (sobrescribibles únicamente al importar en pruebas unitarias)
PVE_ETC_DIR="/etc/pve"
LOCK_DIR="/run/desechable"
APL_INFO_DIR="/var/lib/pve-manager/apl-info"

# Estado de ejecución y rollback transaccional
ACTION="create"
ENV_FILE=""
VALIDATE_ONLY=0
KEEP_ON_ERROR=0
CT_CREATING=0
CT_CREATED_BY_RUN=0
RUNNER_REGISTERED=0
FW_CREATED_BY_RUN=0
ACTIVE_VMID=""
DETECTED_STORAGE_TYPE=""
PLANTILLA=""

# Variables de configuración cargadas desde .env
VMID=""
TEMPLATE_STORAGE="local"
TEMPLATE_FILE=""
TEMPLATE_SHA512=""
CT_HOSTNAME=""
SSH_PUBLIC_KEYS=""
CLAVE_ROOT=""
NET_BRIDGE=""
NET_VLAN=""
NET_FIREWALL="1"
NET_RATE=""
FW_ALLOW_OUT=""
DIRECCION_IP=""
PUERTA_ENLACE=""
SERVIDOR_DNS=""
MEMORIA_RAM=""
MEMORIA_SWAP=""
CORES=""
CPU_LIMIT=""
PIDS_MAX="512"
DISCO=""
DONDE=""
MOUNT_OPTIONS=""
FEATURES_NESTING="1"
FEATURES_KEYCTL="1"
PPA_GPG_FINGERPRINT=""
PRECICD_VERSION=""
APT_FAST_VERSION=""
APPLY_SECURITY_UPDATES="0"
START_TIMEOUT="60"
NETWORK_TIMEOUT="60"
R_NOMBRE=""
R_URL=""
R_TOKEN=""
R_TAGS=""

ensure_sbin_in_path() {
  case ":${PATH:-}:" in
    *:/usr/sbin:*) ;;
    *) export PATH="${PATH:+${PATH}:}/usr/sbin" ;;
  esac
  case ":${PATH:-}:" in
    *:/sbin:*) ;;
    *) export PATH="${PATH:+${PATH}:}/sbin" ;;
  esac
}

log_msg() {
  local level="$1"
  local msg="$2"
  local ts
  ts="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  if [[ "${level}" == "ERROR" ]]; then
    printf '[%s] [%s] %s\n' "${ts}" "${level}" "${msg}" >&2
  else
    printf '[%s] [%s] %s\n' "${ts}" "${level}" "${msg}"
  fi
  if command -v logger >/dev/null 2>&1; then
    logger -t desechable -- "[${level}] ${msg}" 2>/dev/null || true
  fi
}

log_info() { log_msg "INFO" "$1"; }
log_warn() { log_msg "WARN" "$1"; }
log_error() { log_msg "ERROR" "$1"; }

usage() {
  cat <<'EOF'
Uso:
  desechable [create] [--keep-on-error] <archivo.env>
  desechable destroy <archivo.env>
  desechable recreate [--keep-on-error] <archivo.env>
  desechable --validate <archivo.env>
  desechable -h | --help
  desechable -V | --version

Subcomandos:
  create          Crea, endurece y aprovisiona el contenedor LXC (por defecto).
  destroy         Desregistra el runner, detiene y elimina el LXC y su firewall.
  recreate        Elimina un contenedor existente (si existe) y lo vuelve a crear.

Opciones:
  --validate      Parsea y valida el archivo .env sin requerir root ni Proxmox.
  --keep-on-error Ante un fallo, detiene el LXC (sin destruirlo) para depuración.
  -h, --help      Muestra esta ayuda y sale con código 0.
  -V, --version   Muestra la versión del script y sale con código 0.
EOF
}

is_root() {
  [[ "${EUID}" -eq 0 ]]
}

check_root() {
  if ! is_root; then
    log_error "La ejecución requiere privilegios de superusuario (root)."
    return 1
  fi
}

check_dependencies() {
  local dep
  local missing=()
  for dep in pct pveam pvesm pvesh flock sha512sum awk base64; do
    if ! command -v "${dep}" >/dev/null 2>&1; then
      missing+=("${dep}")
    fi
  done
  if [[ "${#missing[@]}" -gt 0 ]]; then
    local joined
    joined="$(printf '%s ' "${missing[@]}")"
    log_error "Dependencias requeridas ausentes en PATH: ${joined% }"
    return 1
  fi
}

parse_args() {
  ACTION="create"
  ENV_FILE=""
  VALIDATE_ONLY=0
  KEEP_ON_ERROR=0

  if [[ "$#" -eq 0 ]]; then
    log_error "Debe proporcionar la ruta del archivo de configuración (.env). Use --help."
    return 1
  fi

  case "$1" in
    -h | --help)
      usage
      return 2
      ;;
    -V | --version)
      printf 'desechable %s\n' "${SCRIPT_VERSION}"
      return 2
      ;;
    create | destroy | recreate)
      ACTION="$1"
      shift
      ;;
  esac

  while [[ "$#" -gt 0 ]]; do
    case "$1" in
      -h | --help)
        usage
        return 2
        ;;
      -V | --version)
        printf 'desechable %s\n' "${SCRIPT_VERSION}"
        return 2
        ;;
      --validate)
        VALIDATE_ONLY=1
        shift
        ;;
      --keep-on-error)
        KEEP_ON_ERROR=1
        shift
        ;;
      -*)
        log_error "Opción desconocida: $1"
        return 1
        ;;
      *)
        if [[ -n "${ENV_FILE}" ]]; then
          log_error "Argumento adicional inesperado: $1"
          return 1
        fi
        ENV_FILE="$1"
        shift
        ;;
    esac
  done

  if [[ -z "${ENV_FILE}" ]]; then
    log_error "Debe indicar la ruta del archivo de configuración (.env)."
    return 1
  fi

  if [[ "${ENV_FILE}" != */* ]]; then
    ENV_FILE="./${ENV_FILE}"
  fi
}

get_file_stat() {
  stat -c '%u:%g:%a' "$1"
}

check_env_file_security() {
  local strict_perms="$1"
  local file_meta

  if [[ -L "${ENV_FILE}" ]]; then
    log_error "El archivo .env no puede ser un enlace simbólico: ${ENV_FILE}"
    return 1
  fi

  if [[ ! -f "${ENV_FILE}" || ! -r "${ENV_FILE}" ]]; then
    log_error "El archivo .env no existe o no es legible: ${ENV_FILE}"
    return 1
  fi

  if [[ "${strict_perms}" -eq 1 ]]; then
    file_meta="$(get_file_stat "${ENV_FILE}")"
    if [[ "${file_meta}" != "0:0:600" && "${file_meta}" != "0:0:400" ]]; then
      log_error "Permisos inseguros en ${ENV_FILE} (${file_meta}). Requerido: root:root 0600 o 0400."
      return 1
    fi
  fi
}

is_legacy_env_key() {
  case "$1" in
    PLANTILLA | HOSTNAME | nombretemplate | cores | disco | donde | rnombre | rurl | rtoken | rtags)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

is_allowed_env_key() {
  case "$1" in
    VMID | TEMPLATE_STORAGE | TEMPLATE_FILE | TEMPLATE_SHA512 | CT_HOSTNAME | SSH_PUBLIC_KEYS | CLAVE_ROOT)
      return 0
      ;;
    NET_BRIDGE | NET_VLAN | NET_FIREWALL | NET_RATE | FW_ALLOW_OUT | DIRECCION_IP | PUERTA_ENLACE | SERVIDOR_DNS)
      return 0
      ;;
    MEMORIA_RAM | MEMORIA_SWAP | CORES | CPU_LIMIT | PIDS_MAX | DISCO | DONDE | MOUNT_OPTIONS)
      return 0
      ;;
    FEATURES_NESTING | FEATURES_KEYCTL | PPA_GPG_FINGERPRINT | PRECICD_VERSION | APT_FAST_VERSION)
      return 0
      ;;
    APPLY_SECURITY_UPDATES | START_TIMEOUT | NETWORK_TIMEOUT | R_NOMBRE | R_URL | R_TOKEN | R_TAGS)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

strip_outer_quotes() {
  local val="$1"
  local len="${#val}"
  case "${val}" in
    \"*\" | \'*\')
      if [[ "${len}" -ge 2 ]]; then
        printf '%s' "${val:1:len-2}"
        return 0
      fi
      ;;
  esac
  printf '%s' "${val}"
}

reset_config_defaults() {
  VMID=""
  TEMPLATE_STORAGE="local"
  TEMPLATE_FILE=""
  TEMPLATE_SHA512=""
  CT_HOSTNAME=""
  SSH_PUBLIC_KEYS=""
  CLAVE_ROOT=""
  NET_BRIDGE=""
  NET_VLAN=""
  NET_FIREWALL="1"
  NET_RATE=""
  FW_ALLOW_OUT=""
  DIRECCION_IP=""
  PUERTA_ENLACE=""
  SERVIDOR_DNS=""
  MEMORIA_RAM=""
  MEMORIA_SWAP=""
  CORES=""
  CPU_LIMIT=""
  PIDS_MAX="512"
  DISCO=""
  DONDE=""
  MOUNT_OPTIONS=""
  FEATURES_NESTING="1"
  FEATURES_KEYCTL="1"
  PPA_GPG_FINGERPRINT=""
  PRECICD_VERSION=""
  APT_FAST_VERSION=""
  APPLY_SECURITY_UPDATES="0"
  START_TIMEOUT="60"
  NETWORK_TIMEOUT="60"
  R_NOMBRE=""
  R_URL=""
  R_TOKEN=""
  R_TAGS=""
}

parse_env_file() {
  local raw_line line key val stripped
  local line_no=0
  local warned_crlf=0

  reset_config_defaults

  while IFS= read -r raw_line || [[ -n "${raw_line}" ]]; do
    line_no=$((line_no + 1))
    if [[ "${raw_line}" == *$'\r' ]]; then
      if [[ "${warned_crlf}" -eq 0 ]]; then
        log_warn "Se detectaron terminaciones CRLF en ${ENV_FILE}; normalizando a LF."
        warned_crlf=1
      fi
      raw_line="${raw_line%$'\r'}"
    fi

    line="${raw_line#"${raw_line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"

    if [[ -z "${line}" || "${line:0:1}" == "#" ]]; then
      continue
    fi

    if [[ ! "${line}" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      log_error "Sintaxis inválida en ${ENV_FILE}:${line_no} (se esperaba CLAVE=VALOR)."
      return 1
    fi

    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"

    if is_legacy_env_key "${key}"; then
      log_error "Clave legada ${key} en ${ENV_FILE}:${line_no}. Migre su .env a v2.0.0 (consulte README.md)."
      return 1
    fi

    if ! is_allowed_env_key "${key}"; then
      log_error "Clave no permitida ${key} en ${ENV_FILE}:${line_no}."
      return 1
    fi

    stripped="$(strip_outer_quotes "${val}")"
    printf -v "${key}" '%s' "${stripped}"
  done <"${ENV_FILE}"
}

is_valid_ipv4() {
  local ip="$1"
  local o1 o2 o3 o4
  if [[ ! "${ip}" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]]; then
    return 1
  fi
  o1="${BASH_REMATCH[1]}"
  o2="${BASH_REMATCH[2]}"
  o3="${BASH_REMATCH[3]}"
  o4="${BASH_REMATCH[4]}"
  ((10#${o1} <= 255 && 10#${o2} <= 255 && 10#${o3} <= 255 && 10#${o4} <= 255))
}

is_valid_ipv4_cidr() {
  local cidr="$1"
  local ip prefix
  if [[ ! "${cidr}" =~ ^([^/]+)/([0-9]{1,2})$ ]]; then
    return 1
  fi
  ip="${BASH_REMATCH[1]}"
  prefix="${BASH_REMATCH[2]}"
  is_valid_ipv4 "${ip}" && ((10#${prefix} >= 1 && 10#${prefix} <= 32))
}

validate_core_params() {
  if [[ "${VMID}" != "auto" ]]; then
    if [[ ! "${VMID}" =~ ^[1-9][0-9]{2,8}$ ]]; then
      log_error "VMID inválido (${VMID}): use auto o entero >= 100."
      return 1
    fi
  fi

  if [[ ! "${TEMPLATE_STORAGE}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    log_error "TEMPLATE_STORAGE inválido: ${TEMPLATE_STORAGE}."
    return 1
  fi

  if [[ ! "${TEMPLATE_FILE}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*\.tar\.(zst|gz|xz)$ || "${TEMPLATE_FILE}" == *".."* ]]; then
    log_error "TEMPLATE_FILE inválido (debe ser basename .tar.{zst,gz,xz} sin / ni ..): ${TEMPLATE_FILE}."
    return 1
  fi

  if [[ -n "${TEMPLATE_SHA512}" && ! "${TEMPLATE_SHA512}" =~ ^[0-9a-fA-F]{128}$ ]]; then
    log_error "TEMPLATE_SHA512 inválido: debe ser un hash hexadecimal de 128 caracteres."
    return 1
  fi

  if [[ ! "${CT_HOSTNAME}" =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]]; then
    log_error "CT_HOSTNAME inválido (RFC 1123 requerido): ${CT_HOSTNAME}."
    return 1
  fi
}

validate_access_params() {
  if [[ -z "${SSH_PUBLIC_KEYS}" && -z "${CLAVE_ROOT}" ]]; then
    log_error "Debe definir SSH_PUBLIC_KEYS y/o CLAVE_ROOT."
    return 1
  fi

  if [[ -n "${SSH_PUBLIC_KEYS}" ]]; then
    if [[ -L "${SSH_PUBLIC_KEYS}" || ! -f "${SSH_PUBLIC_KEYS}" || ! -r "${SSH_PUBLIC_KEYS}" ]]; then
      log_error "SSH_PUBLIC_KEYS no existe o no es archivo regular legible: ${SSH_PUBLIC_KEYS}"
      return 1
    fi
    if ! grep -Eq '^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/=]+' "${SSH_PUBLIC_KEYS}"; then
      log_error "SSH_PUBLIC_KEYS no contiene una llave pública SSH válida."
      return 1
    fi
  fi

  if [[ -n "${CLAVE_ROOT}" ]]; then
    case "${CLAVE_ROOT}" in
      Reemplace_Con_Contrasena_Segura | 123456789 | changeme | password)
        log_error "CLAVE_ROOT conserva un valor placeholder inseguro."
        return 1
        ;;
    esac
    if [[ "${#CLAVE_ROOT}" -lt 12 || "${CLAVE_ROOT}" == *:* ]]; then
      log_error "CLAVE_ROOT debe tener >= 12 caracteres y no contener dos puntos."
      return 1
    fi
  fi
}

validate_fw_allow_out() {
  local item
  local -a entries=()
  if [[ -z "${FW_ALLOW_OUT}" ]]; then
    return 0
  fi
  IFS=' ' read -r -a entries <<<"${FW_ALLOW_OUT}"
  for item in "${entries[@]}"; do
    if ! is_valid_ipv4 "${item}" && ! is_valid_ipv4_cidr "${item}"; then
      log_error "Entrada inválida en FW_ALLOW_OUT: ${item}."
      return 1
    fi
  done
}

validate_network_params() {
  if [[ ! "${NET_BRIDGE}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    log_error "NET_BRIDGE obligatorio e inválido: ${NET_BRIDGE}."
    return 1
  fi

  if [[ -n "${NET_VLAN}" ]]; then
    if [[ ! "${NET_VLAN}" =~ ^[0-9]{1,4}$ ]] || ((10#${NET_VLAN} < 1 || 10#${NET_VLAN} > 4094)); then
      log_error "NET_VLAN inválido (1..4094): ${NET_VLAN}."
      return 1
    fi
  fi

  if [[ ! "${NET_FIREWALL}" =~ ^(0|1)$ ]]; then
    log_error "NET_FIREWALL debe ser 0 o 1."
    return 1
  fi

  if [[ -n "${NET_RATE}" && ! "${NET_RATE}" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    log_error "NET_RATE inválido: ${NET_RATE}."
    return 1
  fi

  if [[ "${DIRECCION_IP}" != "dhcp" ]]; then
    if ! is_valid_ipv4_cidr "${DIRECCION_IP}"; then
      log_error "DIRECCION_IP inválida (use dhcp o IPv4/CIDR): ${DIRECCION_IP}."
      return 1
    fi
    if ! is_valid_ipv4 "${PUERTA_ENLACE}"; then
      log_error "PUERTA_ENLACE inválida para IP estática: ${PUERTA_ENLACE}."
      return 1
    fi
    if ! is_valid_ipv4 "${SERVIDOR_DNS}"; then
      log_error "SERVIDOR_DNS inválido para IP estática: ${SERVIDOR_DNS}."
      return 1
    fi
  elif [[ -n "${SERVIDOR_DNS}" ]] && ! is_valid_ipv4 "${SERVIDOR_DNS}"; then
    log_error "SERVIDOR_DNS inválido: ${SERVIDOR_DNS}."
    return 1
  fi

  validate_fw_allow_out
}

validate_resource_params() {
  if [[ ! "${MEMORIA_RAM}" =~ ^[0-9]+$ ]] || ((10#${MEMORIA_RAM} < 256)); then
    log_error "MEMORIA_RAM inválida (entero >= 256 MB): ${MEMORIA_RAM}."
    return 1
  fi

  if [[ ! "${MEMORIA_SWAP}" =~ ^[0-9]+$ ]]; then
    log_error "MEMORIA_SWAP inválida (entero >= 0 MB): ${MEMORIA_SWAP}."
    return 1
  fi

  if [[ ! "${CORES}" =~ ^[0-9]+$ ]] || ((10#${CORES} < 1)); then
    log_error "CORES inválido (entero >= 1): ${CORES}."
    return 1
  fi

  if [[ ! "${DISCO}" =~ ^[0-9]+$ ]] || ((10#${DISCO} < 4)); then
    log_error "DISCO inválido (entero >= 4 GB): ${DISCO}."
    return 1
  fi

  if [[ ! "${DONDE}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    log_error "DONDE (storage rootdir) inválido: ${DONDE}."
    return 1
  fi

  local mount_re='^[A-Za-z0-9;=._-]+$'
  if [[ -n "${MOUNT_OPTIONS}" && ! "${MOUNT_OPTIONS}" =~ ${mount_re} ]]; then
    log_error "MOUNT_OPTIONS inválido (no se permiten comas ni espacios): ${MOUNT_OPTIONS}."
    return 1
  fi

  if [[ -n "${CPU_LIMIT}" && ! "${CPU_LIMIT}" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    log_error "CPU_LIMIT inválido: ${CPU_LIMIT}."
    return 1
  fi

  if [[ ! "${PIDS_MAX}" =~ ^[0-9]+$ ]] || ((10#${PIDS_MAX} < 64)); then
    log_error "PIDS_MAX inválido (entero >= 64): ${PIDS_MAX}."
    return 1
  fi
}

validate_runner_params() {
  if [[ ! "${FEATURES_NESTING}" =~ ^(0|1)$ || ! "${FEATURES_KEYCTL}" =~ ^(0|1)$ || ! "${APPLY_SECURITY_UPDATES}" =~ ^(0|1)$ ]]; then
    log_error "FEATURES_NESTING, FEATURES_KEYCTL y APPLY_SECURITY_UPDATES deben ser 0 o 1."
    return 1
  fi

  if [[ ! "${START_TIMEOUT}" =~ ^[0-9]+$ ]] || ((10#${START_TIMEOUT} < 5)) || [[ ! "${NETWORK_TIMEOUT}" =~ ^[0-9]+$ ]] || ((10#${NETWORK_TIMEOUT} < 5)); then
    log_error "START_TIMEOUT y NETWORK_TIMEOUT deben ser enteros >= 5."
    return 1
  fi

  if [[ -z "${R_NOMBRE}" || -z "${R_TAGS}" ]]; then
    log_error "R_NOMBRE y R_TAGS son obligatorios."
    return 1
  fi

  if ! awk 'BEGIN { exit (ARGV[1] ~ /^https:\/\/[^ \t\r\n\042\047]+$/ ? 0 : 1) }' "${R_URL}"; then
    log_error "R_URL inválida (requiere https:// sin espacios): ${R_URL}."
    return 1
  fi

  if [[ -z "${R_TOKEN}" || "${R_TOKEN}" == "proyectotoken" ]] || awk 'BEGIN { exit (ARGV[1] ~ /\n/ ? 0 : 1) }' "${R_TOKEN}"; then
    log_error "R_TOKEN ausente, placeholder (proyectotoken) o con saltos de línea."
    return 1
  fi

  if [[ -n "${PPA_GPG_FINGERPRINT}" && ! "${PPA_GPG_FINGERPRINT}" =~ ^[0-9a-fA-F]{40}$ ]]; then
    log_error "PPA_GPG_FINGERPRINT debe ser una huella SHA-1 hexadecimal de 40 caracteres."
    return 1
  fi

  if [[ -n "${PRECICD_VERSION}" && ! "${PRECICD_VERSION}" =~ ^[A-Za-z0-9.+:~-]+$ ]]; then
    log_error "PRECICD_VERSION inválida: ${PRECICD_VERSION}."
    return 1
  fi

  if [[ -n "${APT_FAST_VERSION}" && ! "${APT_FAST_VERSION}" =~ ^[A-Za-z0-9.+:~-]+$ ]]; then
    log_error "APT_FAST_VERSION inválida: ${APT_FAST_VERSION}."
    return 1
  fi
}

validate_config() {
  validate_core_params || return 1
  validate_access_params || return 1
  validate_network_params || return 1
  validate_resource_params || return 1
  validate_runner_params || return 1
}

ensure_lock_dir() {
  if [[ "${EUID}" -eq 0 ]]; then
    install -d -m 0700 -o 0 -g 0 "${LOCK_DIR}"
  else
    mkdir -p "${LOCK_DIR}"
    chmod 0700 "${LOCK_DIR}"
  fi
}

check_storage_backend() {
  local status_out line
  status_out="$(pvesm status --storage "${DONDE}" --content rootdir)"
  line="$(awk -v s="${DONDE}" '$1 == s { print $2, $3; exit }' <<<"${status_out}")"
  if [[ -z "${line}" ]]; then
    log_error "El storage ${DONDE} no existe o no soporta contenido rootdir."
    return 1
  fi
  DETECTED_STORAGE_TYPE="${line%% *}"
  if [[ "${line#* }" != "active" ]]; then
    log_error "El storage ${DONDE} no está activo (${line#* })."
    return 1
  fi
  if [[ "${DONDE}" == "local" ]]; then
    log_warn "Usar storage local como rootdir arriesga llenar / del hipervisor."
  fi
}

resolve_template_sha512() {
  if [[ -n "${TEMPLATE_SHA512}" ]]; then
    printf '%s' "${TEMPLATE_SHA512,,}"
    return 0
  fi

  if [[ ! -d "${APL_INFO_DIR}" ]]; then
    return 0
  fi

  local apl_files=()
  shopt -s nullglob
  apl_files=("${APL_INFO_DIR}"/*)
  shopt -u nullglob
  if [[ "${#apl_files[@]}" -eq 0 ]]; then
    return 0
  fi

  awk -v tpl="${TEMPLATE_FILE}" '
    BEGIN { RS=""; FS="\n" }
    {
      matched=0; sha=""
      for (i=1; i<=NF; i++) {
        if ($i ~ /^(Location|Template):[[:space:]]*/ && index($i, tpl) > 0) matched=1
        if ($i ~ /^sha512sum:[[:space:]]*/) {
          sha=$i
          sub(/^sha512sum:[[:space:]]*/, "", sha)
        }
      }
      if (matched && sha != "") { print tolower(sha); exit }
    }
  ' "${apl_files[@]}"
}

verify_file_sha512() {
  local file_path="$1"
  local expected="$2"
  local actual_line actual

  actual_line="$(sha512sum "${file_path}")"
  actual="${actual_line%% *}"
  if [[ "${actual,,}" != "${expected,,}" ]]; then
    log_error "Integridad SHA-512 inválida para ${file_path} (esperado ${expected}, obtenido ${actual})."
    return 1
  fi
}

ensure_template_locked() {
  local tpl_path expected_sha
  PLANTILLA="${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE_FILE}"
  tpl_path="$(pvesm path "${PLANTILLA}")"
  expected_sha="$(resolve_template_sha512)"

  if [[ -f "${tpl_path}" ]]; then
    if [[ -n "${expected_sha}" ]]; then
      if verify_file_sha512 "${tpl_path}" "${expected_sha}"; then
        log_info "Plantilla verificada en caché (SHA-512 OK): ${PLANTILLA}"
        return 0
      fi
      log_warn "Plantilla en caché corrupta o manipulada (${tpl_path}); eliminando y re-descargando."
      rm -f -- "${tpl_path}"
    else
      log_warn "Sin digest SHA-512 disponible en ${APL_INFO_DIR} ni TEMPLATE_SHA512; usando caché existente ${tpl_path}."
      return 0
    fi
  fi

  log_info "Descargando plantilla ${TEMPLATE_FILE} en storage ${TEMPLATE_STORAGE}..."
  pveam update
  pveam download "${TEMPLATE_STORAGE}" -- "${TEMPLATE_FILE}"

  if [[ ! -f "${tpl_path}" ]]; then
    log_error "La plantilla no apareció en la ruta esperada tras descarga: ${tpl_path}"
    return 1
  fi

  expected_sha="$(resolve_template_sha512)"
  if [[ -n "${expected_sha}" ]]; then
    verify_file_sha512 "${tpl_path}" "${expected_sha}" || return 1
  fi
}

ensure_template() {
  local lock_fd rc=0
  ensure_lock_dir || return 1
  exec {lock_fd}>"${LOCK_DIR}/template.lock"
  flock -x "${lock_fd}"
  ensure_template_locked || rc=$?
  flock -u "${lock_fd}"
  exec {lock_fd}>&-
  return "${rc}"
}

check_cluster_vmid_free() {
  local vmid="$1"
  local conf_matches=()
  shopt -s nullglob
  conf_matches=("${PVE_ETC_DIR}"/nodes/*/lxc/"${vmid}.conf" "${PVE_ETC_DIR}"/nodes/*/qemu-server/"${vmid}.conf")
  shopt -u nullglob
  if [[ "${#conf_matches[@]}" -gt 0 ]]; then
    log_error "El VMID ${vmid} ya existe en el clúster (${conf_matches[0]})."
    return 1
  fi

  local cluster_res
  cluster_res="$(pvesh get /cluster/resources --type vm --output-format json 2>/dev/null || true)"
  if [[ "${cluster_res}" =~ \"vmid\"[[:space:]]*:[[:space:]]*${vmid}([^0-9]|$) ]]; then
    log_error "El VMID ${vmid} está ocupado según /cluster/resources."
    return 1
  fi
}

check_ip_collision() {
  if [[ "${DIRECCION_IP}" == "dhcp" ]]; then
    return 0
  fi

  local ip_only="${DIRECCION_IP%%/*}"
  local lxc_confs=()
  shopt -s nullglob
  lxc_confs=("${PVE_ETC_DIR}"/nodes/*/lxc/*.conf)
  shopt -u nullglob
  if [[ "${#lxc_confs[@]}" -eq 0 ]]; then
    return 0
  fi

  local match
  match="$(grep -El "ip=${ip_only}/" "${lxc_confs[@]}" 2>/dev/null || true)"
  if [[ -n "${match}" ]]; then
    log_error "Colisión de IP estática detectada (${ip_only}) en: ${match}"
    return 1
  fi
}

build_rootfs_arg() {
  local opts="${MOUNT_OPTIONS}"
  if [[ -z "${opts}" ]]; then
    if [[ "${DETECTED_STORAGE_TYPE}" == "zfspool" ]]; then
      opts="noatime"
    else
      opts="noatime;lazytime"
    fi
  elif [[ "${DETECTED_STORAGE_TYPE}" == "zfspool" && "${opts}" == *"lazytime"* ]]; then
    log_error "MOUNT_OPTIONS=${opts} es incompatible con storage ZFS (lazytime no soportado)."
    return 1
  fi
  printf '%s:%s,mountoptions=%s' "${DONDE}" "${DISCO}" "${opts}"
}

build_net0_arg() {
  local net="name=eth0,bridge=${NET_BRIDGE}"
  if [[ -n "${NET_VLAN}" ]]; then
    net="${net},tag=${NET_VLAN}"
  fi
  net="${net},ip=${DIRECCION_IP}"
  if [[ "${DIRECCION_IP}" != "dhcp" ]]; then
    net="${net},gw=${PUERTA_ENLACE}"
  fi
  net="${net},firewall=${NET_FIREWALL}"
  if [[ -n "${NET_RATE}" ]]; then
    net="${net},rate=${NET_RATE}"
  fi
  printf '%s' "${net}"
}

apply_container_limits() {
  local vmid="$1"
  local conf_file="${PVE_ETC_DIR}/lxc/${vmid}.conf"
  if [[ -f "${conf_file}" ]]; then
    printf 'lxc.cgroup2.pids.max: %s\n' "${PIDS_MAX}" >>"${conf_file}"
  fi
}

apply_firewall_rules() {
  local vmid="$1"
  if [[ "${NET_FIREWALL}" != "1" ]]; then
    return 0
  fi

  local fw_dir="${PVE_ETC_DIR}/firewall"
  local fw_file="${fw_dir}/${vmid}.fw"
  mkdir -p "${fw_dir}"

  {
    printf '[OPTIONS]\n'
    printf 'enable: 1\n'
    printf 'policy_in: DROP\n'
    printf 'policy_out: DROP\n\n'
    printf '[RULES]\n'
    if [[ -n "${SERVIDOR_DNS}" ]]; then
      printf 'OUT ACCEPT -p udp -dport 53 -dest %s\n' "${SERVIDOR_DNS}"
      printf 'OUT ACCEPT -p tcp -dport 53 -dest %s\n' "${SERVIDOR_DNS}"
    else
      printf 'OUT ACCEPT -p udp -dport 53\n'
      printf 'OUT ACCEPT -p tcp -dport 53\n'
    fi
    if [[ -n "${FW_ALLOW_OUT}" ]]; then
      local allow_dest
      local -a allow_list=()
      IFS=' ' read -r -a allow_list <<<"${FW_ALLOW_OUT}"
      for allow_dest in "${allow_list[@]}"; do
        printf 'OUT ACCEPT -p tcp -dport 443 -dest %s\n' "${allow_dest}"
      done
    fi
    printf 'OUT DROP -dest 10.0.0.0/8\n'
    printf 'OUT DROP -dest 172.16.0.0/12\n'
    printf 'OUT DROP -dest 192.168.0.0/16\n'
    printf 'OUT DROP -dest 169.254.0.0/16\n'
    printf 'OUT ACCEPT -p tcp -dport 443\n'
    printf 'OUT ACCEPT -p tcp -dport 80\n'
  } >"${fw_file}"
  chmod 0640 "${fw_file}"
  FW_CREATED_BY_RUN=1
  log_info "Perfil de firewall aplicado en ${fw_file}."
}

create_container_locked() {
  local rootfs_arg net0_arg features_arg
  local -a cmd=()

  if [[ "${VMID}" == "auto" ]]; then
    ACTIVE_VMID="$(pvesh get /cluster/nextid)"
    if [[ ! "${ACTIVE_VMID}" =~ ^[1-9][0-9]{2,8}$ ]]; then
      log_error "pvesh /cluster/nextid retornó un VMID inválido: ${ACTIVE_VMID}."
      return 1
    fi
  else
    ACTIVE_VMID="${VMID}"
  fi

  check_cluster_vmid_free "${ACTIVE_VMID}" || return 1
  check_ip_collision || return 1

  rootfs_arg="$(build_rootfs_arg)" || return 1
  net0_arg="$(build_net0_arg)" || return 1
  features_arg="nesting=${FEATURES_NESTING},keyctl=${FEATURES_KEYCTL}"

  cmd=(pct create "${ACTIVE_VMID}" "${PLANTILLA}" --hostname "${CT_HOSTNAME}" --cores "${CORES}")
  cmd+=(--memory "${MEMORIA_RAM}" --swap "${MEMORIA_SWAP}" --rootfs "${rootfs_arg}")
  cmd+=(--net0 "${net0_arg}" --unprivileged 1 --features "${features_arg}")

  if [[ -n "${SERVIDOR_DNS}" ]]; then
    cmd+=(--nameserver "${SERVIDOR_DNS}")
  fi
  if [[ -n "${SSH_PUBLIC_KEYS}" ]]; then
    cmd+=(--ssh-public-keys "${SSH_PUBLIC_KEYS}")
  fi
  if [[ -n "${CPU_LIMIT}" ]]; then
    cmd+=(--cpulimit "${CPU_LIMIT}")
  fi

  log_info "Creando contenedor LXC ${ACTIVE_VMID} (${CT_HOSTNAME})..."
  CT_CREATING=1
  "${cmd[@]}" || return 1
  CT_CREATED_BY_RUN=1
  CT_CREATING=0

  apply_container_limits "${ACTIVE_VMID}" || return 1
  apply_firewall_rules "${ACTIVE_VMID}" || return 1
}

create_container() {
  local lock_fd rc=0
  ensure_lock_dir || return 1
  exec {lock_fd}>"${LOCK_DIR}/vmid.lock"
  flock -x "${lock_fd}"
  create_container_locked || rc=$?
  flock -u "${lock_fd}"
  exec {lock_fd}>&-
  return "${rc}"
}

extract_url_host() {
  local url="$1"
  local rest="${url#https://}"
  rest="${rest%%/*}"
  rest="${rest%%:*}"
  printf '%s' "${rest}"
}

wait_for_container_ready() {
  local vmid="$1"
  local elapsed=0
  local status_out state_out target_host

  while ((elapsed < START_TIMEOUT)); do
    status_out="$(pct status "${vmid}" 2>&1)"
    if [[ "${status_out}" == *"status: running"* ]]; then
      break
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  if ((elapsed >= START_TIMEOUT)); then
    log_error "Timeout (${START_TIMEOUT}s) esperando estado running en LXC ${vmid}."
    return 1
  fi

  target_host="$(extract_url_host "${R_URL}")"
  elapsed=0
  while ((elapsed < NETWORK_TIMEOUT)); do
    state_out="$(pct exec "${vmid}" -- bash -c 'systemctl is-system-running 2>/dev/null || true')"
    if [[ "${state_out}" == "running" || "${state_out}" == "degraded" ]]; then
      if pct exec "${vmid}" -- getent hosts "${target_host}" >/dev/null 2>&1; then
        log_info "LXC ${vmid} operativo (systemd=${state_out}, DNS OK para ${target_host})."
        return 0
      fi
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  log_error "Timeout (${NETWORK_TIMEOUT}s) esperando readiness de red/DNS (${target_host}) en LXC ${vmid}."
  return 1
}

apply_root_password_stdin() {
  local vmid="$1"
  if [[ -z "${CLAVE_ROOT}" ]]; then
    return 0
  fi
  log_info "Aplicando contraseña root vía stdin en LXC ${vmid}..."
  printf 'root:%s\n' "${CLAVE_ROOT}" | pct exec "${vmid}" -- chpasswd
}

provision_container() {
  local vmid="$1"
  local script_path="${_DESECHABLE_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}/src/provision_lxc.sh"
  local encoded_script
  encoded_script="$(base64 -w 0 <"${script_path}")"

  log_info "Ejecutando aprovisionamiento interno seguro en LXC ${vmid}..."
  printf '%s\n' "${R_TOKEN}" | pct exec "${vmid}" -- env -u SYS_ROOT bash -c 'set -euo pipefail; p="$(printf "%s" "$1" | base64 -d)"; shift; exec bash -c "${p}" _ "$@"' _ \
    "${encoded_script}" "${R_NOMBRE}" "${R_URL}" "${R_TAGS}" "${PPA_GPG_FINGERPRINT}" \
    "${PRECICD_VERSION}" "${APT_FAST_VERSION}" "${APPLY_SECURITY_UPDATES}" || return 1
  RUNNER_REGISTERED=1
}

verify_runner_health() {
  local vmid="$1"
  log_info "Verificando salud post-registro en LXC ${vmid}..."
  pct exec "${vmid}" -- bash -c 'set -euo pipefail; command -v inicio >/dev/null 2>&1; if command -v gitlab-runner >/dev/null 2>&1; then gitlab-runner verify >/dev/null 2>&1 || systemctl is-active --quiet gitlab-runner; fi' || return 1
}

unregister_runner_best_effort() {
  local vmid="$1"
  pct exec "${vmid}" -- bash -c 'if command -v gitlab-runner >/dev/null 2>&1; then gitlab-runner unregister --all-runners >/dev/null 2>&1 || true; fi' >/dev/null 2>&1 || true
}

rollback_container() {
  if [[ -z "${ACTIVE_VMID}" ]]; then
    return 0
  fi

  if [[ "${CT_CREATED_BY_RUN}" -eq 0 && "${CT_CREATING}" -eq 1 ]]; then
    if pct status "${ACTIVE_VMID}" >/dev/null 2>&1; then
      CT_CREATED_BY_RUN=1
    fi
  fi

  if [[ "${CT_CREATED_BY_RUN}" -eq 1 ]]; then
    if [[ "${KEEP_ON_ERROR}" -eq 1 ]]; then
      log_warn "Fallo detectado (--keep-on-error): deteniendo LXC ${ACTIVE_VMID} para depuración segura."
      pct stop "${ACTIVE_VMID}" >/dev/null 2>&1 || true
    else
      log_warn "Fallo detectado: ejecutando rollback del LXC ${ACTIVE_VMID}..."
      if [[ "${RUNNER_REGISTERED}" -eq 1 ]]; then
        unregister_runner_best_effort "${ACTIVE_VMID}"
      fi
      pct stop "${ACTIVE_VMID}" >/dev/null 2>&1 || true
      if [[ "${FW_CREATED_BY_RUN}" -eq 1 ]]; then
        rm -f -- "${PVE_ETC_DIR}/firewall/${ACTIVE_VMID}.fw"
      fi
      pct destroy "${ACTIVE_VMID}" --purge >/dev/null 2>&1 || true
    fi
    CT_CREATED_BY_RUN=0
    CT_CREATING=0
  fi
}

cleanup_on_signal() {
  local exit_code=$?
  trap - INT TERM
  rollback_container
  exit "${exit_code}"
}

start_and_provision_container() {
  log_info "Iniciando contenedor LXC ${ACTIVE_VMID}..."
  pct start "${ACTIVE_VMID}" || return 1
  wait_for_container_ready "${ACTIVE_VMID}" || return 1
  apply_root_password_stdin "${ACTIVE_VMID}" || return 1
  provision_container "${ACTIVE_VMID}" || return 1
  verify_runner_health "${ACTIVE_VMID}" || return 1
}

destroy_container() {
  if [[ "${VMID}" == "auto" ]]; then
    log_error "El subcomando ${ACTION} requiere un VMID explícito (no auto)."
    return 1
  fi

  local lock_fd status_out
  ensure_lock_dir || return 1
  exec {lock_fd}>"${LOCK_DIR}/vmid.lock"
  flock -x "${lock_fd}"

  if ! status_out="$(pct status "${VMID}" 2>/dev/null)"; then
    log_info "El contenedor LXC ${VMID} no existe; nada que eliminar."
    flock -u "${lock_fd}"
    exec {lock_fd}>&-
    return 0
  fi

  log_info "Destruyendo contenedor LXC ${VMID}..."
  if [[ "${status_out}" == *"status: running"* ]]; then
    unregister_runner_best_effort "${VMID}"
    pct stop "${VMID}"
  fi
  rm -f -- "${PVE_ETC_DIR}/firewall/${VMID}.fw"
  pct destroy "${VMID}" --purge

  flock -u "${lock_fd}"
  exec {lock_fd}>&-
  log_info "Contenedor LXC ${VMID} eliminado correctamente."
}

run_create_flow() {
  CT_CREATING=0
  CT_CREATED_BY_RUN=0
  RUNNER_REGISTERED=0
  FW_CREATED_BY_RUN=0
  ACTIVE_VMID=""

  trap cleanup_on_signal INT TERM

  local rc=0
  if ! check_storage_backend ||
    ! ensure_template ||
    ! create_container ||
    ! start_and_provision_container; then
    rc=1
    rollback_container
  fi

  trap - INT TERM
  if [[ "${rc}" -ne 0 ]]; then
    return "${rc}"
  fi

  log_info "Duración: ${SECONDS} segundos."
  log_info "Proceso Finalizado."
}

main() {
  set -Eeuo pipefail
  shopt -s inherit_errexit 2>/dev/null || true
  SECONDS=0
  ensure_sbin_in_path

  local parse_rc=0
  parse_args "$@" || parse_rc=$?
  if [[ "${parse_rc}" -eq 2 ]]; then
    return 0
  elif [[ "${parse_rc}" -ne 0 ]]; then
    return "${parse_rc}"
  fi

  if [[ "${VALIDATE_ONLY}" -eq 1 ]]; then
    check_env_file_security 0 || return 1
    parse_env_file || return 1
    validate_config || return 1
    log_info "Configuración válida (${ENV_FILE})."
    return 0
  fi

  check_root || return 1
  check_dependencies || return 1
  check_env_file_security 1 || return 1
  parse_env_file || return 1
  validate_config || return 1

  case "${ACTION}" in
    create)
      run_create_flow || return 1
      ;;
    destroy)
      destroy_container || return 1
      ;;
    recreate)
      destroy_container || return 1
      run_create_flow || return 1
      ;;
  esac
}
