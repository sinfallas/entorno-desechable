# Changelog

Todos los cambios notables en este proyecto se documentan en este archivo siguiendo [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/) y [Versionado Semántico](https://semver.org/lang/es/).

## [Unreleased]

## [2.0.0] - 2026-12-13

### Cambios Incompatibles (Breaking Changes)
- Eliminado `source "$ARCHIVO_ENV"` en favor de un parser estrictamente literal sin evaluación de shell (`CONS-01`). Ya no se evalúa `PLANTILLA="local:vztmpl/${TEMPLATE_FILE}"`; use `TEMPLATE_STORAGE` + `TEMPLATE_FILE` (`CONS-07`).
- Renombrada la variable `HOSTNAME` a `CT_HOSTNAME` para evitar colisión con la variable automática de GNU Bash que anulaba `set -u` (`CONS-13`).
- Eliminado `desechable.env` del control de versiones y sustituido por `desechable.env.example` + reglas `*.env` en `.gitignore` (`CONS-04`).
- Retirado el valor fijo `bridge=vmbr0` + `firewall=0`; ahora `NET_BRIDGE` es obligatorio y `NET_FIREWALL="1"` está activo por defecto generando `/etc/pve/firewall/<VMID>.fw` (`CONS-05`).
- En ejecución privilegiada, el archivo `.env` debe ser archivo regular no-symlink con propietario `root:root` y permisos `0600` o `0400` (`CONS-01`).

### Seguridad
- Remediada ejecución arbitraria de código como `root` en el hipervisor Proxmox al cargar `.env` antes de verificar `EUID`, con búsqueda en `$PATH` y aceptación de symlinks (`CONS-01`).
- Eliminada doble expansión e inyección de comandos en `pct exec -- bash -c` pasando el script remoto en comillas simples y alimentando `R_TOKEN` por `stdin` con `< /dev/null` en comandos internos (`CONS-03`).
- Eliminada exposición de `CLAVE_ROOT` y `R_TOKEN` en `argv`/`/proc/<pid>/cmdline` del host: soporte de `--ssh-public-keys` y `chpasswd` vía `stdin`, rechazo de placeholders y contraseñas débiles (`CONS-04`).
- Hardening LXC: perfil automático de firewall (`IN/OUT DROP`, bloqueo RFC1918, `FW_ALLOW_OUT`), límite `lxc.cgroup2.pids.max` (`PIDS_MAX`), `CPU_LIMIT`, `NET_RATE` y `NET_VLAN` (`CONS-05`).
- Hardening de cadena de suministro: soporte deb822 con verificación de huella GPG (`PPA_GPG_FINGERPRINT`), `apt_preferences` restringido a `precicd`/`apt-fast`, pinning opcional de versiones y verificación SHA-512 de plantillas preexistentes en caché (`CONS-06`).
- Validación fail-fast con regex estrictas contra traversal (`../`), inyección de opciones (`-`) e inyección de propiedades Proxmox (`,`) (`CONS-07`).

### Añadido
- Subcomandos de ciclo de vida `create`, `destroy`, `recreate`, opción `--validate` (sin root), `--keep-on-error`, `-h/--help` y `-V/--version` (`CONS-08`, `CONS-13`).
- Rollback transaccional por etapas (`trap ... ERR INT TERM`) con guarda `CT_CREATED_BY_RUN=1` para no destruir contenedores preexistentes y desregistro best-effort del runner (`CONS-08`).
- Serialización concurrente mediante `flock` en `/run/desechable/` (`0700 root:root`), soporte `VMID="auto"` atómico, `DIRECCION_IP="dhcp"` y chequeo cluster-wide de `VMID` e IP estática (`CONS-12`).
- Detección automática de backend de storage (`pvesm status --content rootdir`), omitiendo `lazytime` en ZFS, y verificación de existencia real de plantilla vía `[[ -f "$(pvesm path ...)" ]]` (`CONS-07`).
- Esperas acotadas por `START_TIMEOUT` y `NETWORK_TIMEOUT` tolerando `running|degraded` en LXC unprivileged + comprobación real de DNS y smoke-check post-registro (`CONS-09`, `CONS-13`).
- Suite BATS + cobertura `kcov >= 95%` en Docker efímero no-root (`docker-compose.qa.yml`, `Makefile`), prueba de integración real en contenedor Ubuntu y workflows GitHub Actions (`ci.yml`, `e2e-proxmox.yml`) (`CONS-11`).
- Documentación completa de contrato `.env`, guía de migración, `TESTING.md`, `SECURITY.md` y cabecera completa GPL-2.0 (`CONS-13`, `CONS-14`).

### Corregido
- Corregida regresión silenciosa de `v1.0.3` activando `set -euo pipefail` y `apt-get` no interactivo dentro del shell remoto `pct exec` (`CONS-02`).
- Eliminado `clear` para soportar ejecuciones desatendidas sin TTY ni `TERM` (`CONS-10`).
- Corregidos `export LC_ALL=C`, inclusión de `/usr/sbin` en `PATH`, redirección de errores a `stderr`, `IFS=$'\n\t'` y permisos invertidos en Git (`desechable` `100755`, `AUTHORS` `100644`) (`CONS-13`, `CONS-14`).

### Eliminado
- Retirado el archivo `changelog` autogenerado desde `git log` en favor de este `CHANGELOG.md` curado (`CONS-14`).

## [1.0.3] - 2026-09-03

### Cambiado
- *(Documentado retroactivamente)* Renombrado incompatible de variables `.env` a mayúsculas (`TEMPLATE_FILE`, `CORES`, `DISCO`, `DONDE`, `R_NOMBRE`, `R_URL`, `R_TOKEN`, `R_TAGS`).
- Unificación de comandos `pct exec` en un bloque único `bash -c` (introdujo la regresión de manejo de errores corregida en `2.0.0`).

## [1.0.2] - 2026-09-01

### Cambiado
- Mejoras de formato y claridad en `README.md`.

## [1.0.1] - 2026-09-01

### Cambiado
- Actualización de valores de ejemplo en `desechable.env` y manejo de errores en descarga y creación.

## [1.0.0] - 2026-08-31

### Añadido
- Versión inicial del script `desechable`, plantilla `desechable.env`, `README.md`, `AUTHORS` y `LICENSE` (GPL-2.0).
