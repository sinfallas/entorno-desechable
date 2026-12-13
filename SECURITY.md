# Política de Seguridad (`SECURITY.md`)

## Modelo de Amenazas y Controles Aplicados (`v2.0.0`)

`entorno-desechable` opera con privilegios de `root` en un hipervisor **Proxmox VE** para desplegar contenedores LXC sin privilegios (`--unprivileged 1`) que ejecutan runners CI/CD.

### Controles Obligatorios Implementados
1. **Eliminación de RCE en carga de `.env` (`CONS-01`):** `desechable` no utiliza `source` ni `eval`; parsea pares `CLAVE=VALOR` literalmente contra una lista blanca cerrada y exige archivo regular no-symlink propiedad de `root:root` con modo `0600` o `0400`.
2. **Defensa contra inyección de comandos y propiedades (`CONS-03`, `CONS-07`):** las variables se validan mediante expresiones regulares estrictas (prohibiendo `,`, `../`, prefijo `-` y saltos de línea). El bloque remoto `pct exec` se pasa entre comillas simples sin interpolación en el host.
3. **Protección de credenciales (`CONS-04`):** `CLAVE_ROOT` nunca se pasa en `--password` (se prioriza `--ssh-public-keys` y, si se usa contraseña, se aplica por `stdin` con `chpasswd`). `R_TOKEN` se entrega por `stdin` al subshell remoto y se rechazan valores placeholder.
4. **Aislamiento de red y límites (`CONS-05`):** `NET_BRIDGE` es obligatorio (evitando exponer `vmbr0` por defecto), `NET_FIREWALL="1"` genera `/etc/pve/firewall/<VMID>.fw` bloqueando tráfico lateral hacia redes privadas RFC1918/link-local y `PIDS_MAX` limita el número de procesos vía `lxc.cgroup2.pids.max`.
5. **Cadena de suministro (`CONS-06`):** verificación **SHA-512** de plantillas en caché antes de `pct create`, soporte deb822 con huella GPG verificada (`PPA_GPG_FINGERPRINT`), `apt_preferences` restringiendo `ppa:sinfallas/stuff` exclusivamente a `precicd` y `apt-fast`, y fijación opcional de versiones.
6. **Concurrencia segura (`CONS-12`):** los archivos de lock residen exclusivamente en `/run/desechable/` (`0700 root:root`), evitando vectores DoS en directorios compartidos `1777` (`/run/lock`).

### Límites de Confianza Conocidos
- **Kernel compartido en LXC (`nesting=1`):** necesario para `systemd` y cargas Docker-in-LXC en Ubuntu `26.04`. Para ejecutar código CI/CD no confiable o de terceros, utilice máquinas virtuales **KVM** dedicadas en lugar de LXC.
- **Contrato externo de `inicio` (`precicd`):** mientras `inicio -g register` acepte el token por argumento posicional dentro del contenedor, existirá una ventana breve de visibilidad en `/proc/<pid>/cmdline` durante la llamada de registro.

## Reporte Responsable de Vulnerabilidades

Si detectas una vulnerabilidad de seguridad:
1. **No** abras un issue público ni incluyas credenciales/tokens en reportes.
2. Contacta al mantenedor del repositorio de forma privada (`sinfallas@gmail.com`) incluyendo versión afectada, pasos mínimos de reproducción e impacto esperado.
3. Las correcciones de seguridad se publicarán con registro explícito en `CHANGELOG.md` y pruebas de regresión en `tests/bats/`.
