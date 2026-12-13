#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Script de aprovisionamiento interno ejecutado dentro del contenedor LXC.
# Recibe R_TOKEN exclusivamente por stdin; argumentos posicionales:
#   $1=R_NOMBRE $2=R_URL $3=R_TAGS $4=PPA_FPR $5=PRECICD_VER $6=APT_FAST_VER $7=APPLY_SEC

# shellcheck enable=check-extra-masked-returns
set -euo pipefail

IFS= read -r R_TOKEN
R_NOMBRE="$1"
R_URL="$2"
R_TAGS="$3"
PPA_FPR="$4"
PRECICD_VER="$5"
APT_FAST_VER="$6"
APPLY_SEC="$7"
ROOT_PREFIX="${SYS_ROOT:-}"

export DEBIAN_FRONTEND=noninteractive
APT_OPTS=(-yq -o DPkg::Lock::Timeout=60 -o 'Dpkg::Options::=--force-confdef' -o 'Dpkg::Options::=--force-confold')

apt-get "${APT_OPTS[@]}" update </dev/null
if [[ "${APPLY_SEC}" == "1" ]]; then
  apt-get "${APT_OPTS[@]}" upgrade </dev/null
fi

apt-get "${APT_OPTS[@]}" install ca-certificates curl gpg debconf-utils </dev/null

if [[ -n "${PPA_FPR}" ]]; then
  # shellcheck disable=SC1091
  source "${ROOT_PREFIX}/etc/os-release"
  install -d -m 0755 "${ROOT_PREFIX}/usr/share/keyrings" "${ROOT_PREFIX}/etc/apt/sources.list.d"
  gpg --batch --no-default-keyring --keyring "${ROOT_PREFIX}/usr/share/keyrings/sinfallas-stuff.gpg" \
    --keyserver hkps://keyserver.ubuntu.com --recv-keys "${PPA_FPR}" </dev/null
  gpg_out="$(gpg --no-default-keyring --keyring "${ROOT_PREFIX}/usr/share/keyrings/sinfallas-stuff.gpg" --with-colons --fingerprint)"
  ACTUAL_FPR="$(awk -F: '$1 == "fpr" { print toupper($10); exit }' <<<"${gpg_out}")"
  if [[ "${ACTUAL_FPR}" != "${PPA_FPR^^}" ]]; then
    echo "Error: huella GPG no coincide (esperado ${PPA_FPR^^}, obtenido ${ACTUAL_FPR})." >&2
    exit 1
  fi
  cat >"${ROOT_PREFIX}/etc/apt/sources.list.d/sinfallas-stuff.sources" <<SOURCES
Types: deb
URIs: https://ppa.launchpadcontent.net/sinfallas/stuff/ubuntu
Suites: ${VERSION_CODENAME}
Components: main
Signed-By: /usr/share/keyrings/sinfallas-stuff.gpg
SOURCES
else
  apt-get "${APT_OPTS[@]}" install software-properties-common </dev/null
  add-apt-repository -y -n ppa:sinfallas/stuff </dev/null
fi

install -d -m 0755 "${ROOT_PREFIX}/etc/apt/preferences.d"
cat >"${ROOT_PREFIX}/etc/apt/preferences.d/sinfallas-stuff.pref" <<'PREF'
Package: *
Pin: release o=LP-PPA-sinfallas-stuff
Pin-Priority: -1

Package: precicd apt-fast
Pin: release o=LP-PPA-sinfallas-stuff
Pin-Priority: 500
PREF

apt-get "${APT_OPTS[@]}" update </dev/null

debconf-set-selections <<'DEBCONF'
apt-fast apt-fast/aptmanager select apt
apt-fast apt-fast/maxdownloads string 10
apt-fast apt-fast/dlflag boolean true
DEBCONF

APT_FAST_PKG="apt-fast${APT_FAST_VER:+=${APT_FAST_VER}}"
PRECICD_PKG="precicd${PRECICD_VER:+=${PRECICD_VER}}"
apt-get "${APT_OPTS[@]}" install "${APT_FAST_PKG}" "${PRECICD_PKG}" </dev/null

if ! command -v inicio >/dev/null 2>&1; then
  echo "Error: el binario inicio no fue instalado por precicd." >&2
  exit 1
fi

inicio -i instalar </dev/null
inicio -g register "${R_NOMBRE}" "${R_URL}" "${R_TOKEN}" "${R_TAGS}" </dev/null
