# Creador de Entornos Desechables LXC en Proxmox

Este repositorio proporciona el script automatizado [desechable](desechable) en Bash para crear, endurecer, validar y destruir contenedores LXC desechables en **Proxmox VE** de forma rápida, reproducible y desatendida (apto para SSH no interactivo, `cron`, Ansible y CI/CD).

## Características (`v2.0.0`)

- **Parser `.env` estrictamente literal:** carga configuraciones sin `source` ni `eval`, exige permisos `root:root` `0600`/`0400` en ejecución real, rechaza enlaces simbólicos, normaliza CRLF y valida cada variable antes de mutar recursos.
- **Ciclo de vida completo y transaccional:** subcomandos `create`, `destroy`, `recreate` y `--validate`; prevalidación cluster-wide de `VMID` e IP; serialización concurrente con `flock` en `/run/desechable/` (`0700 root:root`); y `trap` de rollback seguro (protegido contra borrado de contenedores preexistentes) más flag `--keep-on-error`.
- **Integridad de plantillas y compatibilidad de almacenamiento:** resuelve la ruta real mediante `pvesm path`, verifica **SHA-512** (contra `TEMPLATE_SHA512` o `aplinfo.dat`), valida soporte `rootdir` y adapta `mountoptions` automáticamente para **ZFS** (omitiendo `lazytime`).
- **Aprovisionamiento remoto endurecido:** ejecuta el bloque interno con `set -euo pipefail`, comillas simples (sin doble expansión ni inyección), entrega de `R_TOKEN` y `CLAVE_ROOT` por `stdin` (nunca en `argv` del host), `apt_preferences` restringido a `precicd`/`apt-fast` (con soporte deb822 + huella GPG) y smoke-check final.
- **Aislamiento de red y límites de recursos:** exige `NET_BRIDGE` explícito, soporta VLAN (`NET_VLAN`), `dhcp`, límite `lxc.cgroup2.pids.max` (`PIDS_MAX`), `CPU_LIMIT`, `NET_RATE` y generación automática de perfil `/etc/pve/firewall/<VMID>.fw` con política `IN/OUT DROP` y egreso mínimo.

## Requisitos Previos

- Un nodo o clúster **Proxmox VE** con los binarios `pct`, `pveam`, `pvesm`, `pvesh`, `flock`, `sha512sum`, `base64` y `awk`.
- Privilegios de **root** en el host Proxmox para `create`/`destroy`/`recreate` (`--help`, `--version` y `--validate` no requieren root).
- **Conectividad a internet en el host Proxmox** para descargar plantillas desde `pveam`.
- **Conectividad DNS y HTTPS/HTTP saliente dentro del propio contenedor LXC** hacia los repositorios de Ubuntu, Launchpad (`ppa:sinfallas/stuff`) y `R_URL` (GitLab).
- **Plantilla Ubuntu compatible** con el PPA `ppa:sinfallas/stuff` y el paquete externo `precicd` (que provee el binario `inicio` invocado con `inicio -i instalar` e `inicio -g register`).

> **Nota de seguridad sobre aislamiento CI/CD (`nesting=1` vs KVM):** En contenedores LXC sin privilegios (`--unprivileged 1`) basados en Ubuntu `26.04` con `systemd` y cargas Docker-in-LXC, `FEATURES_NESTING="1"` es un requisito funcional. Debido a que LXC comparte kernel con el hipervisor, **este script está orientado a runners de confianza** aislados por red/firewall; para ejecutar pipelines de terceros no confiables, utilice máquinas virtuales **KVM**.
>
> **Limitación externa conocida (`inicio -g register`):** `desechable` elimina la exposición de `CLAVE_ROOT` y `R_TOKEN` en el `cmdline` del host durante `pct create` y `apt-get`, pero mientras el binario externo `inicio` (paquete `precicd`) reciba el token como argumento posicional, existirá una breve ventana de visibilidad en `/proc/<pid>/cmdline` durante el registro.

## Instalación y Uso

1. **Clona el repositorio** en tu nodo Proxmox:
   ```bash
   git clone https://github.com/sinfallas/entorno-desechable.git
   cd entorno-desechable
   ```
2. **Crea tu configuración desde la plantilla** (nunca edites ni subas archivos `*.env` a Git):
   ```bash
   cp desechable.env.example entorno.env
   chown root:root entorno.env
   chmod 0600 entorno.env
   ```
3. **Valida la configuración sin tocar Proxmox:**
   ```bash
   ./desechable --validate ./entorno.env
   ```
4. **Crea, recrea o destruye el entorno desechable:**
   ```bash
   # Crear (subcomando por defecto)
   ./desechable create ./entorno.env
   # También compatible con forma abreviada:
   ./desechable ./entorno.env

   # Crear manteniendo el CT detenido si falla el aprovisionamiento (depuración segura)
   ./desechable create --keep-on-error ./entorno.env

   # Destruir contenedor, desregistrar runner y limpiar firewall
   ./desechable destroy ./entorno.env

   # Recrear desde cero
   ./desechable recreate ./entorno.env
   ```

## Contrato de Variables (`.env`)

| Variable | Tipo / Unidad | Obligatoria | Por defecto | Descripción |
| :--- | :--- | :---: | :--- | :--- |
| `VMID` | Entero `>= 100` o `auto` | Sí | — | ID único del LXC en el clúster (`destroy`/`recreate` exigen entero explícito). |
| `TEMPLATE_STORAGE` | Storage ID Proxmox | No | `local` | Storage donde reside/se descarga la plantilla `vztmpl`. |
| `TEMPLATE_FILE` | Basename `.tar.{zst,gz,xz}` | Sí | — | Nombre exacto de la plantilla (sin `/`, `..` ni `-` inicial). |
| `TEMPLATE_SHA512` | Hex 128 chars | No | `""` | SHA-512 explícito de la plantilla; vacío consulta `aplinfo.dat`. |
| `CT_HOSTNAME` | Hostname RFC 1123 | Sí | — | Hostname del contenedor (sustituye `HOSTNAME` de `v1.x`). |
| `SSH_PUBLIC_KEYS` | Ruta archivo legible | Condicional | `""` | Archivo de llaves públicas SSH (`--ssh-public-keys`); preferido sobre contraseña. |
| `CLAVE_ROOT` | Cadena `>= 12` chars sin `:` | Condicional | `""` | Contraseña `root` aplicada por `stdin` (`chpasswd`); al menos `SSH_PUBLIC_KEYS` o `CLAVE_ROOT` es obligatoria. |
| `NET_BRIDGE` | Nombre de bridge | Sí | — | Bridge Proxmox (ej. `vmbr1`); sin fallback silencioso a `vmbr0`. |
| `NET_VLAN` | Entero `1..4094` | No | `""` | Etiqueta VLAN 802.1Q opcional (`tag=`). |
| `NET_FIREWALL` | `0` o `1` | No | `1` | Activa firewall en `eth0` y genera `/etc/pve/firewall/<VMID>.fw` (bloquea RFC1918). |
| `NET_RATE` | Número MB/s | No | `""` | Límite de tasa de red opcional (`rate=`). |
| `FW_ALLOW_OUT` | Lista IPv4/CIDR (espacios) | No | `""` | Destinos internos permitidos en egreso TCP/443 antes de bloquear RFC1918 (ej. GitLab local). |
| `DIRECCION_IP` | IPv4/CIDR o `dhcp` | Sí | — | Dirección IP del LXC; con `dhcp` se omite `gw=`. |
| `PUERTA_ENLACE` | IPv4 | Si IP estática | `""` | Gateway IPv4 (no usar con `dhcp`). |
| `SERVIDOR_DNS` | IPv4 | Si IP estática | `""` | Servidor DNS para `--nameserver` y regla de firewall UDP/TCP 53. |
| `MEMORIA_RAM` | Entero MB (`>= 256`) | Sí | — | Memoria RAM asignada al LXC. |
| `MEMORIA_SWAP` | Entero MB (`>= 0`) | Sí | — | Memoria swap asignada al LXC. |
| `CORES` | Entero (`>= 1`) | Sí | — | Número de vCPUs asignados. |
| `CPU_LIMIT` | Número (`> 0`) | No | `""` | Límite opcional `--cpulimit`. |
| `PIDS_MAX` | Entero (`>= 64`) | No | `512` | Límite `lxc.cgroup2.pids.max` contra fork-bombs. |
| `DISCO` | Entero GB (`>= 4`) | Sí | — | Tamaño del disco `rootfs`. |
| `DONDE` | Storage ID Proxmox | Sí | — | Storage con contenido `rootdir` activo (ej. `local-lvm`, `local-zfs`). |
| `MOUNT_OPTIONS` | Opciones sin comas | No | Auto | Vacío usa `noatime;lazytime` (ext4/lvm) o `noatime` (ZFS). |
| `FEATURES_NESTING` | `0` o `1` | No | `1` | Activa `nesting` (necesario para Ubuntu `26.04` systemd/CI). |
| `FEATURES_KEYCTL` | `0` o `1` | No | `1` | Activa `keyctl` para contenedores anidados. |
| `PPA_GPG_FINGERPRINT` | Hex 40 chars (SHA-1) | No | `""` | Si se define, configura `ppa:sinfallas/stuff` vía deb822 + verificación de huella GPG. |
| `PRECICD_VERSION` | Versión Debian | No | `""` | Fija versión exacta del paquete `precicd`. |
| `APT_FAST_VERSION` | Versión Debian | No | `""` | Fija versión exacta del paquete `apt-fast`. |
| `APPLY_SECURITY_UPDATES` | `0` o `1` | No | `0` | `1` ejecuta `apt-get upgrade` no interactivo al aprovisionar. |
| `START_TIMEOUT` | Segundos (`>= 5`) | No | `60` | Tiempo máximo esperando estado `status: running`. |
| `NETWORK_TIMEOUT` | Segundos (`>= 5`) | No | `60` | Tiempo máximo esperando `systemd` (`running`/`degraded`) y resolución DNS. |
| `R_NOMBRE` | Cadena no vacía | Sí | — | Nombre del runner en la plataforma CI/CD. |
| `R_URL` | URL `https://...` | Sí | — | URL del servidor GitLab/CI. |
| `R_TOKEN` | Cadena no vacía | Sí | — | Token de registro (rechaza `proyectotoken` y saltos de línea). |
| `R_TAGS` | Cadena no vacía | Sí | — | Etiquetas del runner. |

## Guía de Migración (`v1.0.2` / `v1.0.3` → `v2.0.0`)

1. **Desde `v1.0.2`:** las claves en minúsculas (`nombretemplate`, `cores`, `disco`, `donde`, `rnombre`, `rurl`, `rtoken`, `rtags`) fueron reemplazadas en `v1.0.3` por sus equivalentes en mayúsculas (`TEMPLATE_FILE`, `CORES`, `DISCO`, `DONDE`, `R_*`).
2. **Desde `v1.0.3` → `v2.0.0`:**
   - Copie `desechable.env.example` a un archivo local ignorado por Git (ej. `entorno.env`) y aplique `chown root:root && chmod 0600`.
   - **Elimine `PLANTILLA`** (ya no se evalúa `${TEMPLATE_FILE}`); defina `TEMPLATE_STORAGE="local"` y `TEMPLATE_FILE`.
   - **Renombre `HOSTNAME`** a **`CT_HOSTNAME`**.
   - **Añada `NET_BRIDGE`** (ej. `NET_BRIDGE="vmbr1"` o su bridge aislado) y revise `NET_FIREWALL="1"` / `FW_ALLOW_OUT`.
   - Cambie `DONDE="local"` por un storage `rootdir` válido (ej. `local-lvm` o `local-zfs`).
   - Reemplace `CLAVE_ROOT` por `SSH_PUBLIC_KEYS` o una contraseña `>= 12` caracteres sin `:`.
   - Valide con `./desechable --validate ./entorno.env` antes de ejecutar en Proxmox.

## Pruebas y Calidad

Consulte [TESTING.md](TESTING.md) para ejecutar linting (`make qa-lint`), pruebas unitarias BATS con cobertura `kcov >= 95%` (`make qa-unit`) y la prueba real de aprovisionamiento en contenedor Ubuntu (`make qa-integration-ubuntu`), todo dentro de contenedores Docker efímeros no-root.

## Seguridad

Consulte [SECURITY.md](SECURITY.md) para el modelo de amenazas, hardening de red/credenciales y reporte de vulnerabilidades.
