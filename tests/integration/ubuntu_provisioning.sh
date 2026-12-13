#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Nivel 1B — Prueba real del bloque de aprovisionamiento remoto generado por desechable.
# Ejecuta exactamente src/provision_lxc.sh dentro de un contenedor Linux efímero
# validando set -euo pipefail ante fallos intermedios, aislamiento de stdin (< /dev/null),
# preservación byte-a-byte de R_TOKEN con caracteres especiales y deb822 + pinning APT.

# shellcheck enable=check-extra-masked-returns
set -Eeuo pipefail
shopt -s inherit_errexit 2>/dev/null || true

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROVISION_SCRIPT="${REPO_ROOT}/src/provision_lxc.sh"
ENCODED_SCRIPT="$(base64 -w 0 <"${PROVISION_SCRIPT}")"
WORK_DIR="$(mktemp -d /tmp/desechable-int.XXXXXX)"
trap 'rm -rf -- "${WORK_DIR}"' EXIT

run_remote_payload() {
  env -u BASH_ENV bash -c 'set -euo pipefail; p="$(printf "%s" "$1" | base64 -d)"; shift; exec bash -c "${p}" _ "$@"' _ "${ENCODED_SCRIPT}" "$@"
}

setup_sandbox() {
  local name="$1"
  local sdir="${WORK_DIR}/${name}"
  local bin_dir="${sdir}/bin"
  local root_dir="${sdir}/root"
  local log_file="${sdir}/calls.log"
  local reg_args="${sdir}/register-args.txt"

  mkdir -p "${bin_dir}" "${root_dir}/etc" "${root_dir}/etc/apt/sources.list.d" "${root_dir}/etc/apt/preferences.d" "${root_dir}/usr/share/keyrings"
  printf 'VERSION_CODENAME=resolute\n' >"${root_dir}/etc/os-release"
  : >"${log_file}"

  cat >"${bin_dir}/apt-get" <<EOF
#!/usr/bin/env bash
# Probar explícitamente que stdin está cerrado (/dev/null) y no roba R_TOKEN
if IFS= read -r -t 0.1 leaked; then
  echo "ERROR: apt-get leyó datos de stdin: \${leaked}" >&2
  exit 99
fi
printf 'apt-get %s\n' "\$*" >>"${log_file}"
EOF

  cat >"${bin_dir}/add-apt-repository" <<EOF
#!/usr/bin/env bash
if IFS= read -r -t 0.1 leaked; then
  echo "ERROR: add-apt-repository leyó datos de stdin" >&2
  exit 99
fi
printf 'add-apt-repository %s\n' "\$*" >>"${log_file}"
EOF

  cat >"${bin_dir}/debconf-set-selections" <<EOF
#!/usr/bin/env bash
cat >>"${sdir}/debconf.log"
if [[ "\${FAIL_DEBCONF:-0}" == "1" ]]; then
  exit 1
fi
EOF

  cat >"${bin_dir}/gpg" <<EOF
#!/usr/bin/env bash
printf 'gpg %s\n' "\$*" >>"${log_file}"
if [[ "\$*" == *"--fingerprint"* ]]; then
  printf 'fpr:::::::::%s:\n' "\${MOCK_GPG_FPR:-0123456789ABCDEF0123456789ABCDEF01234567}"
fi
EOF

  cat >"${bin_dir}/inicio" <<EOF
#!/usr/bin/env bash
printf 'inicio %s\n' "\$*" >>"${log_file}"
if [[ "\$1" == "-i" && "\${FAIL_INICIO_INSTALL:-0}" == "1" ]]; then
  exit 1
fi
if [[ "\$1" == "-g" && "\$2" == "register" ]]; then
  printf '%s\n' "\$3" "\$4" "\$5" "\$6" >"${reg_args}"
fi
EOF

  chmod +x "${bin_dir}/apt-get" "${bin_dir}/add-apt-repository" "${bin_dir}/debconf-set-selections" "${bin_dir}/gpg" "${bin_dir}/inicio"
  printf '%s' "${sdir}"
}

echo "[1/6] Verificando flujo feliz deb822 + huella GPG + pinning + R_TOKEN especial por stdin..."
S1="$(setup_sandbox "case1")"
SPECIAL_TOKEN='glrt-$1`id`"a\b!ok'
FPR="0123456789ABCDEF0123456789ABCDEF01234567"

printf '%s\n' "${SPECIAL_TOKEN}" | env \
  PATH="${S1}/bin:/usr/bin:/bin" \
  SYS_ROOT="${S1}/root" \
  MOCK_GPG_FPR="${FPR}" \
  bash "${PROVISION_SCRIPT}" "runner-1" "https://gitlab.example.com" "linux,docker" "${FPR}" "1.2.3" "1.9.10" "1"

# Verificar recepción byte-a-byte intacta de R_TOKEN
ACTUAL_TOKEN="$(sed -n '3p' "${S1}/register-args.txt")"
if [[ "${ACTUAL_TOKEN}" != "${SPECIAL_TOKEN}" ]]; then
  echo "FAIL: R_TOKEN alterado (esperado '${SPECIAL_TOKEN}', obtenido '${ACTUAL_TOKEN}')" >&2
  exit 1
fi
grep -Fq "Suites: resolute" "${S1}/root/etc/apt/sources.list.d/sinfallas-stuff.sources"
grep -Fq "Pin-Priority: -1" "${S1}/root/etc/apt/preferences.d/sinfallas-stuff.pref"
grep -Fq "Package: precicd apt-fast" "${S1}/root/etc/apt/preferences.d/sinfallas-stuff.pref"
grep -Fq "apt-fast=1.9.10 precicd=1.2.3" "${S1}/calls.log"
grep -Fq "upgrade" "${S1}/calls.log"

echo "[2/6] Verificando transporte base64 idéntico al de provision_container con R_TOKEN especial..."
S1B="$(setup_sandbox "case1b")"
printf '%s\n' "${SPECIAL_TOKEN}" | PATH="${S1B}/bin:/usr/bin:/bin" SYS_ROOT="${S1B}/root" MOCK_GPG_FPR="${FPR}" \
  run_remote_payload "runner-1b" "https://gitlab.example.com" "linux,docker" "${FPR}" "" "" "0"
ACTUAL_TOKEN_B="$(sed -n '3p' "${S1B}/register-args.txt")"
if [[ "${ACTUAL_TOKEN_B}" != "${SPECIAL_TOKEN}" ]]; then
  echo "FAIL: transporte base64 alteró R_TOKEN" >&2
  exit 1
fi

echo "[3/6] Verificando regresión v1.0.3: fallo en debconf-set-selections aborta antes de inicio -g register..."
S2="$(setup_sandbox "case2")"
if printf '%s\n' "tok-ok" | env PATH="${S2}/bin:/usr/bin:/bin" SYS_ROOT="${S2}/root" FAIL_DEBCONF=1 \
  bash "${PROVISION_SCRIPT}" "runner-2" "https://gitlab.example.com" "tags" "" "" "" "0" 2>/dev/null; then
  echo "FAIL: el aprovisionamiento debió abortar tras fallo en debconf-set-selections" >&2
  exit 1
fi
if [[ -f "${S2}/register-args.txt" ]]; then
  echo "FAIL: inicio -g register se ejecutó pese a fallo previo" >&2
  exit 1
fi

echo "[4/6] Verificando regresión v1.0.3: fallo en inicio -i instalar aborta antes de inicio -g register..."
S3="$(setup_sandbox "case3")"
if printf '%s\n' "tok-ok" | env PATH="${S3}/bin:/usr/bin:/bin" SYS_ROOT="${S3}/root" FAIL_INICIO_INSTALL=1 \
  bash "${PROVISION_SCRIPT}" "runner-3" "https://gitlab.example.com" "tags" "" "" "" "0" 2>/dev/null; then
  echo "FAIL: el aprovisionamiento debió abortar tras fallo en inicio -i instalar" >&2
  exit 1
fi
if [[ -f "${S3}/register-args.txt" ]]; then
  echo "FAIL: inicio -g register se ejecutó tras fallo en inicio -i instalar" >&2
  exit 1
fi

echo "[5/6] Verificando rechazo de huella GPG manipulada..."
S4="$(setup_sandbox "case4")"
if printf '%s\n' "tok-ok" | env PATH="${S4}/bin:/usr/bin:/bin" SYS_ROOT="${S4}/root" \
  MOCK_GPG_FPR="FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF" \
  bash "${PROVISION_SCRIPT}" "runner-4" "https://gitlab.example.com" "tags" "${FPR}" "" "" "0" 2>/dev/null; then
  echo "FAIL: huella GPG no coincidente debió abortar" >&2
  exit 1
fi

echo "[6/6] Verificando fallo controlado cuando el binario inicio está ausente..."
S5="$(setup_sandbox "case5")"
rm -f "${S5}/bin/inicio"
if printf '%s\n' "tok-ok" | env PATH="${S5}/bin:/usr/bin:/bin" SYS_ROOT="${S5}/root" \
  bash "${PROVISION_SCRIPT}" "runner-5" "https://gitlab.example.com" "tags" "" "" "" "0" 2>/dev/null; then
  echo "FAIL: ausencia del binario inicio debió abortar" >&2
  exit 1
fi

echo "OK: 6/6 escenarios reales de aprovisionamiento remoto superados."
