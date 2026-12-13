# Estrategia de Pruebas y Calidad (`TESTING.md`)

Todas las validaciones estáticas, pruebas unitarias y pruebas de integración se ejecutan estrictamente en contenedores Docker efímeros y sin privilegios (**Rule Zero**: `--rm --restart=no --cap-drop=ALL --security-opt no-new-privileges:true`, usuario no-root `QA_UID:QA_GID`).

## Niveles de Verificación

### Nivel 1A — Linting, Formato y Pruebas de Contrato BATS (`kcov >= 95%`, offline)

- **Imagen pinneada:** `sinfallas/base-bash-qa@sha256:9aa9aff39303b33268917378585f1706cfec079a02aaabc6bf29c8df2cd5059d`
- **Red:** `--network none` (hermético y reproducible sin acceso a internet).

```bash
# 1. Análisis estático (bash -n, ShellCheck con check-extra-masked-returns y shfmt -i 2 -ci)
make qa-lint

# 2. Pruebas unitarias/contrato BATS + cobertura kcov rootless >= 95.0%
make qa-unit

# 3. Pipeline completo local (equivalente a CI de PR)
make qa-ci
```

Suites cubiertas en `tests/bats/`:
- `01_cli_preflight.bats`: CLI (`--help`, `--version`, `--validate`, subcomandos, args extra), ejecución sin TTY/`TERM`, `PATH` mínimo sin `/usr/sbin`, errores en `stderr`, dependencias ausentes.
- `02_env_parser_validation.bats`: defensa RCE sin `source`/`eval`, CRLF, claves legadas/desconocidas, omisión de `CT_HOSTNAME`, placeholders, inyección de `,`/`../`/`-`, IP estática vs `dhcp`, validación ZFS/`lazytime`.
- `03_security_no_leak.bats`: rechazo de symlinks y permisos laxos (`0644`/`0664`), preservación byte-a-byte de caracteres especiales (`$`, `"`, `` ` ``, `\`), no-fuga de `CLAVE_ROOT`/`R_TOKEN` en `argv`/`stdout`/`stderr`, integridad SHA-512 de caché corrupta o manipulada.
- `04_lifecycle_concurrency.bats`: timeouts en `pct status`, tolerancia a `degraded` + verificación DNS, `flock` en directorio `0700`, colisión cluster-wide de `VMID` e IP, rollback protegido por `CT_CREATED_BY_RUN=1`, `--keep-on-error`, `destroy`/`recreate`, firewall `/etc/pve/firewall/<VMID>.fw` y smoke-check.
- `05_repo_hygiene.bats`: permisos ejecutables (`desechable` `+x`, `AUTHORS` `-x`), exclusión de `*.env` en `.gitignore` y sincronización 1:1 de variables entre `desechable`, `desechable.env.example` y `README.md`.
- `06_remote_provisioning.bats`: cobertura real del aprovisionador remoto `src/provision_lxc.sh` (deb822 + huella GPG, fallback PPA, pinning APT, aislamiento `stdin`, aborto inmediato ante errores).

### Nivel 1B — Integración Real en Contenedor Ubuntu Efímero

Ejecuta el script remoto exacto `src/provision_lxc.sh` dentro de un contenedor Ubuntu real (sin mockear Bash ni el flujo de redirecciones/pipes):

```bash
make qa-integration-ubuntu
```

Valida:
1. Que un fallo inyectado en un paso intermedio (`debconf-set-selections` o `inicio -i instalar`) **aborta inmediatamente con exit != 0** (regresión `v1.0.3` cubierta).
2. Que `R_TOKEN` con `$VAR`, `"`, `` ` `` y `\` viaja por `stdin`, no es consumido por `apt-get` (`< /dev/null`) y llega byte-a-byte intacto a `inicio -g register`.
3. Que se generan correctamente `/etc/apt/preferences.d/sinfallas-stuff.pref` (`Pin-Priority: -1` por defecto y `500` solo para `precicd`/`apt-fast`) y `debconf-set-selections`.

### Nivel 2 — E2E Real en Proxmox VE (Ramas Protegidas / Manual)

Definido en `.github/workflows/e2e-proxmox.yml` (nunca disparado por PRs externos no confiables). Requiere un runner self-hosted aislado con nodo/VM Proxmox VE y verifica:
- Storages `local-lvm` y `local-zfs`.
- IP estática y `DIRECCION_IP="dhcp"` + `VMID="auto"`.
- Lanzamiento concurrente dual validando `flock`.
- Aserción en vivo de no-fuga de secretos en `/proc/*/cmdline`.
- Fallo inyectado + rollback sin LXC huérfanos y `destroy`.

## Limpieza de Caches

```bash
make qa-clean
```
