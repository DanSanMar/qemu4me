# AGENTS.md — qemu4me

## Estructura y verificación
- `qemu4me.sh` es toda la aplicación (~1600 líneas); el entrypoint es la llamada final `main_menu`. `scan.sh` está sin versionar y nadie lo llama: experimento suelto de `arp-scan`/`nmap`.
- No hay build, tests, linter, CI ni formateador. Verificación mínima: `bash -n qemu4me.sh`; la prueba real es abrir la TUI.
- `fzf` es obligatorio para todos los menús y confirmaciones; los nombres se piden con `read -rp`. Sin TTY/fzf el script se cuelga. `menu_fzf` pasa `--ansi` solo en el menú principal.
- Para mostrar ayuda en una confirmación, `confirm_action` acepta un tercer argumento con texto: lo escribe en un `mktemp` y lo pasa como `--preview` (patrón usado por `pcap_help_text` en las tres preguntas de PCAP).
- `set -uo pipefail` y `shopt -s nullglob`, SIN `-e` a propósito. Cuidado con `local a="$1" b="$a"`: en bash `b` toma el valor anterior de `a` (esto ya causó un bug real en `generate_vm_script`).

## Arranque y perfiles
- `check_base_dependencies` corre antes del menú y hace `sudo`: instala paquetes base, modprobe `tun`/`kvm`, `/etc/qemu/bridge.conf`, setuid de `qemu-bridge-helper` y `xhost`. `ensure_bridge_network` (libvirtd, `virbr0`, iptables/ufw, ip_forward) solo corre al crear VM de laboratorio/bridge o si ya existe una VM con ese perfil/red.
- El script avisa de no usarlo con `sudo` (rompe X11/Wayland y permisos de sockets) aunque internamente lo usa.
- Dos perfiles por VM: `general` (NAT, UEFI/TPM, expulsar ISO) y `lab` (bridge `virbr0`, BIOS, herramientas de pentest). El perfil es metadato, no un modo global; se edita desde `Editar Recursos`.
- Red: `nat` (con `hostfwd` generado), `bridge`, `none` y `lan` (puente a red física, con backup/restauración en `net-backup/`). `get_vm_ip_address` devuelve `10.0.2.15 (NAT)` para NAT y usa DHCP/ARP de `virbr0` en los demás modos.

## Modelo de datos (parte frágil)
- Cada VM tiene `~/.config/qemu4me/vms/<nombre>.conf` (metadatos) y `<nombre>.sh` (arranque). Claves en `META_KEYS`; se leen con `load_vm_meta`, se escriben con `save_vm_meta`, y el script se regenera **siempre** con `generate_vm_script` (crear/clonar/importar/editar/mover ISO). No parchees el `.sh` con `sed`: se perderá en la próxima regeneración.
- VMs antiguas sin `.conf` se migran desde el `.sh` con `migrate_meta_from_script` (mac, RAM, CPUs, ISO, red bridge, perfil lab).
- `hostfwd` sí se escribe ahora: `NEW_HOSTFWD` se pide en NAT y se guarda como pares `host:guest`; `generate_vm_script` lo convierte en `hostfwd=tcp::host-:guest`. `quick_access_menu` y la cabecera leen el `.conf`.
- `detect_accel()` sí se usa: se guarda en `META[ACCEL]` al crear y se incrusta en el script (KVM o TCG).
- `send_qmp_cmd` habla por el socket del **monitor humano** (`-monitor unix:...-monitor.sock`), no por el socket `-qmp`; envía `stop`, `cont`, `system_powerdown`, `pmemsave` (no JSON QMP), con `flock` sobre `<socket>.lock`.

## Rutas y operaciones peligrosas
- `config.conf` guarda `ISO_DIRS` (':' separadas), defaults y rutas OVMF/VirtIO; se carga en `main_menu`. `REAL_USER`/`REAL_HOME` se derivan de `SUDO_USER`; el buscador usa `REAL_HOME` + directorios fijos + `ISO_DIRS_CUSTOM`.
- `detect_ovmf` distingue OVMF partido (CODE+VARS, copia VARS por VM en `firmware/`) de `OVMF.fd` único (`-bios`). UEFI/TPM/VirtIO se instalan bajo demanda con `ensure_optional_deps`.
- `import_bundle` mantiene `tar -xzvf ... -C /` (rutas absolutas, igual que `export_bundle`); no lo redirijas a un temporal sin revisar ambos.
- `setup_lan_bridge` crea `br4me` y un tap `tap-<vm>` con `sudo`, guarda IP/gw/NIC en `net-backup/<vm>.env`; `restore_host_network` deshace el puente. No funciona en Wi-Fi.
- OVA: extrae a `mktemp -d`, convierte cada `.vmdk` a `<vm>.qcow2` / `<vm>-diskN.qcow2`, limpia con el `trap EXIT` sobre `TMP_OVA_DIR`.
- Arrancan con `setsid nohup`; logs en `~/.config/qemu4me/<vm>.log`; estado por `pgrep -f "qemu-system-x86_64.*-name <vm>"`.

## Estado actual
- Versión `v 4.1`: `README.md` documenta perfiles, tabla de red, laboratorio, aceleración y acceso seguro. En caso de duda entre docs y código, manda el código.
- `META_KEYS` incluye `ACCEL_MODE` (`auto|kvm|tcg`), `CPU_MODEL` (`host|qemu64`), `VGA` (`std|qxl|virtio`) y `SSH_USER`. La aceleración se decide al regenerar el `.sh`, no se hereda del `.conf`.
- `hostfwd` se genera en `127.0.0.1` salvo `IP:host:guest` explícito; VNC usa `127.0.0.1:1`. `check_base_dependencies` añade al usuario real al grupo `kvm`.
