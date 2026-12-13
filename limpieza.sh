#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 Jesus Palencia <sinfallas@gmail.com> (Creado en Tecno Consultores)
# Propósito: Script de limpieza y purga profunda para el entorno QA Bash (Estándar 11X)
# Erradica bloqueos de permisos generados por Docker (UID 0 / UID 10001 / UID no-coincidente) sin requerir sudo mediante Alpine efímero.

export LC_ALL=C
set -Eeuo pipefail
shopt -s inherit_errexit

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

QUIET=false
INCLUDE_REPORTS=false
DEEP_PRUNE=false
DOCKER_PRUNE=false
PRUNE_YES=false
for arg in "$@"; do
  case "${arg}" in
    -h | --help)
      echo "Uso: ./limpieza.sh [-q|--quiet] [--include-reports] [--deep] [--docker-prune] [-y|--yes]"
      exit 0
      ;;
    -q | --quiet) QUIET=true ;;
    --include-reports) INCLUDE_REPORTS=true ;;
    --deep)
      DEEP_PRUNE=true
      INCLUDE_REPORTS=true
      ;;
    --docker-prune) DOCKER_PRUNE=true ;;
    -y | --yes) PRUNE_YES=true ;;
    *)
      echo "❌ ERROR: Opción no reconocida en limpieza.sh: ${arg}" >&2
      exit 1
      ;;
  esac
done
if [ "${DOCKER_PRUNE}" = true ]; then
  if [ "${PRUNE_YES}" != true ]; then
    echo "❌ [Clean 11X] --docker-prune rechazado: añade -y|--yes para confirmar la poda Docker." >&2
    exit 1
  fi
  DEEP_PRUNE=true
  INCLUDE_REPORTS=true
fi

if command -v docker >/dev/null 2>&1; then
  down_flags=(--remove-orphans)
  if [ "${DEEP_PRUNE}" = true ]; then
    down_flags+=(-v)
  fi
  docker compose --profile "*" -f docker-compose.qa.yml down "${down_flags[@]}" >/dev/null 2>&1 ||
    docker compose -f docker-compose.qa.yml down "${down_flags[@]}" >/dev/null 2>&1 || true
fi

CURRENT_UID="$(id -u)"
CURRENT_GID="$(id -g)"
tmp_base="${TMPDIR:-/tmp}"
rm -rf "${tmp_base}/qa-11x-last-failure.json" /tmp/qa-11x-last-failure.json \
  "${tmp_base}/qa11x-certify."* /tmp/qa11x-certify.* 2>/dev/null || true
find "${tmp_base}" -maxdepth 1 -user "${CURRENT_UID}" \( -name 'qa-11x-last-failure.json' -o -name 'qa11x-certify.*' \) -exec rm -rf {} + 2>/dev/null || true

rm -f ./ACTIVE_TASK.md dependency-reduced-pom.xml .task_scratchpad.md .agents/*.scratchpad.md 2>/dev/null || true
rm -rf .bats-battery/ .trivycache karate.jar karate-*.jar .agents/tmp/ 2>/dev/null || true

if [ "${INCLUDE_REPORTS}" = true ]; then
  rm -f ./*.log trivy-results* sbom.cyclonedx.json sbom-*.cdx.json cbom.cyclonedx.json cbom-*.cdx.json \
    zap-report.html zap-report.json release-readiness.json release-readiness.md qa-11x-last-failure.json 2>/dev/null || true
  rm -rf coverage_report/ target/ test/target/ allure-results/ allure-report/ .allure/ reports/ .agents/artifacts/ 2>/dev/null || true
fi

if [ -d "graphify-out" ]; then
  find graphify-out/ -mindepth 1 -maxdepth 1 ! -name 'GRAPH_REPORT.md' ! -name 'graph.html' ! -name 'graph.json' ! -name 'manifest.json' -exec rm -rf {} + 2>/dev/null || true
fi

find . \( -name ".git" -o -name "node_modules" -o -name ".venv" -o -name "venv" -o -name "vendor" \) -prune \
  -o -type f \( -name ".DS_Store" -o -name "._*" -o -name "Thumbs.db" -o -name "ehthumbs.db" -o -name "Desktop.ini" -o -name "*.swp" -o -name "*.swo" -o -name "*.swn" -o -name "*~" -o -name ".#*" -o -name "#*#" -o -name "*.orig" -o -name "*.rej" \) -exec rm -f {} + 2>/dev/null || true

if command -v docker >/dev/null 2>&1; then
  docker run --rm --network none --restart=no --security-opt=no-new-privileges:true \
    --cap-drop=ALL --cap-add=CHOWN --cap-add=FOWNER --cap-add=DAC_OVERRIDE \
    --cpus=1.0 --memory=256m --pids-limit=64 \
    -v "${SCRIPT_DIR}:/work" alpine:3.21@sha256:bc21487101ae47172509130ee1092cc273a831968d64b617776d1f69c81e42ab sh -c '
    rm -rf /work/.bats-battery /work/.trivycache /work/karate.jar /work/karate-*.jar /work/.agents/tmp 2>/dev/null || true
    if [ "$4" = "true" ]; then
      rm -rf /work/coverage_report /work/target /work/test/target /work/allure-results /work/allure-report /work/.allure /work/reports /work/.agents/artifacts \
        /work/coverage.xml /work/junit.xml /work/trivy-results* /work/sbom.cyclonedx.json /work/sbom-*.cdx.json /work/cbom.cyclonedx.json /work/cbom-*.cdx.json \
        /work/zap-report.html /work/zap-report.json /work/release-readiness.json /work/release-readiness.md /work/qa-11x-last-failure.json /work/*.log 2>/dev/null || true
    fi
    if [ "$3" = "true" ]; then
      rm -rf /work/node_modules /work/.venv /work/venv /work/dist /work/prometheus_data \
        /work/.agents/backups /work/.agents/proposals /work/.agents/.qa-evidence.json \
        /work/.agents/.cache/coverage /work/.agents/.cache/sarif 2>/dev/null || true
    fi
    find /work \( -name ".git" -o -name "node_modules" -o -name ".venv" -o -name "venv" \) -prune -o -type f \( -name ".DS_Store" -o -name "Thumbs.db" -o -name "*.swp" -o -name "*.swo" -o -name "*~" -o -name "*.orig" -o -name "*.rej" \) -exec rm -f {} + 2>/dev/null || true
    chown -hR "$1:$2" /work/scripts /work/test /work/docs 2>/dev/null || true
    find /work \( -name ".git" -o -name "node_modules" -o -name ".venv" -o -name "venv" -o -name "vendor" \) -prune -o \( -user 0 -o -user 10001 -o ! -user "$1" -o ! -group "$2" \) -exec chown -h "$1:$2" {} + 2>/dev/null || true
  ' _ "${CURRENT_UID}" "${CURRENT_GID}" "${DEEP_PRUNE}" "${INCLUDE_REPORTS}" >/dev/null 2>&1 || true
fi

if [ "${DEEP_PRUNE}" = true ]; then
  rm -rf node_modules .venv venv dist/ reports/ prometheus_data/ .agents/backups .agents/proposals .agents/.qa-evidence.json .agents/.cache/coverage .agents/.cache/sarif 2>/dev/null || true
  find . \( -name ".git" -o -name "node_modules" -o -name ".venv" -o -name "venv" -o -name "vendor" \) -prune \
    -o -type f \( -name "*.11x-backup" -o -name "*.11x-incoming" \) -exec rm -f {} + 2>/dev/null || true
  for bak_dir in .agents scripts; do
    if [ -d "${bak_dir}" ] && [ ! -L "${bak_dir}" ]; then
      find "${bak_dir}" -type f -name "*.bak" -exec rm -f {} + 2>/dev/null || true
    fi
  done
fi

if [ "${DOCKER_PRUNE}" = true ] && command -v docker >/dev/null 2>&1; then
  docker compose --profile "*" -f docker-compose.qa.yml down -v --rmi local --remove-orphans >/dev/null 2>&1 ||
    docker compose -f docker-compose.qa.yml down -v --rmi local --remove-orphans >/dev/null 2>&1 || true
fi

if [ -f "${SCRIPT_DIR}/.agents/limpieza.local.sh" ] && [ ! -L "${SCRIPT_DIR}/.agents/limpieza.local.sh" ]; then
  # shellcheck source=/dev/null
  . "${SCRIPT_DIR}/.agents/limpieza.local.sh"
fi

if [ "${QUIET}" = false ]; then
  echo "✔ [Clean Bash 11X] Contenedores, cachés y permisos saneados (UID ${CURRENT_UID}:${CURRENT_GID})."
fi
exit 0
