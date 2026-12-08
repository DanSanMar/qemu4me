<div align="center">

# ⚡ QEMU4ME - Gestor de VMs para Linux

[![Version](https://img.shields.io/badge/version-4.1-blue)](https://github.com/DanSanMar/qemu4me)
![License](https://img.shields.io/badge/license-GPLv3-blue)
[![Platform](https://img.shields.io/badge/platform-Linux-orange)](https://www.linux.org/)
[![Shell](https://img.shields.io/badge/shell-bash-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)

*Parte de la suite ALL4ME*

**Gestor de máquinas virtuales QEMU nativo, rápido y sin capas de abstracción: instala cualquier ISO (Linux, Windows, …) y, cuando lo necesites, cambia a un laboratorio de pentesting.**

</div>

---

## 📖 Descripción

QEMU4ME es un gestor en Bash puro que usa QEMU directamente. Desde la versión 4.0 tiene **dos perfiles**:

- **General**: crear y usar VMs corrientes con cualquier ISO. Red NAT por defecto, UEFI/TPM para Windows 11, VirtIO, expulsión del ISO tras instalar y edición de recursos desde menús.
- **Laboratorio (Pentest)**: el mismo motor, pero con red `virbr0` aislada, MAC aleatoria, arranque Sandbox, captura PCAP, memory dump y acceso SSH rápido.

Todo se hace desde una TUI con `fzf` y previews en vivo. Las funciones de pentesting siguen disponibles; ahora están agrupadas en su propio menú.

### 🆕 Novedades en v4.1

- **Arreglado el modo TCG involuntario**: `lsmod | grep -q` fallaba por `pipefail` (SIGPIPE) y hacía que las VMs se crearan en emulación por software. Ahora KVM se detecta por `/dev/kvm` y se reevalúa al regenerar el script.
- **Aceleración controlable**: `Auto / KVM / TCG` y modelo de CPU `host / qemu64` en *Editar Recursos*.
- **Acceso local más seguro**: `hostfwd` enlazado a `127.0.0.1` y VNC a `127.0.0.1:5901`; usuario SSH configurable por VM.
- **Laboratorio más claro**: comandos `nmap`/SSH con la IP detectada en *Acceso Rápido*, guía de red y previews explicados en todas las opciones.

---

## ✨ Características

- 🚀 **QEMU nativo** — sin virtualization layers pesadas; KVM cuando está disponible, TCG como fallback.
- 🖥️ **Cualquier ISO** — Linux, Windows u otro; GUI GTK/SDL, VNC `:1` o headless.
- 🔧 **UEFI (OVMF), TPM 2.0 (swtpm) y VirtIO** — con ISO de drivers VirtIO para Windows.
- 🌐 **Cuatro modos de red** — NAT, bridge `virbr0`, sin red y puente a red física (avanzado, con avisos y restauración).
- 📸 **Snapshots QCOW2**, 🧬 **linked clones**, 📦 **import/export de bundles**.
- 🗂️ **Biblioteca de ISOs** y configuración persistente (`config.conf`).
- 🛡️ **Modo Laboratorio** — Sandbox `-snapshot`, PCAP nativo de QEMU (sin `tcpdump` en el host), QMP console, memory dump y SSH rápido.
- 🔍 **Auto-detección** de imágenes en directorios comunes y de OVMF/swtpm/drivers VirtIO.

---

## 🖥️ Requisitos

| Componente | Descripción |
| :--- | :--- |
| **SO** | Linux (Arch, Fedora, Debian/Ubuntu/Kali) |
| **QEMU** | `qemu-desktop` / `qemu-kvm` / `qemu-system-x86` |
| **fzf** | Obligatorio: todos los menús y confirmaciones |
| **libvirt** | Solo para red `virbr0` / laboratorio (se instala bajo demanda) |
| **OVMF / swtpm / virtio-win** | Solo si eliges UEFI / TPM / VirtIO en Windows (se instalan o detectan bajo demanda) |
| **socat o netcat-openbsd** | Comunicación con el socket del monitor |
| **xclip / wl-copy** | Portapapeles (X11 / Wayland) |

> El script instala las dependencias base al arrancar y las opcionales solo cuando las eliges. No lo ejecutes con `sudo`: él pide elevación cuando la necesita (el `sudo` directo rompe X11/Wayland y los permisos de sockets).

---

## 🚀 Instalación

```bash
git clone https://github.com/DanSanMar/qemu4me.git
cd qemu4me
chmod +x qemu4me.sh
./qemu4me.sh
```

Necesitas un TTY: `fzf` no funciona en un pipeline no interactivo.

---

## 🎮 Menú principal

```text
1. Crear Máquina Virtual
2. Gestionar / Listar VMs
3. Clonación Rápida (Linked)
4. Importar imagen / Bundle (.tar.gz)
5. Biblioteca de ISOs
6. Modo Laboratorio (Pentest)
7. Configuración
8. Salir
```

Cada entrada tiene un preview que explica qué hace. La opción 1 pregunta el perfil; la 6 crea directamente una VM de laboratorio.

---

## 🧭 Perfiles: General vs Laboratorio

| | **General** | **Laboratorio (Pentest)** |
|---|---|---|
| Uso | Instalar y usar cualquier ISO como un equipo normal | Analizar malware, practicar pentest, laboratorio aislado |
| Red por defecto | NAT de QEMU | Bridge `virbr0` |
| Firmware por defecto | UEFI (BIOS si lo eliges) | BIOS (UEFI disponible) |
| ISO | Se expulsa al terminar la instalación y se arranca desde disco | Se mantiene adjunta; útil para defender entornos |
| Herramientas | Editar recursos, biblioteca, snapshots, clonar, importar/exportar | Todo lo anterior **+** Sandbox, PCAP, memory dump, SSH rápido, QMP |
| Exposición | La VM no es visible desde tu LAN ni desde el host (salvo `hostfwd`) | Aislada en `virbr0`; las VMs se ven entre sí, no desde tu LAN |

El perfil es una etiqueta por VM, visible en la cabecera del menú de gestión, y se puede cambiar/editar desde **Editar Recursos**.

---

## 🌐 Modos de red (el selector lo explica todo)

| Modo | ¿Internet? | Host → VM | `nmap` desde el host | VM ↔ VM | ¿Visible en tu LAN? | Por defecto en |
|---|---|---|---|---|---|---|
| **NAT (QEMU)** | ✅ a través del host | ❌ salvo reenvío `hostfwd` | ❌ solo puertos reenviados | ❌ cada VM tiene su propia NAT | ❌ | General |
| **Bridge `virbr0`** | ✅ vía NAT del host | ✅ DHCP `192.168.122.x`, host en `.1` | ✅ libre sobre la IP de la VM | ✅ mismo segmento aislado | ❌ | Laboratorio |
| **Sin red** | ❌ | ❌ | ❌ | ❌ | ❌ | Elegible en ambos |
| **⚠️ Puente a LAN física** | ✅ IP real del router | ✅ | ✅ | ✅ | ✅ **sí, para otros equipos** | Avanzado, bajo confirmación |

Detalles importantes:

- En **NAT** la VM alcanza al host por la puerta `10.0.2.2`; el host solo entra por los puertos reenviados. El reenvío se enlaza a **`127.0.0.1`**, no a `0.0.0.0`: nadie de tu LAN puede usarlo. Formato `host:guest` (ej. `2222:22`); para exponerlo a la LAN escribe `0.0.0.0:2222:22`.
- En **virbr0** la IP se obtiene por DHCP de libvirt; el gestor la muestra en la cabecera. Es el modo pensado para escanear desde el host y que una VM ataque a otra sin tocar tu red real.
- En **Sin red** (`-net none`) no hay conectividad alguna: aislamiento total, solo consola.
- El **puente a red física** crea un bridge `br4me` y un tap por VM. Avisa del riesgo, pide confirmación, guarda la configuración original y ofrece **Restaurar red del host** en Configuración. No funciona con Wi-Fi y puede cortar la red unos segundos.

### Acceso seguro desde el host (nmap / SSH)

Con red **Bridge**, desde **Acceso Rápido** se copian comandos ya resueltos con la IP detectada:

```bash
nmap -sV 192.168.122.x          # servicios y versiones de la víctima
nmap -sV -sC 192.168.122.x      # + scripts por defecto
nmap -sV 192.168.122.0/24       # todo el laboratorio
ssh <usuario>@192.168.122.x     # usuario configurable en Editar Recursos
```

En NAT solo existen los comandos sobre `127.0.0.1` y el puerto reenviado. El menú **Modo Laboratorio → Guía: red y acceso seguro** explica todas las opciones antes de elegir. VNC escucha en `127.0.0.1:5901` (nunca en todas las interfaces).

---

## 🛠️ Crear una VM

1. **Nombre** (sanitizado automáticamente).
2. **Perfil**: General o Laboratorio.
3. **Invitado**: Linux, Windows u Otro. Ajusta firmware/TPM/controladora por defecto.
4. **Imagen**: se selecciona de la biblioteca (`.iso`/`.ova`) o se introduce una ruta manual; también puedes crear un disco vacío.
5. **RAM / vCPUs / tamaño de disco** (o importar una imagen ya existente).
6. **Firmware** BIOS o UEFI (OVMF), **TPM 2.0** y **controladora** IDE/VirtIO; para Windows se ofrece adjuntar la ISO de drivers VirtIO.
7. **Red**: matriz de consecuencias visible; en NAT se piden los reenvíos de puertos.
8. **Pantalla**: GUI, VNC (`:1`) o Headless. **PCAP**: opcional.
9. Se genera `vms/<nombre>.sh` y `vms/<nombre>.conf`, y se ofrece arrancar la VM.

Tras instalar el sistema, usa **Adjuntar / Expulsar ISO** para arrancar directamente desde el disco.

### Ejemplo: Linux con NAT

```text
Crear Máquina Virtual → General → Linux → ISO de Debian → 2048 MB / 2 CPUs / 20 GB
→ UEFI → sin TPM → VirtIO → NAT (reenvía 2222:22) → GUI → arrancar
```

### Ejemplo: Windows 11

```text
General → Windows → ISO de Windows 11 → 4096 MB / 4 CPUs / 60 GB
→ UEFI → TPM 2.0 (swtpm) → VirtIO + ISO de drivers VirtIO → NAT → GUI
```

---

## 🎛️ Gestión de VMs

Cada VM tiene su submenú:

| Acción | Descripción |
| :--- | :--- |
| 🟢 Arrancar (GUI / VNC / Headless) | Modos de pantalla; Sandbox descarta cambios al apagar |
| 💽 Adjuntar / Expulsar ISO | Cambia la ISO de arranque o la expulsa tras instalar |
| 💾 Adjuntar Discos/ISOs | Discos secundarios y unidades adicionales |
| ⚙️ Editar Recursos | RAM/vCPUs, firmware, TPM, controladora, VGA, red, `hostfwd`, pantalla, PCAP, aceleración/CPU y notas |
| 🔗 Acceso Rápido | Copia comandos SSH (con el puerto reenviado) y ejecución al portapapeles |
| 🎛️ Control QMP | Pausa, reanuda, reinicia, memory dump, apagado limpio y consola |
| 📸 Snapshots | Crear, listar, restaurar y eliminar instantáneas QCOW2 |
| 🧪 Modo Laboratorio | Herramientas de pentest para esa VM |
| 📦 Exportar Bundle | `.tar.gz` con script, metadatos y discos |
| ⏻ Apagar (QMP limpio) | `system_powerdown` y espera antes de matar el proceso |
| 💀 Apagar Forzado (Kill) | Detención inmediata del proceso QEMU |
| 🗑️ Eliminar VM | Borra script, `.conf`, discos, VARS y datos de TPM |

---

## 🧪 Modo Laboratorio (Pentest)

Accesible desde la opción 6 del menú principal y desde el submenú de cada VM:

- **Crear VM de Laboratorio**: asistente con `virbr0`, BIOS y MAC aleatoria precargados.
- **Arrancar en Sandbox**: `-snapshot`, los cambios en disco se descartan al apagar.
- **Captura PCAP**: `filter-dump` nativo sobre el netdev de la VM.
- **Memory Dump**: vuelca RAM por el monitor QEMU para análisis forense.
- **Acceso Rápido SSH** y **Control QMP**: pausa, reset, consola y apagado.

Ejemplo: crear dos VMs de laboratorio, arrancar la víctima en Sandbox y escanearla desde la otra VM de la red `virbr0`, sin exponer nada a tu LAN.

### Aceleración y CPU (KVM / TCG)

En **Editar Recursos → Aceleración** puedes elegir:

- **Auto** (por defecto): usa KVM si `/dev/kvm` es accesible; si no, TCG. La decisión se toma al regenerar el script, así que una VM creada en TCG pasa a KVM cuando se corrige el acceso.
- **KVM**: rendimiento casi nativo. Con `CPU=host` se expone la CPU real y el bit KVM; con `CPU=qemu64` se mantiene KVM pero se presenta una CPU genérica (más compatible y menos identificable por anti-VM).
- **TCG**: emulación por software, ~10-30× más lenta, pero no expone KVM. Útil solo para análisis anti-VM o depuración del emulador.

El arranque añade el usuario real al grupo `kvm` y da acceso inmediato a `/dev/kvm` (el grupo se aplica tras reiniciar sesión). Sandbox, PCAP, memory dump y QMP funcionan igual con KVM que con TCG.

---

## 📡 Captura PCAP nativa

La captura la hace **el propio QEMU** con su filtro `filter-dump`, enganchado al `netdev` de la VM (`net0`). No necesitas `tcpdump` en el host ni ningún agente dentro del invitado: QEMU escribe directamente todo el tráfico que entra y sale de su NIC virtual en un archivo PCAP.

El gestor te muestra esta explicación en el panel de previews **justo al preguntarte si quieres activarla** (tanto al crear la VM como en *Editar Recursos* y en el submenú de laboratorio).

**Dónde se guarda**

```text
~/.config/qemu4me/captures/<vm>_<YYYYMMDD_HHMMSS>.pcap
```

Un archivo nuevo por arranque; no se sobreescriben.

**Cómo se abre**

```bash
wireshark ~/.config/qemu4me/captures/mi_vm_*.pcap
tcpdump -r ~/.config/qemu4me/captures/mi_vm_*.pcap
```

**Qué captura según el modo de red**

| Red | Tráfico capturado |
| :--- | :--- |
| NAT | Invitado ↔ internet, ↔ host (`10.0.2.2`) y ↔ puertos reenviados |
| Bridge `virbr0` | Todo el segmento de laboratorio, incluido VM ↔ VM |
| Puente a LAN | El tráfico del tap sobre el bridge real |
| Sin red | No hay `netdev`: la captura no se activa |

**No confundir con las otras herramientas**

- **Sandbox** (`-snapshot`) descarta cambios de **disco** al apagar.
- **Memory Dump** vuelca la **RAM** del invitado.
- **PCAP** captura el **tráfico de red**.

**Limitaciones**

- Hay que **reiniciar la VM** al activar o desactivar la captura, porque se regenera su script de arranque.
- El archivo crece mientras la VM está encendida: vigila el espacio en `captures/`.
- Solo captura la NIC principal (`net0`).
- Si tu QEMU dice `unknown object type`, instala el paquete completo de QEMU de tu distro (el soporte de `filter-dump` viene en los builds estándar).

---

## 📁 Estructura de directorios

```text
~/.config/qemu4me/
├── config.conf     # directorios ISO, defaults, rutas OVMF/swtpm/VirtIO
├── disks/          # discos QCOW2 (<vm>.qcow2, <vm>-diskN.qcow2, ...)
├── vms/            # <vm>.sh (arranque) y <vm>.conf (metadatos)
├── qmp/            # sockets de monitor, QMP y locks
├── pids/           # PIDs de VMs activas
├── captures/       # capturas PCAP
├── firmware/       # copias de OVMF_VARS.fd por VM
├── tpm/            # estado swtpm por VM
└── net-backup/     # backups del puente a red física
```

Los metadatos de cada VM (`PROFILE`, `GUEST_OS`, `NETWORK`, `MAC`, `HOSTFWD`, `ISO_PATH`, …) viven en `<vm>.conf`; el script `.sh` se regenera desde ahí al crear, clonar, importar o editar una VM. Las VMs creadas con versiones anteriores se migran automáticamente la primera vez que se abren.

---

## 🔧 Configuración

`config.conf` se edita desde el menú **Configuración** o a mano:

```ini
ISO_DIRS="/ruta/adicional:/otra/ruta"
DEFAULT_RAM=2048
DEFAULT_CPUS=2
DEFAULT_DISK=20
DEFAULT_NETWORK=nat
DEFAULT_FIRMWARE=uefi
OVMF_CODE="/usr/share/OVMF/OVMF_CODE.fd"
OVMF_VARS="/usr/share/OVMF/OVMF_VARS.fd"
VIRTIO_ISO="/home/usuario/ISOs/virtio-win.iso"
```

También puedes editar directamente `vms/<vm>.sh`, pero cualquier cambio desde el menú lo sobrescribirá al regenerarlo: prefiere **Editar Recursos**.

---

## 🛡️ Seguridad

- `umask 077` en los scripts de VM; permisos `700` en `qmp/`, `pids/` y `tpm/`.
- `hostfwd` solo expone los puertos que tú indicas y se enlaza a `127.0.0.1`: NAT no expone nada a tu LAN salvo que escribas `0.0.0.0:host:guest`.
- VNC se enlaza a `127.0.0.1:5901` (sin contraseña, pero inaccesible desde otros equipos).
- `virbr0` mantiene el laboratorio separado de tu red física.
- El modo de red física avisa, pide confirmación y permite restaurar la red del host.
- Sockets de monitor protegidos con `flock`.

---

## 🤝 Contribuir

1. Haz un fork y crea una rama (`feature/nueva-funcionalidad`).
2. Haz commit y push; abre un Pull Request.
3. Prueba con `bash -n qemu4me.sh` y revisa el script generado de cada VM.

## 👤 Autor

**DanSanMar** — *Parte de la suite ALL4ME* ⚡
