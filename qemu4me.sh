#!/usr/bin/env bash

# ==============================================================================
#  qemu4me v4.1 - Gestor de máquinas virtuales QEMU nativo
#  Perfiles: General (ISO corriente) y Laboratorio (Pentest)
# ==============================================================================

set -uo pipefail          # Sin -e a propósito: una VM que falla no mata el gestor
shopt -s nullglob

CONFIG_DIR="$HOME/.config/qemu4me"
VM_STORAGE_DIR="$CONFIG_DIR/disks"
VM_CONFIG_DIR="$CONFIG_DIR/vms"
QMP_DIR="$CONFIG_DIR/qmp"
PID_DIR="$CONFIG_DIR/pids"
CAPTURE_DIR="$CONFIG_DIR/captures"
FIRMWARE_DIR="$CONFIG_DIR/firmware"
TPM_DIR="$CONFIG_DIR/tpm"
NET_BACKUP_DIR="$CONFIG_DIR/net-backup"
CONF_FILE="$CONFIG_DIR/config.conf"

VER="v 4.1"
TMP_OVA_DIR=""

declare -A META
META_KEYS=(NAME PROFILE GUEST_OS FIRMWARE TPM DISK_CTRL NETWORK MAC HOSTFWD
           ISO_PATH ISO_ATTACHED VIRTIO_ISO DISPLAY RAM CPUS DISK_SIZE ACCEL
           ACCEL_MODE CPU_MODEL VGA SSH_USER CREATED NOTES EXTRA_DISKS EXTRA_ISOS PCAP TAP_IFACE)

# Valores por defecto (sobrescritos por config.conf)
ISO_DIRS_CUSTOM=""
DEFAULT_RAM="2048"
DEFAULT_CPUS="2"
DEFAULT_DISK="20"
DEFAULT_NETWORK="nat"
DEFAULT_FIRMWARE="uefi"
OVMF_CODE_PATH=""
OVMF_VARS_PATH=""
VIRTIO_ISO_PATH=""

# ==============================================================================
# Colores y logo
# ==============================================================================
RESET="\e[0m"
BLANCO="\e[97m"
BLANCO_NEGRITA="\e[1;37m"
GRIS_CLARO="\e[37m"
AZUL_OSCURO="\e[34m"
AZUL_BRILLANTE="\e[1;34m"
AZUL_CLARO="\e[94m"
VERDE="\e[32m"
VERDE_BRILLANTE="\e[1;32m"
AMARILLO="\e[33m"
AMARILLO_BRILLANTE="\e[1;33m"
CIAN="\e[36m"
CIAN_BRILLANTE="\e[1;36m"
ROJO="\e[31m"
ROJO_BRILLANTE="\e[1;31m"

check_sudo_usage() {
    if [[ $EUID -eq 0 && -n "${SUDO_USER:-}" ]]; then
        echo -e "${ROJO_BRILLANTE}[!] Has ejecutado el script con 'sudo'.${RESET}"
        echo -e "${AMARILLO}    Puede romper la autorización gráfica (X11/Wayland) y los permisos QMP.${RESET}\n"
        echo -e "${CIAN_BRILLANTE}[i] Uso recomendado:${RESET} ${VERDE_BRILLANTE}./qemu4me.sh${RESET}"
        echo "--------------------------------------------------------------------"
        read -rp "Presiona Enter si deseas continuar de todos modos (o Ctrl+C para salir)..."
    fi
}
check_sudo_usage

mkdir -p "$VM_STORAGE_DIR" "$VM_CONFIG_DIR" "$QMP_DIR" "$PID_DIR" "$CAPTURE_DIR" \
         "$FIRMWARE_DIR" "$TPM_DIR" "$NET_BACKUP_DIR"
chmod 700 "$CONFIG_DIR" "$QMP_DIR" "$PID_DIR" "$TPM_DIR" "$NET_BACKUP_DIR"

cleanup() {
    tput cnorm 2>/dev/null || true
    [[ -n "$TMP_OVA_DIR" && -d "$TMP_OVA_DIR" ]] && rm -rf "$TMP_OVA_DIR"
}
trap 'cleanup' EXIT

# ==============================================================================
# Utilidades de menú (fzf es obligatorio)
# ==============================================================================
menu_fzf() {
    local input_data="$1"
    shift
    echo -e "$input_data" | fzf \
        --reverse \
        --height=60% \
        --border \
        --preview-window=right:50%:wrap \
        "$@"
}

get_logo_text() {
    local HORA_ACTUAL SEGUNDOS ULTIMO_DIGITO DIGITO_VER DIGITO_DASH
    local COLOR_LOGO COLOR_VER COLOR_DASH

    HORA_ACTUAL=$(date +"%H:%M:%S")
    SEGUNDOS=$(date +"%S")
    ULTIMO_DIGITO="${SEGUNDOS: -1}"
    case "$ULTIMO_DIGITO" in
        1) COLOR_LOGO="$AZUL_BRILLANTE" ;; 2) COLOR_LOGO="$VERDE_BRILLANTE" ;;
        3) COLOR_LOGO="$AMARILLO_BRILLANTE" ;; 4) COLOR_LOGO="$CIAN_BRILLANTE" ;;
        5) COLOR_LOGO="$ROJO_BRILLANTE" ;; 6) COLOR_LOGO="$AZUL_CLARO" ;;
        7) COLOR_LOGO="$VERDE" ;; 8) COLOR_LOGO="$AMARILLO" ;;
        9) COLOR_LOGO="$CIAN" ;; 0) COLOR_LOGO="$ROJO" ;;
        *) COLOR_LOGO="$BLANCO_NEGRITA" ;;
    esac

    DIGITO_VER=$(( (10#$SEGUNDOS + 5) % 10 ))
    case "$DIGITO_VER" in
        1) COLOR_VER="$ROJO_BRILLANTE" ;; 2) COLOR_VER="$CIAN" ;;
        3) COLOR_VER="$VERDE" ;; 4) COLOR_VER="$AMARILLO" ;;
        5) COLOR_VER="$AZUL_BRILLANTE" ;; 6) COLOR_VER="$VERDE_BRILLANTE" ;;
        7) COLOR_VER="$AMARILLO_BRILLANTE" ;; 8) COLOR_VER="$CIAN_BRILLANTE" ;;
        9) COLOR_VER="$AZUL_CLARO" ;; 0) COLOR_VER="$BLANCO_NEGRITA" ;;
        *) COLOR_VER="$CIAN" ;;
    esac

    DIGITO_DASH=$(( (10#$SEGUNDOS + 2) % 10 ))
    case "$DIGITO_DASH" in
        1) COLOR_DASH="$VERDE_BRILLANTE" ;; 2) COLOR_DASH="$AMARILLO_BRILLANTE" ;;
        3) COLOR_DASH="$CIAN_BRILLANTE" ;; 4) COLOR_DASH="$ROJO_BRILLANTE" ;;
        5) COLOR_DASH="$AZUL_CLARO" ;; 6) COLOR_DASH="$VERDE" ;;
        7) COLOR_DASH="$AMARILLO" ;; 8) COLOR_DASH="$CIAN" ;;
        9) COLOR_DASH="$ROJO" ;; 0) COLOR_DASH="$BLANCO_NEGRITA" ;;
        *) COLOR_DASH="$GRIS_CLARO" ;;
    esac

    echo -e "${AZUL_BRILLANTE}--- ⚡ ${COLOR_LOGO}QEMU4ME${RESET} ${AZUL_OSCURO}| ${COLOR_DASH}VM MANAGER${RESET} ${AZUL_OSCURO}| ${COLOR_VER}${VER}${RESET} ${BLANCO}:${HORA_ACTUAL}: ${AZUL_BRILLANTE}⚡---${RESET}"
}

show_logo() {
    clear
    local logo_raw="--- ⚡ QEMU4ME | VM MANAGER | ${VER}:$(date +"%H:%M:%S"): ⚡---"
    local term_width text_len padding
    term_width=$(tput cols 2>/dev/null || echo 80)
    text_len=${#logo_raw}
    padding=$(( (term_width - text_len) / 2 ))
    (( padding < 0 )) && padding=0
    printf "%*s" "$padding" ""
    get_logo_text
    echo -e "\n"
}

sanitize_name() { echo "$1" | sed -E 's/[^a-zA-Z0-9_-]//g'; }

confirm_action() {
    local prompt_msg="${1:-¿Deseas continuar?}" default_choice="${2:-Sí}" preview_text="${3:-}"
    local choice preview_file="" height="20%"
    local -a extra=()
    if [[ -n "$preview_text" ]]; then
        preview_file=$(mktemp -t qemu4me-preview-XXXXXX)
        printf '%s\n' "$preview_text" > "$preview_file"
        extra=(--preview "cat \"$preview_file\"" --preview-window=right:60%:wrap)
        height="45%"
    fi
    if [[ "$default_choice" == "Sí" ]]; then
        choice=$(menu_fzf "Sí\nNo" --prompt="$prompt_msg: " --height="$height" --reverse "${extra[@]}")
    else
        choice=$(menu_fzf "No\nSí" --prompt="$prompt_msg: " --height="$height" --reverse "${extra[@]}")
    fi
    [[ -n "$preview_file" ]] && rm -f "$preview_file"
    [[ "$choice" == "Sí" ]]
}

tpm_help_text() {
    cat <<'EOF'
🔐 TPM 2.0 (swtpm)

  QUÉ ES
  Un chip de seguridad emulado por software (proceso swtpm aparte).

  CUÁNDO SÍ
  Windows 11, BitLocker o aplicaciones que exigen TPM.

  CUÁNDO NO
  Laboratorio con invitados antiguos: no aporta nada y añade un proceso.
  Puedes activarlo/desactivarlo después en Editar Recursos.
EOF
}

pcap_help_text() {
    cat <<'EOF'
📡 CAPTURA PCAP NATIVA (QEMU filter-dump)

 QUÉ ES
 El propio QEMU escribe el tráfico de la NIC virtual (net0) en un
 archivo .pcap. No necesita tcpdump en el host ni agente en el invitado.

 DÓNDE SE GUARDA
 ~/.config/qemu4me/captures/<vm>_<YYYYMMDD_HHMMSS>.pcap
 Un archivo nuevo por cada arranque de la VM.

 CÓMO SE ABRE
 wireshark <archivo.pcap>   |   tcpdump -r <archivo.pcap>

 QUÉ CAPTURA SEGÚN LA RED
 NAT      -> tráfico invitado <-> internet / host / puertos reenviados
 virbr0   -> tráfico del laboratorio, incluido VM <-> VM
 LAN      -> tráfico del tap sobre el bridge real
 Sin red  -> no hay netdev: la captura no se activa

 NO ES LO MISMO QUE
 Sandbox (-snapshot): descarta cambios de DISCO al apagar.
 Memory Dump: vuelca la RAM del invitado.

 AVISO
 Hay que reiniciar la VM al activar/desactivar la captura.
 El fichero crece mientras la VM está encendida: vigila el espacio.
EOF
}

check_free_space() {
    local path="$1" required_bytes="$2" available_bytes req_gb avail_gb
    available_bytes=$(df --output=avail -B1 "$path" | tail -n1 | tr -d ' ')
    if (( available_bytes < required_bytes )); then
        req_gb=$(awk "BEGIN {printf \"%.2f\", $required_bytes/1073741824}")
        avail_gb=$(awk "BEGIN {printf \"%.2f\", $available_bytes/1073741824}")
        echo -e "${ROJO}[!] Espacio insuficiente en $path. Requerido: ${req_gb} GB | Disponible: ${avail_gb} GB${RESET}"
        return 1
    fi
    return 0
}

kvm_available() { [[ -c /dev/kvm && -r /dev/kvm && -w /dev/kvm ]]; }

detect_accel() {
    # OJO: no usar 'lsmod | grep -q kvm' bajo pipefail. grep -q cierra el pipe
    # y lsmod recibe SIGPIPE (141), por lo que la condición falla aunque KVM
    # esté disponible (causa real de VMs creadas en modo TCG).
    if kvm_available; then
        echo "-enable-kvm -cpu host,kvm=on"
    else
        echo "-accel tcg,thread=multi -cpu qemu64"
    fi
}

warn_tcg() {
    kvm_available && return 0
    echo -e "${AMARILLO}[!] /dev/kvm no accesible: esta VM usará TCG (emulación por software, muy lenta).${RESET}"
    echo -e "${AMARILLO}    Añade tu usuario al grupo 'kvm' y vuelve a iniciar sesión.${RESET}"
}

send_qmp_cmd() {
    local socket="$1" cmd="$2"
    local lock_file="${socket}.lock"
    if [[ ! -S "$socket" ]]; then
        echo -e "${ROJO}[!] Socket Unix no activo: $socket${RESET}"
        return 1
    fi
    exec 200>"$lock_file"
    flock -x -w 3 200 || { echo -e "${ROJO}[!] Socket QMP ocupado.${RESET}"; return 1; }
    if command -v socat &>/dev/null; then
        echo "$cmd" | socat - "UNIX-CONNECT:$socket" 2>/dev/null
    elif nc -h 2>&1 | grep -q '\-U'; then
        echo "$cmd" | nc -U "$socket" 2>/dev/null
    else
        echo -e "${ROJO}[!] Se requiere 'socat' o 'netcat-openbsd'.${RESET}"
        exec 200>&-
        return 1
    fi
    exec 200>&-
}

copy_to_clipboard() {
    local text="$1"
    if command -v xclip &>/dev/null; then
        echo -n "$text" | xclip -selection clipboard
        echo -e "${VERDE}[✓] Copiado al portapapeles (xclip).${RESET}"
    elif command -v wl-copy &>/dev/null; then
        echo -n "$text" | wl-copy
        echo -e "${VERDE}[✓] Copiado al portapapeles (wl-clipboard).${RESET}"
    else
        echo -e "${AMARILLO}[!] Sin xclip/wl-copy. Comando:${RESET}"
        echo -e "${CIAN}$text${RESET}"
    fi
}

# ==============================================================================
# Configuración persistente y detección de recursos del sistema
# ==============================================================================
load_config() {
    [[ -f "$CONF_FILE" ]] || return 0
    local raw_key raw_value key value
    while IFS='=' read -r raw_key raw_value || [[ -n "${raw_key:-}" ]]; do
        key="${raw_key//[[:space:]]/}"
        [[ -z "$key" || "$key" == \#* ]] && continue
        value="${raw_value#"${raw_value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"
        value="${value#\"}"; value="${value%\"}"
        case "$key" in
            ISO_DIRS)        ISO_DIRS_CUSTOM="$value" ;;
            DEFAULT_RAM)     DEFAULT_RAM="$value" ;;
            DEFAULT_CPUS)    DEFAULT_CPUS="$value" ;;
            DEFAULT_DISK)    DEFAULT_DISK="$value" ;;
            DEFAULT_NETWORK) DEFAULT_NETWORK="$value" ;;
            DEFAULT_FIRMWARE) DEFAULT_FIRMWARE="$value" ;;
            OVMF_CODE)       OVMF_CODE_PATH="$value" ;;
            OVMF_VARS)       OVMF_VARS_PATH="$value" ;;
            VIRTIO_ISO)      VIRTIO_ISO_PATH="$value" ;;
        esac
    done < "$CONF_FILE"
}

write_default_config() {
    cat > "$CONF_FILE" <<EOF
# qemu4me v4.1 - KEY=valor. ISO_DIRS separada por ':'.
ISO_DIRS="$ISO_DIRS_CUSTOM"
DEFAULT_RAM=$DEFAULT_RAM
DEFAULT_CPUS=$DEFAULT_CPUS
DEFAULT_DISK=$DEFAULT_DISK
DEFAULT_NETWORK=$DEFAULT_NETWORK
DEFAULT_FIRMWARE=$DEFAULT_FIRMWARE
OVMF_CODE="$OVMF_CODE_PATH"
OVMF_VARS="$OVMF_VARS_PATH"
VIRTIO_ISO="$VIRTIO_ISO_PATH"
EOF
}

save_config() { write_default_config; }

detect_ovmf() {
    [[ -n "$OVMF_CODE_PATH" ]] && return 0
    local code="" vars="" c v base suffix
    # Pares CODE+VARS (incluye nombres 4m de Arch/Fedora modernos)
    local pairs=(
        "/usr/share/edk2/x64/OVMF_CODE.4m.fd:/usr/share/edk2/x64/OVMF_VARS.4m.fd"
        "/usr/share/edk2/x64/OVMF_CODE.fd:/usr/share/edk2/x64/OVMF_VARS.fd"
        "/usr/share/OVMF/OVMF_CODE.fd:/usr/share/OVMF/OVMF_VARS.fd"
        "/usr/share/OVMF/OVMF_CODE_4M.fd:/usr/share/OVMF/OVMF_VARS_4M.fd"
        "/usr/share/edk2/ovmf/OVMF_CODE.fd:/usr/share/edk2/ovmf/OVMF_VARS.fd"
        "/usr/share/edk2/ovmf/OVMF_CODE.4m.fd:/usr/share/edk2/ovmf/OVMF_VARS.4m.fd"
        "/usr/share/ovmf/x64/OVMF_CODE.4m.fd:/usr/share/ovmf/x64/OVMF_VARS.4m.fd"
        "/usr/share/ovmf/x64/OVMF_CODE.fd:/usr/share/ovmf/x64/OVMF_VARS.fd"
        "/usr/share/qemu/OVMF/OVMF_CODE.fd:/usr/share/qemu/OVMF/OVMF_VARS.fd"
    )
    local pair
    for pair in "${pairs[@]}"; do
        code="${pair%%:*}"; vars="${pair#*:}"
        if [[ -f "$code" && -f "$vars" ]]; then
            OVMF_CODE_PATH="$code"
            OVMF_VARS_PATH="$vars"
            return 0
        fi
    done
    # Firmware unificado (un solo .fd)
    for c in /usr/share/ovmf/OVMF.fd /usr/share/ovmf/x64/OVMF.fd /usr/share/ovmf/x64/OVMF.4m.fd \
             /usr/share/edk2/x64/OVMF.fd /usr/share/edk2/x64/OVMF.4m.fd /usr/share/qemu/OVMF.fd; do
        [[ -f "$c" ]] && { OVMF_CODE_PATH="$c"; OVMF_VARS_PATH=""; return 0; }
    done
    # Último recurso: CODE sin VARS emparejado
    for c in /usr/share/edk2/x64/OVMF_CODE.4m.fd /usr/share/OVMF/OVMF_CODE.fd \
             /usr/share/edk2/ovmf/OVMF_CODE.fd /usr/share/ovmf/x64/OVMF_CODE.fd; do
        [[ -f "$c" ]] && { OVMF_CODE_PATH="$c"; OVMF_VARS_PATH=""; return 0; }
    done
    return 1
}

detect_virtio_iso() {
    [[ -n "$VIRTIO_ISO_PATH" ]] && return 0
    local img
    while IFS= read -r img; do
        if [[ "$(basename "$img")" =~ [Vv][Ii][Rr][Tt][Ii][Oo].*[Ww][Ii][Nn] || \
              "$(basename "$img")" =~ virtio-win ]]; then
            VIRTIO_ISO_PATH="$img"
            return 0
        fi
    done < <(find_images "iso")
    return 1
}

if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
    REAL_USER="$SUDO_USER"
    REAL_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else
    REAL_USER="${USER:-$LOGNAME}"
    REAL_HOME="$HOME"
fi

ISO_SEARCH_DIRS=(
    "$REAL_HOME/ISOs" "$REAL_HOME/isos" "$REAL_HOME/Downloads" "$REAL_HOME/Descargas"
    "$REAL_HOME/VMs" "$REAL_HOME/vms" "$REAL_HOME/VirtualBox VMs"
    "$REAL_HOME/Documents" "$REAL_HOME/Documentos"
)

find_images() {
    local exts="${1:-iso ova}" d e custom_dirs=() valid_dirs=() args=() first=1
    IFS=':' read -ra custom_dirs <<< "$ISO_DIRS_CUSTOM"
    # REAL_HOME sale de SUDO_USER; con 'sudo -u' puede apuntar al home
    # equivocado. Añadimos los mismos subdirectorios bajo $HOME (no $HOME
    # entero, para no listar los discos de las VMs como imágenes).
    local v dup alt
    for d in "${ISO_SEARCH_DIRS[@]}"; do
        [[ -d "$d" ]] || continue
        valid_dirs+=("$d")
        if [[ -n "${HOME:-}" && "$HOME" != "$REAL_HOME" && "$d" == "$REAL_HOME/"* ]]; then
            alt="$HOME/${d#"$REAL_HOME/"}"
            [[ -d "$alt" ]] && valid_dirs+=("$alt")
        fi
    done
    for d in "${custom_dirs[@]}"; do
        [[ -d "$d" ]] || continue
        dup=0
        for v in "${valid_dirs[@]}"; do [[ "$v" == "$d" ]] && dup=1; done
        (( dup )) || valid_dirs+=("$d")
    done
    [ ${#valid_dirs[@]} -eq 0 ] && return 0
    for e in $exts; do
        if [ $first -eq 1 ]; then args+=( '(' ); first=0; else args+=( -o ); fi
        args+=( -iname "*.$e" )
    done
    args+=( ')' )
    find "${valid_dirs[@]}" -maxdepth 4 -type f "${args[@]}" 2>/dev/null
}

select_image() {
    local prompt="${1:-Selecciona imagen:}" exts="${2:-iso ova}" allow_none="${3:-yes}"
    local list opts sel p
    list=$(find_images "$exts")
    opts="$list"
    [[ -n "$opts" ]] && opts+=$'\n'
    opts+="Introducir ruta manualmente..."
    [[ "$allow_none" == "yes" ]] && opts+=$'\n'"Sin imagen (disco vacío)"
    sel=$(menu_fzf "$opts" --prompt="$prompt" --ansi \
        --preview='test -f {} && { file {} 2>/dev/null; echo "-------------------"; ls -lh {} 2>/dev/null; }' \
        --preview-window=right:50%:wrap)
    case "$sel" in
        "Introducir ruta manualmente...")
            read -rp "--> Ruta completa de la imagen: " p
            [[ -f "$p" ]] && echo "$p"
            ;;
        "Sin imagen (disco vacío)") echo "NONE" ;;
        *) echo "$sel" ;;
    esac
}

# ==============================================================================
# Dependencias: base siempre; infraestructura de bridge solo si se usa
# ==============================================================================
detect_distro() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        case "$ID" in
            arch|manjaro|endeavouros) DISTRO="arch" ;;
            fedora|rhel|centos) DISTRO="fedora" ;;
            ubuntu|debian|pop|kali) DISTRO="debian" ;;
            *)
                if [[ "${ID_LIKE:-}" =~ "arch" ]]; then DISTRO="arch"
                elif [[ "${ID_LIKE:-}" =~ "fedora" ]]; then DISTRO="fedora"
                elif [[ "${ID_LIKE:-}" =~ "debian" ]]; then DISTRO="debian"
                else DISTRO="unknown"; fi
                ;;
        esac
    else
        DISTRO="unknown"
    fi
}

install_packages() {
    local list=("$@") missing=() pkg
    [ ${#list[@]} -eq 0 ] && return 0
    case "${DISTRO:-unknown}" in
        arch)   for pkg in "${list[@]}"; do pacman -Qi "$pkg" &>/dev/null || missing+=("$pkg"); done
                [ ${#missing[@]} -gt 0 ] && sudo pacman -S --needed --noconfirm "${missing[@]}" ;;
        fedora) for pkg in "${list[@]}"; do rpm -q "$pkg" &>/dev/null || missing+=("$pkg"); done
                [ ${#missing[@]} -gt 0 ] && sudo dnf install -y "${missing[@]}" ;;
        debian) for pkg in "${list[@]}"; do dpkg -s "$pkg" &>/dev/null || missing+=("$pkg"); done
                [ ${#missing[@]} -gt 0 ] && { sudo apt-get update && sudo apt-get install -y "${missing[@]}"; } ;;
    esac
}

check_base_dependencies() {
    detect_distro
    echo -e "${AZUL_BRILLANTE}[+] Comprobando dependencias base...${RESET}"
    case "${DISTRO:-unknown}" in
        arch)   install_packages qemu-desktop fzf gawk tar iproute2 openbsd-netcat socat xclip ;;
        fedora) install_packages qemu-kvm fzf gawk tar iproute nc socat xclip ;;
        debian) install_packages qemu-system-x86 fzf gawk tar iproute2 netcat-openbsd socat xclip ;;
    esac

    if ! grep -qw tun /proc/modules 2>/dev/null; then
        echo -e "${AZUL_BRILLANTE}[+] Cargando módulo 'tun'...${RESET}"
        sudo modprobe tun 2>/dev/null || true
    fi
    if [[ ! -c /dev/net/tun ]]; then
        sudo mkdir -p /dev/net
        sudo mknod /dev/net/tun c 10 200 2>/dev/null || true
        sudo chmod 0666 /dev/net/tun
    fi
    if [[ -d /etc/modules-load.d && ! -f /etc/modules-load.d/qemu4me-tun.conf ]]; then
        echo "tun" | sudo tee /etc/modules-load.d/qemu4me-tun.conf >/dev/null 2>&1 || true
    fi
    if ! grep -qw kvm /proc/modules 2>/dev/null; then
        sudo modprobe kvm 2>/dev/null || true
        sudo modprobe kvm_intel 2>/dev/null || sudo modprobe kvm_amd 2>/dev/null || true
    fi

    # KVM no sirve de nada si el usuario real no puede abrir /dev/kvm.
    # El grupo es persistente (tras relogin); el chmod da acceso inmediato.
    if [[ -n "${REAL_USER:-}" && "$REAL_USER" != "root" ]] && getent group kvm >/dev/null 2>&1; then
        local real_groups
        real_groups=$(id -nG "$REAL_USER" 2>/dev/null)
        if [[ " $real_groups " != *" kvm "* ]]; then
            echo -e "${AZUL_BRILLANTE}[+] Añadiendo '$REAL_USER' al grupo 'kvm'...${RESET}"
            sudo usermod -aG kvm "$REAL_USER" 2>/dev/null || true
        fi
        if [[ -c /dev/kvm && ! -w /dev/kvm ]]; then
            sudo chmod 0666 /dev/kvm 2>/dev/null || true
        fi
    fi
    kvm_available || warn_tcg

    if [[ ! -f /etc/qemu/bridge.conf ]]; then
        sudo mkdir -p /etc/qemu
        echo "allow all" | sudo tee /etc/qemu/bridge.conf >/dev/null
        sudo chmod 640 /etc/qemu/bridge.conf
    fi
    for rule in "allow all" "allow virbr0"; do
        grep -q "$rule" /etc/qemu/bridge.conf 2>/dev/null || echo "$rule" | sudo tee -a /etc/qemu/bridge.conf >/dev/null
    done
    local helper
    helper=$(command -v qemu-bridge-helper 2>/dev/null || find /usr -name qemu-bridge-helper 2>/dev/null | head -n1)
    if [[ -n "$helper" && -f "$helper" ]]; then
        sudo chown root:root "$helper" 2>/dev/null || true
        sudo chmod 4755 "$helper" 2>/dev/null || true
    fi
    if [[ -n "${DISPLAY:-}" ]] && command -v xhost &>/dev/null; then
        xhost +si:localuser:root &>/dev/null || xhost +local:root &>/dev/null || true
    fi
    echo -e "${VERDE}[✓] Dependencias base listas.${RESET}\n"
}

ensure_bridge_network() {
    echo -e "${AZUL_BRILLANTE}[+] Verificando red de laboratorio (libvirt / virbr0)...${RESET}"
    install_packages libvirt dnsmasq
    if ! systemctl is-active --quiet libvirtd 2>/dev/null; then
        sudo systemctl enable --now libvirtd.service 2>/dev/null || true
    fi
    if command -v virsh &>/dev/null; then
        sudo virsh net-autostart default 2>/dev/null || true
        if ! sudo virsh net-info default 2>/dev/null | grep -q "Active:.*yes"; then
            sudo virsh net-start default 2>/dev/null || true
        fi
    fi
    ip link show dev virbr0 &>/dev/null || sudo virsh net-start default 2>/dev/null || true

    [[ $(cat /proc/sys/net/ipv4/ip_forward) -eq 0 ]] && sudo sysctl -w net.ipv4.ip_forward=1 >/dev/null
    sudo iptables -C INPUT -i virbr0 -p udp --dport 67:68 -j ACCEPT 2>/dev/null || \
        sudo iptables -I INPUT -i virbr0 -p udp --dport 67:68 -j ACCEPT
    if ! sudo iptables -C FORWARD -i virbr0 -j ACCEPT 2>/dev/null; then
        sudo iptables -I FORWARD -i virbr0 -j ACCEPT
        sudo iptables -I FORWARD -o virbr0 -j ACCEPT
    fi
    if command -v ufw &>/dev/null && sudo ufw status 2>/dev/null | grep -q "active"; then
        sudo ufw route allow in on virbr0 >/dev/null 2>&1 || true
    fi
    echo -e "${VERDE}[✓] virbr0 disponible.${RESET}"
}

ensure_optional_deps() {
    local feature="$1"
    case "$feature" in
        uefi)
            if ! detect_ovmf; then
                echo -e "${AMARILLO}[!] OVMF no encontrado; se instalará.${RESET}"
                case "${DISTRO:-unknown}" in
                    arch)   install_packages edk2-ovmf ;;
                    fedora) install_packages edk2-ovmf ;;
                    debian) install_packages ovmf ;;
                esac
                detect_ovmf || echo -e "${ROJO}[!] No se pudo localizar OVMF; se usará BIOS.${RESET}"
            fi
            ;;
        tpm)
            if ! command -v swtpm &>/dev/null; then
                case "${DISTRO:-unknown}" in
                    arch)   install_packages swtpm swtpm-tools ;;
                    fedora) install_packages swtpm swtpm-tools ;;
                    debian) install_packages swtpm swtpm-tools ;;
                esac
            fi
            command -v swtpm &>/dev/null || echo -e "${ROJO}[!] swtpm no disponible; TPM quedará desactivado.${RESET}"
            ;;
    esac
}

get_bridge_interfaces() {
    ip -d link show type bridge | grep -E '^[0-9]+:' | awk -F': ' '{print $2}'
}

generate_mac() { printf '52:54:00:%02X:%02X:%02X' $((RANDOM%256)) $((RANDOM%256)) $((RANDOM%256)); }

get_vm_ip_address() {
    local mac_addr="$1" mode="${2:-bridge}" mac_lower ip_found
    if [[ -z "$mac_addr" || "$mac_addr" == "Desconocida" ]]; then echo "No detectada"; return; fi
    mac_lower=$(echo "$mac_addr" | tr '[:upper:]' '[:lower:]')
    if [[ "$mode" == "nat" ]]; then echo "10.0.2.15 (NAT)"; return; fi
    ip_found=$(virsh net-dhcp-leases default 2>/dev/null | grep -i "$mac_lower" | awk '{print $5}' | cut -d'/' -f1 | head -n1)
    [[ -z "$ip_found" ]] && ip_found=$(sudo virsh net-dhcp-leases default 2>/dev/null | grep -i "$mac_lower" | awk '{print $5}' | cut -d'/' -f1 | head -n1)
    [[ -z "$ip_found" ]] && ip_found=$(ip neighbor show dev virbr0 2>/dev/null | grep -i "$mac_lower" | awk '{print $1}' | head -n1)
    if [[ "$mode" == "lan" && -z "$ip_found" ]]; then
        ip_found=$(ip neighbor show 2>/dev/null | grep -i "$mac_lower" | awk '{print $1}' | head -n1)
    fi
    [[ -n "$ip_found" ]] && echo "$ip_found" || echo "No detectada (Buscando IP...)"
}

# --- Red física (modo avanzado) ------------------------------------------------
setup_lan_bridge() {
    local name="$1" iface gw ipcidr br="br4me" tap
    iface=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}')
    [[ -z "$iface" ]] && { echo -e "${ROJO}[!] No se detectó interfaz física activa.${RESET}" >&2; return 1; }
    {
        echo -e "${ROJO_BRILLANTE}⚠️  MODO AVANZADO: PUENTE A RED FÍSICA${RESET}"
        echo -e "${AMARILLO}  La VM obtendrá una IP real de tu router y será visible/accesible desde otros equipos.${RESET}"
        echo -e "${AMARILLO}  Requiere sudo, puede interrumpir la red del host unos segundos y no funciona con Wi-Fi.${RESET}"
        echo -e "${CIAN}  Interfaz detectada: $iface | Bridge: $br${RESET}"
    } >&2
    confirm_action "¿Entiendes el riesgo y deseas continuar?" "No" || return 1

    ipcidr=$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '{print $4}' | head -n1)
    gw=$(ip route 2>/dev/null | awk '/default/ {print $3; exit}')
    [[ -z "$ipcidr" || -z "$gw" ]] && { echo -e "${ROJO}[!] No se pudo leer IP/gateway de $iface.${RESET}" >&2; return 1; }
    tap="tap-${name:0:9}"

    printf 'IFACE=%s\nIP=%s\nGW=%s\nBR=%s\nTAP=%s\n' "$iface" "$ipcidr" "$gw" "$br" "$tap" > "$NET_BACKUP_DIR/$name.env"
    sudo ip link add name "$br" type bridge 2>/dev/null || true
    sudo ip addr flush dev "$iface"
    sudo ip link set "$iface" master "$br"
    sudo ip addr add "$ipcidr" dev "$br"
    sudo ip link set "$br" up
    sudo ip link set "$iface" up
    sudo ip route replace default via "$gw" dev "$br"
    sudo ip tuntap add dev "$tap" mode tap user "$REAL_USER" 2>/dev/null || true
    sudo ip link set "$tap" master "$br"
    sudo ip link set "$tap" up
    echo -e "${VERDE}[✓] Tap '$tap' conectado a '$br' (IP del host: $ipcidr).${RESET}" >&2
    echo "$tap"
}

restore_host_network() {
    local name="$1" env="$NET_BACKUP_DIR/$1.env" IFACE IP GW BR TAP
    [[ -f "$env" ]] || { echo -e "${ROJO}[!] No hay backup de red para '$name'.${RESET}"; return 1; }
    . "$env"
    sudo ip link del "$TAP" 2>/dev/null || true
    sudo ip link set "$IFACE" nomaster 2>/dev/null || true
    sudo ip addr flush dev "$BR" 2>/dev/null || true
    sudo ip addr add "$IP" dev "$IFACE" 2>/dev/null || true
    sudo ip link set "$IFACE" up
    sudo ip route replace default via "$GW" dev "$IFACE" 2>/dev/null || true
    sudo ip link del "$BR" 2>/dev/null || true
    rm -f "$env"
    if load_vm_meta "$name"; then
        META[NETWORK]="none"; META[TAP_IFACE]=""; save_vm_meta; generate_vm_script "$name"
    fi
    echo -e "${VERDE}[✓] Red del host restaurada.${RESET}"
}

# ==============================================================================
# Metadatos por VM (el script .sh sigue siendo el ejecutable, el .conf los datos)
# ==============================================================================
list_vms() {
    local f n found x names=()
    for f in "$VM_CONFIG_DIR"/*.conf; do
        [[ -f "$f" ]] && names+=("$(basename "$f" .conf)")
    done
    for f in "$VM_CONFIG_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        n="$(basename "$f" .sh)"; found=0
        for x in "${names[@]}"; do [[ "$x" == "$n" ]] && found=1; done
        (( found )) || names+=("$n")
    done
    printf '%s\n' "${names[@]}"
}

migrate_meta_from_script() {
    local name="$1" script="$VM_CONFIG_DIR/$1.sh" ram cpus mac iso display accel hf
    [[ -f "$script" ]] || return 1
    ram=$(grep -oE -- '-m [0-9]+' "$script" | awk '{print $2}' | head -n1)
    cpus=$(grep -oE -- '-smp [0-9]+' "$script" | awk '{print $2}' | head -n1)
    mac=$(grep -oE 'mac=[0-9A-Fa-f:]+' "$script" | cut -d= -f2 | head -n1)
    iso=$(grep -oE 'file="[^"]+",media=cdrom' "$script" | head -n1 | sed -E 's/^file="(.*)",media=cdrom$/\1/')
    hf=$(grep -oE 'hostfwd=[^ ]+' "$script" | sed 's/^hostfwd=//' | tr '\n' ',' | sed 's/,$//')
    display="default"
    grep -q -- '-vnc' "$script" && display="vnc"
    grep -q -- '-display none' "$script" && display="none"
    accel=$(grep -oE -- '-accel [^ \\]+' "$script" | head -n1)
    META=(
        [NAME]="$name" [PROFILE]="lab" [GUEST_OS]="linux" [FIRMWARE]="bios" [TPM]="no"
        [DISK_CTRL]="ide" [NETWORK]="bridge" [MAC]="$mac" [HOSTFWD]="$hf"
        [ISO_PATH]="$iso" [ISO_ATTACHED]="$([[ -n "$iso" ]] && echo yes || echo no)"
        [VIRTIO_ISO]="no" [DISPLAY]="$display" [RAM]="${ram:-$DEFAULT_RAM}"
        [CPUS]="${cpus:-$DEFAULT_CPUS}" [DISK_SIZE]="20"
        [ACCEL]="${accel:--enable-kvm -cpu host,kvm=on}"
        [ACCEL_MODE]="auto" [CPU_MODEL]="host" [VGA]="std" [SSH_USER]="user"
        [CREATED]="$(date +%F)"
        [NOTES]="" [EXTRA_DISKS]="" [EXTRA_ISOS]="" [PCAP]="no" [TAP_IFACE]=""
    )
    save_vm_meta
}

load_vm_meta() {
    local name="$1" conf="$VM_CONFIG_DIR/$1.conf" k v
    META=()
    if [[ -f "$conf" ]]; then
        while IFS='=' read -r k v || [[ -n "${k:-}" ]]; do
            [[ -z "$k" ]] && continue
            META["$k"]="$v"
        done < "$conf"
    else
        migrate_meta_from_script "$name" || return 1
        return 0
    fi
    for k in "${META_KEYS[@]}"; do [[ -z "${META[$k]:-}" ]] && META[$k]=""; done
    [[ -n "${META[PROFILE]}" ]] || META[PROFILE]="general"
    [[ -n "${META[NETWORK]}" ]] || META[NETWORK]="nat"
    [[ -n "${META[RAM]}" ]] || META[RAM]="$DEFAULT_RAM"
    [[ -n "${META[CPUS]}" ]] || META[CPUS]="$DEFAULT_CPUS"
    [[ -n "${META[DISPLAY]}" ]] || META[DISPLAY]="default"
    [[ -n "${META[VGA]}" ]] || META[VGA]="std"
    [[ -n "${META[SSH_USER]}" ]] || META[SSH_USER]="user"
    # Metadatos antiguos: ACCEL guardaba la línea completa. Un TCG heredado
    # se trata como 'auto' para que pase a KVM en cuanto esté disponible.
    if [[ -z "${META[ACCEL_MODE]}" ]]; then
        case "${META[ACCEL]:-}" in
            *enable-kvm*) META[ACCEL_MODE]="kvm" ;;
            *)            META[ACCEL_MODE]="auto" ;;
        esac
    fi
    if [[ -z "${META[CPU_MODEL]}" ]]; then
        if [[ "${META[ACCEL]:-}" == *qemu64* ]]; then META[CPU_MODEL]="qemu64"; else META[CPU_MODEL]="host"; fi
    fi
    [[ -n "${META[ACCEL]}" ]] || META[ACCEL]="$(detect_accel)"
    [[ -n "${META[MAC]}" ]] || META[MAC]="$(generate_mac)"
    return 0
}

save_vm_meta() {
    local k f="$VM_CONFIG_DIR/${META[NAME]}.conf"
    { for k in "${META_KEYS[@]}"; do printf '%s=%s\n' "$k" "${META[$k]:-}"; done; } > "$f"
}

# ==============================================================================
# Generador único de scripts de arranque
# ==============================================================================
generate_vm_script() {
    local name="$1" idx=0 display_opt helper accel_opt cpu_model cpu_line mode
    local script="$VM_CONFIG_DIR/$name.sh"
    local -a ARGS=() PRE=() eds=() eis=() fwr=() tmp parts=()
    load_vm_meta "$name" || return 1

    case "${META[DISPLAY]}" in
        vnc)  display_opt="-vnc 127.0.0.1:1" ;;
        none) display_opt="-display none" ;;
        *)    display_opt="-display sdl,show-cursor=on" ;;
    esac

    # La aceleración se decide al GENERAR el script, no se hereda para siempre:
    # una VM creada sin /dev/kvm pasa a KVM en cuanto el usuario tenga acceso.
    mode="${META[ACCEL_MODE]:-auto}"
    case "$mode" in
        kvm) accel_opt="-enable-kvm"; cpu_model="${META[CPU_MODEL]:-host}" ;;
        tcg) accel_opt="-accel tcg,thread=multi"; cpu_model="${META[CPU_MODEL]:-qemu64}" ;;
        *)   if kvm_available; then
                 accel_opt="-enable-kvm"; cpu_model="${META[CPU_MODEL]:-host}"
             else
                 accel_opt="-accel tcg,thread=multi"; cpu_model="qemu64"
             fi ;;
    esac
    if [[ "$accel_opt" == "-enable-kvm" && "$cpu_model" == "host" ]]; then
        cpu_line="-cpu host,kvm=on"
    else
        cpu_line="-cpu $cpu_model"
    fi
    [[ "$accel_opt" == *tcg* ]] && warn_tcg

    ARGS+=("-name \"$name\"")
    ARGS+=("$accel_opt")
    ARGS+=("$cpu_line")
    ARGS+=("-smp ${META[CPUS]}")
    ARGS+=("-m ${META[RAM]}")
    ARGS+=("-device virtio-balloon-pci,id=balloon0")
    ARGS+=("-device virtio-rng-pci,id=rng0")
    ARGS+=('$SNAPSHOT_OPT')

    if [[ "${META[FIRMWARE]}" == "uefi" ]]; then
        if [[ -n "$OVMF_CODE_PATH" && -n "$OVMF_VARS_PATH" && -f "$OVMF_VARS_PATH" ]]; then
            local vars="$FIRMWARE_DIR/${name}-OVMF_VARS.fd"
            [[ -f "$vars" ]] || cp "$OVMF_VARS_PATH" "$vars"
            ARGS+=("-drive if=pflash,format=raw,readonly=on,file=\"$OVMF_CODE_PATH\"")
            ARGS+=("-drive if=pflash,format=raw,file=\"$vars\"")
        elif [[ -n "$OVMF_CODE_PATH" ]]; then
            ARGS+=("-bios \"$OVMF_CODE_PATH\"")
        fi
    fi

    if [[ "${META[TPM]}" == "yes" ]] && command -v swtpm &>/dev/null; then
        PRE+=("SWTPM_SOCKET=\"$QMP_DIR/${name}-swtpm.sock\"")
        PRE+=("mkdir -p \"$TPM_DIR/$name\"")
        PRE+=('if [[ ! -S "$SWTPM_SOCKET" ]]; then')
        PRE+=("    swtpm socket --tpmstate dir=\"$TPM_DIR/$name\" --ctrl type=unixio,path=\"\$SWTPM_SOCKET\" --tpm2 --daemon")
        PRE+=('fi')
        PRE+=('trap '\''rm -f "$SWTPM_SOCKET"'\'' EXIT')
        ARGS+=("-chardev socket,id=chrtpm,path=\"\$SWTPM_SOCKET\"")
        ARGS+=("-tpmdev emulator,id=tpm0,chardev=chrtpm")
        ARGS+=("-device tpm-tis,tpmdev=tpm0")
    fi

    ARGS+=("-drive file=\"$VM_STORAGE_DIR/${name}.qcow2\",if=${META[DISK_CTRL]},index=$idx,media=disk,format=qcow2")
    idx=$((idx+1))
    IFS=',' read -ra eds <<< "${META[EXTRA_DISKS]}"
    for tmp in "${eds[@]}"; do
        [[ -z "$tmp" ]] && continue
        ARGS+=("-drive file=\"$VM_STORAGE_DIR/${name}-${tmp}.qcow2\",if=virtio,index=$idx,media=disk,format=qcow2")
        idx=$((idx+1))
    done
    if [[ "${META[ISO_ATTACHED]}" == "yes" && -n "${META[ISO_PATH]}" ]]; then
        ARGS+=("-drive file=\"${META[ISO_PATH]}\",media=cdrom,index=$idx")
        idx=$((idx+1))
    fi
    if [[ "${META[VIRTIO_ISO]}" == "yes" && -n "$VIRTIO_ISO_PATH" ]]; then
        ARGS+=("-drive file=\"$VIRTIO_ISO_PATH\",media=cdrom,index=$idx")
        idx=$((idx+1))
    fi
    IFS=',' read -ra eis <<< "${META[EXTRA_ISOS]}"
    for tmp in "${eis[@]}"; do
        [[ -z "$tmp" ]] && continue
        ARGS+=("-drive file=\"$tmp\",media=cdrom,index=$idx")
        idx=$((idx+1))
    done
    ARGS+=("-boot order=$([[ "${META[ISO_ATTACHED]}" == "yes" ]] && echo dc || echo c),menu=on")

    helper=$(command -v qemu-bridge-helper 2>/dev/null || find /usr -name qemu-bridge-helper 2>/dev/null | head -n1)
    case "${META[NETWORK]}" in
        nat)
            local fw="" rule
            IFS=',' read -ra fwr <<< "${META[HOSTFWD]}"
            for rule in "${fwr[@]}"; do
                [[ -z "$rule" ]] && continue
                parts=(); IFS=':' read -ra parts <<< "$rule"
                if (( ${#parts[@]} >= 3 )); then
                    fw+=",hostfwd=tcp:${parts[0]}:${parts[1]}-:${parts[2]}"
                else
                    # Seguro por defecto: solo localhost, nunca 0.0.0.0
                    fw+=",hostfwd=tcp:127.0.0.1:${parts[0]}-:${parts[1]}"
                fi
            done
            ARGS+=("-netdev user,id=net0$fw")
            ARGS+=("-device virtio-net-pci,netdev=net0,mac=${META[MAC]}")
            ;;
        bridge)
            ARGS+=("-netdev bridge,id=net0,br=virbr0,helper=$helper")
            ARGS+=("-device virtio-net-pci,netdev=net0,mac=${META[MAC]}")
            ;;
        lan)
            ARGS+=("-netdev tap,id=net0,ifname=${META[TAP_IFACE]},script=no,downscript=no")
            ARGS+=("-device virtio-net-pci,netdev=net0,mac=${META[MAC]}")
            ;;
        none) ARGS+=("-net none") ;;
    esac

    if [[ "${META[PCAP]}" == "yes" && "${META[NETWORK]}" != "none" ]]; then
        PRE+=("PCAP_FILE=\"$CAPTURE_DIR/${name}_\$(date +%Y%m%d_%H%M%S).pcap\"")
        ARGS+=("-object filter-dump,id=pcap0,netdev=net0,file=\"\$PCAP_FILE\"")
    fi

    local mon="$QMP_DIR/${name}-monitor.sock" qmp="$QMP_DIR/${name}-qmp.sock" i total
    ARGS+=("-usb")
    ARGS+=("-device usb-tablet")
    ARGS+=("-monitor unix:\"$mon\",server,nowait")
    ARGS+=("-qmp unix:\"$qmp\",server,nowait")
    ARGS+=("-vga ${META[VGA]:-std}")
    ARGS+=('$DISPLAY_OPT')

    {
        cat <<EOF
#!/usr/bin/env bash

rm -f "$mon" "$qmp"

export DISPLAY="\${DISPLAY:-:0}"
export XAUTHORITY="\${XAUTHORITY:-$REAL_HOME/.Xauthority}"

DISPLAY_OPT="$display_opt"
SNAPSHOT_OPT=""

for arg in "\$@"; do
    case \$arg in
        --vnc) DISPLAY_OPT="-vnc 127.0.0.1:1" ;;
        --headless) DISPLAY_OPT="-display none" ;;
        --gui) DISPLAY_OPT="-display sdl,show-cursor=on" ;;
        --snapshot|--sandbox) SNAPSHOT_OPT="-snapshot" ;;
    esac
done

umask 077
EOF
        [ ${#PRE[@]} -eq 0 ] || printf '%s\n' "${PRE[@]}"
        printf '%s\n' 'exec qemu-system-x86_64 \'
        total=${#ARGS[@]}
        for ((i=0; i<total; i++)); do
            if (( i == total-1 )); then
                printf '    %s\n' "${ARGS[$i]}"
            else
                printf '    %s \\\n' "${ARGS[$i]}"
            fi
        done
    } > "$script"
    chmod +x "$script"
}

launch_vm() {
    local vm_name="$1"; shift
    local script="$VM_CONFIG_DIR/${vm_name}.sh" log="$CONFIG_DIR/${vm_name}.log"
    setsid nohup "$script" "$@" >"$log" 2>&1 < /dev/null &
    sleep 1.5
    if pgrep -f "qemu-system-x86_64.*-name $vm_name" >/dev/null; then
        echo -e "${VERDE}[✓] VM '$vm_name' en background (PID: $(pgrep -f "qemu.*-name $vm_name" | head -1)).${RESET}"
        echo -e "${CIAN}    Log: $log${RESET}"
    else
        echo -e "${ROJO}[!] La VM no se pudo iniciar. Revisa el log: $log${RESET}"
        tail -n 15 "$log"
    fi
    read -rp "Presiona Enter para continuar..."
}

# ==============================================================================
# Selectores del asistente
# ==============================================================================
select_ram() {
    local CHOICE
    CHOICE=$(menu_fzf "1024 MB (1GB)\n2048 MB (2GB)\n4096 MB (4GB)\n8192 MB (8GB)\nPersonalizado..." \
        --prompt="Seleccione Memoria RAM: " \
        --preview='case {} in
            *"1024"*) echo -e "1 GB:\n - CLI, routers y sistemas muy ligeros. Poco para escritorio.\n - En laboratorio: appliances y máquinas vulnerables antiguas." ;;
            *"2048"*) echo -e "2 GB:\n - Equilibrado para sistemas ligeros y laboratorio.\n - Suficiente para nmap/servicios y la mayoría de VMs de pentest." ;;
            *"4096"*) echo -e "4 GB:\n - Recomendado para escritorios completos (XFCE, GNOME, Mint)." ;;
            *"8192"*) echo -e "8 GB:\n - Desarrollo, edición pesada o varias VM a la vez.\n - No hace falta para escanear: se puede ajustar luego." ;;
            *) echo -e "PERSONALIZADO:\n - Cualquier valor en MB. El host tiene memoria suficiente,\n  pero no asignes más de la necesaria si levantas varias VMs." ;;
        esac' --preview-window=right:50%:wrap)
    case "$CHOICE" in
        *"1024"*) echo "1024" ;; *"2048"*) echo "2048" ;;
        *"4096"*) echo "4096" ;; *"8192"*) echo "8192" ;;
        *) read -rp "--> RAM personalizada en MB [2048]: " CUSTOM_RAM
           CUSTOM_RAM=$(echo "${CUSTOM_RAM:-2048}" | tr -cd '0-9'); echo "${CUSTOM_RAM:-2048}" ;;
    esac
}

select_cpus() {
    local CHOICE
    CHOICE=$(menu_fzf "1 CPU\n2 CPUs\n4 CPUs\n8 CPUs\nPersonalizado..." \
        --prompt="Seleccione vCPUs: " \
        --preview='case {} in
            *"1 CPU"*) echo -e "1 vCPU:\n - Suficiente para servicios ligeros y laboratorio.\n - En TCG (emulación) es notablemente más lento." ;;
            *"2 CPUs"*) echo -e "2 vCPUs:\n - Estándar recomendado: equilibrio para escritorio y lab.\n - El host tiene 8 núcleos; 2 por VM es un buen reparto." ;;
            *"4 CPUs"*) echo -e "4 vCPUs:\n - Para compilar, escritorios pesados o varias tareas.\n - Mejor rendimiento si usas KVM (con TCG apenas ayuda)." ;;
            *"8 CPUs"*) echo -e "8 vCPUs:\n - Máximo recomendable en este host (8 núcleos).\n - Solo para una VM a la vez: deja recursos para el host." ;;
            *) echo -e "PERSONALIZADO:\n - Número de vCPUs. Evita superar los núcleos físicos." ;;
        esac' --preview-window=right:50%:wrap)
    case "$CHOICE" in
        *"1 CPU"*) echo "1" ;; *"2 CPUs"*) echo "2" ;;
        *"4 CPUs"*) echo "4" ;; *"8 CPUs"*) echo "8" ;;
        *) read -rp "--> vCPUs personalizadas [2]: " CUSTOM_CPUS
           CUSTOM_CPUS=$(echo "${CUSTOM_CPUS:-2}" | tr -cd '0-9'); echo "${CUSTOM_CPUS:-2}" ;;
    esac
}

select_disk_size() {
    local CHOICE
    CHOICE=$(menu_fzf "10 GB (Ligero)\n20 GB (Estándar)\n40 GB (Medio)\n80 GB (Grande)\nPersonalizado..." \
        --prompt="Seleccione Tamaño de Disco QCOW2: " \
        --preview='case {} in
            *"10 GB"*) echo -e "10 GB:\n - Instalaciones mínimas CLI / appliances." ;;
            *"20 GB"*) echo -e "20 GB:\n - Suficiente para Linux de escritorio y laboratorio." ;;
            *"40 GB"*) echo -e "40 GB:\n - Windows, herramientas de pentest y capturas PCAP." ;;
            *"80 GB"*) echo -e "80 GB:\n - Análisis forense, dumps y almacenamiento pesado.\n - QCOW2 crece solo según se usa, no ocupa 80 GB al crear." ;;
            *) echo -e "PERSONALIZADO:\n - Tamaño máximo del disco en GB." ;;
        esac' --preview-window=right:50%:wrap)
    case "$CHOICE" in
        *"10 GB"*) echo "10" ;; *"20 GB"*) echo "20" ;;
        *"40 GB"*) echo "40" ;; *"80 GB"*) echo "80" ;;
        *) read -rp "--> Tamaño de disco en GB [20]: " CUSTOM_DISK
           CUSTOM_DISK=$(echo "${CUSTOM_DISK:-20}" | tr -cd '0-9'); echo "${CUSTOM_DISK:-20}" ;;
    esac
}

select_profile() {
    menu_fzf "General (Recomendado)\nLaboratorio / Pentest" \
        --prompt="Perfil de la VM: " \
        --preview='case {} in
            *General*) echo -e "MODO GENERAL (uso normal):\n - Instala una ISO o importa un disco qcow2/img/raw/vmdk.\n - Red NAT por defecto: la VM tiene internet, pero el host NO puede\n   escanearla salvo que reenvíes puertos (y entonces solo esos puertos).\n - UEFI/TPM/VirtIO disponibles; expulsa el ISO tras instalar.\n - Elige este perfil si quieres un desktop/servidor funcional." ;;
            *Laboratorio*) echo -e "MODO LABORATORIO (PENTEST):\n - Red virbr0 aislada: DHCP, las VMs se ven entre sí y el host puede\n   alcanzarlas por IP -> puedes hacer nmap/SSH desde tu ordenador.\n - NO se exponen a tu LAN física (a menos que elijas \"Puente a LAN\").\n - Sandbox (-snapshot), PCAP nativa, memory dump, QMP y SSH rápido.\n - BIOS por defecto, pensado para invitados vulnerables antiguos.\n - Es solo una etiqueta por VM: luego se puede cambiar." ;;
        esac' --preview-window=right:55%:wrap
}

select_guest_os() {
    local default="$1" choice
    choice=$(menu_fzf "Linux\nWindows\nOtro" --prompt="Tipo de invitado: " \
        --preview='case {} in
            Linux*) echo -e "LINUX:\n - VirtIO recomendado (disco y red): más rendimiento.\n - UEFI para distros actuales; BIOS solo para Linux antiguo\n   o laboratorio. El siguiente paso explica cada firmware.\n - Para SSH instala/arranca openssh-server en el invitado." ;;
            Windows*) echo -e "WINDOWS:\n - Windows 11: UEFI + TPM 2.0 obligatorios (se pregunta después).\n - Windows 7/XP: BIOS, y mejor disco IDE salvo drivers VirtIO.\n - Si eliges VirtIO necesitas los drivers (ISO virtio-win).\n - Para escanear desde el host, activa SSH/RDP en el invitado." ;;
            *) echo -e "OTRO:\n - Configuración genérica; ajusta después en Editar Recursos.\n - BIOS + IDE suelen ser la combinación más compatible.\n - Si es un disco/OVA existente, conserva su firmware original." ;;
        esac' --preview-window=right:50%:wrap)
    case "$choice" in Linux*) echo linux ;; Windows*) echo windows ;; Otro*) echo other ;; *) echo "$default" ;; esac
}

firmware_help_text() {
    cat <<'EOF'
🔧 FIRMWARE: UEFI (OVMF) vs BIOS (Legacy)

  REGLA DE ORO
  El firmware debe coincidir con cómo se instaló el disco.
   • Disco vacío + ISO: cualquiera sirve; el instalador deja el disco
     preparado para ese firmware (UEFI -> GPT + ESP; BIOS -> MBR).
   • Disco ya instalado (.qcow2 importado, OVA, clon): conserva el firmware
     original. Cambiarlo puede dejar la VM sin arrancar (No bootable device).

  UEFI (OVMF) — LA OPCIÓN NORMAL HOY
   • Distros actuales (Fedora, Ubuntu 22.04+, Mint 21+, ...) y Windows 11.
   • Obligatorio para Windows 11 (además TPM 2.0) y para Secure Boot.
   • qemu4me guarda un VARS por VM en ~/.config/qemu4me/firmware/ con la
     configuración UEFI (claves y orden de arranque).
   • Si OVMF no está instalado, el asistente avisa y usa BIOS.

  BIOS (Legacy) — COMPATIBILIDAD
   • Windows XP/7, Linux antiguo, appliances OVA y pentest clásico.
   • MBR, sin Secure Boot: lo más compatible con software y exploits viejos.
   • Por eso el perfil Laboratorio propone BIOS por defecto.

  ¿CUÁL ELIJO?
   • ISO moderna -> UEFI.
   • Windows 11 -> UEFI + TPM 2.0 (se pregunta después).
   • Windows 7/XP o equipo antiguo -> BIOS.
   • Disco existente -> el firmware con que se creó; si no lo sabes,
     prueba UEFI y cambia a BIOS en Editar Recursos si no arranca.
   • Laboratorio con invitados vulnerables -> BIOS.

  NOTA
  El controlador de disco (VirtIO/IDE) se elige en el paso siguiente y es
  independiente del firmware.
EOF
}

select_firmware() {
    local default="$1" context="${2:-}" choice preview_file rec preview
    preview_file=$(mktemp -t qemu4me-fw-XXXXXX)
    firmware_help_text > "$preview_file"
    case "$context" in
        disk) rec="IMPORTANDO DISCO: elige el firmware con que se instaló. UEFI si tiene ESP/GPT, BIOS si es MBR. Si no lo sabes, prueba UEFI y cambia a BIOS si no arranca." ;;
        edit) rec="VM YA INSTALADA: cambiar el firmware puede impedir el arranque. Hazlo solo si sabes con qué firmware se instaló el disco." ;;
        *)    if [[ "$default" == "uefi" ]]; then
                  rec="RECOMENDADO AQUÍ: UEFI (perfil General / invitado moderno)."
              else
                  rec="RECOMENDADO AQUÍ: BIOS (perfil Laboratorio / invitado antiguo)."
              fi ;;
    esac
    preview="case {} in *UEFI*) echo '>>> Resaltado: UEFI'; echo;; *BIOS*) echo '>>> Resaltado: BIOS Legacy'; echo;; esac; echo \"$rec\"; echo; cat \"$preview_file\""
    if [[ "$default" == "uefi" ]]; then
        choice=$(menu_fzf "UEFI (OVMF)\nBIOS (Legacy)" --prompt="Firmware [UEFI]: " \
            --height=65% --preview="$preview" --preview-window=right:58%:wrap)
    else
        choice=$(menu_fzf "BIOS (Legacy)\nUEFI (OVMF)" --prompt="Firmware [BIOS]: " \
            --height=65% --preview="$preview" --preview-window=right:58%:wrap)
    fi
    rm -f "$preview_file"
    [[ "$choice" == *UEFI* ]] && echo uefi || echo bios
}

select_disk_ctrl() {
    local default="$1" choice
    if [[ "$default" == "virtio" ]]; then
        choice=$(menu_fzf "VirtIO (Rendimiento)\nIDE (Compatibilidad)" --prompt="Controladora de disco: " \
            --preview='case {} in
                VirtIO*) echo -e "VIRTIO (recomendado en Linux):\n - Disco paravirtualizado: mucho más rápido, especialmente con KVM.\n - Windows necesita los drivers VirtIO para ver el disco." ;;
                IDE*) echo -e "IDE (compatibilidad):\n - Funciona sin drivers en casi cualquier sistema, incluidos\n  invitados antiguos de laboratorio. Más lento que VirtIO." ;;
            esac' --preview-window=right:50%:wrap)
    else
        choice=$(menu_fzf "IDE (Compatibilidad)\nVirtIO (Rendimiento)" --prompt="Controladora de disco: " \
            --preview='case {} in
                IDE*) echo -e "IDE (compatibilidad):\n - Funciona sin drivers en casi cualquier sistema, incluidos\n  invitados antiguos de laboratorio. Más lento que VirtIO." ;;
                VirtIO*) echo -e "VIRTIO (recomendado en Linux):\n - Disco paravirtualizado: mucho más rápido, especialmente con KVM.\n - Windows necesita los drivers VirtIO para ver el disco." ;;
            esac' --preview-window=right:50%:wrap)
    fi
    [[ "$choice" == *VirtIO* ]] && echo virtio || echo ide
}

select_accel_mode() {
    local default="$1" choice
    choice=$(menu_fzf "Auto (KVM si está disponible)\nKVM (Rendimiento)\nTCG (Emulación / más sigiloso)" \
        --prompt="Aceleración [${default}]: " \
        --preview='case {} in
            *Auto*) echo -e "AUTO:\n - Usa KVM cuando /dev/kvm es accesible; si no, TCG." ;;
            *KVM*) echo -e "KVM:\n - Casi velocidad nativa. Expone la CPU del host y KVM al invitado." ;;
            *TCG*) echo -e "TCG:\n - Emulación por software: muy lenta.\n - Útil para ocultar KVM o depurar el propio emulador." ;;
        esac' --preview-window=right:55%:wrap)
    case "$choice" in *KVM*) echo kvm ;; *TCG*) echo tcg ;; *) echo auto ;; esac
}

select_cpu_model() {
    local default="$1" choice
    choice=$(menu_fzf "Host (Rendimiento, expone CPU real)\nQEMU64 (Genérico / compatible / más sigiloso)" \
        --prompt="Modelo de CPU [${default}]: " \
        --preview='case {} in
            *Host*) echo -e "HOST:\n - Todas las instrucciones del host. Mejor rendimiento." ;;
            *QEMU64*) echo -e "QEMU64:\n - CPU genérica: más compatible con invitados antiguos\n   y menos pistas de virtualización (KVM sigue activo)." ;;
        esac' --preview-window=right:55%:wrap)
    case "$choice" in *Host*) echo host ;; *) echo qemu64 ;; esac
}

select_vga() {
    local default="$1" choice
    choice=$(menu_fzf "Std (Máxima compatibilidad)\nQXL (Spice / escritorios)\nVirtIO-GPU (Linux moderno)" \
        --prompt="Gráficos VGA [${default}]: " \
        --preview='case {} in
            *Std*) echo -e "STD:\n - VGA estándar, sin drivers. La opción más segura." ;;
            *QXL*) echo -e "QXL:\n - Mejor renderizado con Spice/VNC; requiere soporte en el invitado." ;;
            *VirtIO*) echo -e "VIRTIO-GPU:\n - Recomendado en Linux moderno; puede requerir drivers." ;;
        esac' --preview-window=right:55%:wrap)
    case "$choice" in *QXL*) echo qxl ;; *VirtIO*) echo virtio ;; *) echo std ;; esac
}

hostfwd_help_text() {
    cat <<'EOF'
🔁 REENVÍO DE PUERTOS — solo tiene sentido en modo NAT

  ¿PARA QUÉ SIRVE?
  En NAT la VM tiene internet pero NO es alcanzable desde el host. Un reenvío
  abre un puerto del host hacia la VM: ej. 2222:22 permite "ssh -p 2222 ..."
  desde tu ordenador al servicio SSH de la VM.

  FORMATO
  PUERTO_HOST:PUERTO_INVITADO        -> 2222:22, 8080:80
  IP:PUERTO_HOST:PUERTO_INVITADO     -> 0.0.0.0:8080:80 (avanzado)

  SEGURIDAD (importante)
  Por defecto QEMU enlaza el puerto en 0.0.0.0, es decir, CUALQUIER equipo
  de tu LAN podría conectarse. qemu4me lo enlaza en 127.0.0.1: solo tu
  ordenador. Usa la forma con IP solo si quieres exponerlo a tu red (0.0.0.0).

  LIMITACIÓN PARA NMAP
  Solo llegan los puertos reenviados: no puedes escanear libremente la VM.
  Para nmap completo desde el host usa red Bridge (virbr0), no NAT.

  SIN RED o BRIDGE: este ajuste no se aplica; la VM ya es alcanzable
  desde el host por su IP de virbr0 (o no es alcanzable en "Sin red").
EOF
}

ask_hostfwd() {
    local hf choice
    choice=$(menu_fzf "Ninguno (recomendado)\nSSH local (2222:22)\nPersonalizado / avanzado" \
        --prompt="Reenvío de puertos (NAT): " \
        --preview='case {} in
            *Ninguno*) echo -e "SIN REENVÍO:\n - La VM sale a internet pero el host no puede entrar.\n - No necesitas SSH: controla la VM por la ventana/VNC." ;;
            *SSH*) echo -e "SSH LOCAL (2222:22):\n - ssh <usuario>@127.0.0.1 -p 2222\n - Enlazado SOLO a localhost: nadie de tu LAN lo ve." ;;
            *) echo -e "PERSONALIZADO:\n - Formato: host:guest  (ej. 8080:80)\n - O IP:host:guest para elegir la interfaz (0.0.0.0 = exponer).\n - Varios separados por comas: 2222:22,8080:80" ;;
        esac' --preview-window=right:60%:wrap)
    case "$choice" in
        *Ninguno*) NEW_HOSTFWD="" ;;
        *SSH*)     NEW_HOSTFWD="2222:22" ;;
        *)
            hostfwd_help_text | sed 's/^/  /'
            read -rp "--> Reenvío (host:guest o IP:host:guest, vacío = ninguno): " hf
            NEW_HOSTFWD=$(echo "$hf" | tr -d '[:space:]')
            ;;
    esac
}

select_network_mode() {
    local default="$1" choice
    choice=$(menu_fzf "NAT (QEMU) - Internet sí, VM aislada\nBridge virbr0 (Laboratorio) - VMs se ven entre sí\nSin red - Aislamiento total\n⚠️ Puente a LAN física (Avanzado) - IP real, visible en tu red" \
        --prompt="Modo de red (actual: $default): " --ansi \
        --preview='case {} in
            *"NAT ("*) echo -e "NAT (QEMU) — por defecto en GENERAL:\n · INTERNET: sí, a través del host.\n · HOST → VM: NO, salvo reenvío de puertos (solo esos puertos).\n · NMAP desde el host: NO puedes escanear la VM (ni su IP 10.0.2.15).\n · VM ↔ VM: no (cada VM tiene su propio NAT).\n · RED FÍSICA: invisible. No requiere libvirt ni sudo.\n · Úsalo para uso normal; para pentest elige Bridge." ;;
            *Bridge*) echo -e "BRIDGE virbr0 — RECOMENDADO en LABORATORIO:\n · INTERNET: sí, vía NAT del host.\n · HOST → VM: SÍ, por su IP DHCP 192.168.122.x (host .1).\n · NMAP desde el host: SÍ -> nmap -sV <IP> y nmap 192.168.122.0/24.\n · VM ↔ VM: sí, mismo segmento aislado (atacante/víctima).\n · RED FÍSICA: NO; tu LAN no ve el laboratorio. Acceso seguro local.\n · Requiere libvirt/virbr0 (se prepara automáticamente)." ;;
            *"Sin red"*) echo -e "SIN RED (-net none):\n · INTERNET: no. HOST: no. OTRAS VMs: no.\n · NMAP/SSH desde el host: imposible (no hay interfaz de red).\n · Aislamiento total: análisis offline o malware que no debe salir.\n · Para conectarte usarás solo la consola gráfica/VNC." ;;
            *"Puente a LAN"*) echo -e "⚠️ PUENTE A RED FÍSICA (AVANZADO / NO RECOMENDADO):\n · INTERNET: sí, con IP real del router.\n · HOST → VM: sí. VM ↔ VM: sí. RED FÍSICA: VISIBLE para otros equipos.\n · NMAP: sí, pero tu VM también es escaneable desde la LAN.\n · Requiere sudo, corta la red unos segundos y NO funciona en Wi-Fi.\n · Se guarda backup en net-backup/ y se puede restaurar desde Configuración." ;;
        esac' --preview-window=right:55%:wrap)
    case "$choice" in
        *"NAT ("*) NET_MODE=nat; ask_hostfwd ;;
        *Bridge*)  NET_MODE=bridge; ensure_bridge_network ;;
        *"Sin red"*) NET_MODE=none ;;
        *"Puente a LAN"*) NET_MODE=lan; NEW_TAP=$(setup_lan_bridge "$VM_NAME") || return 1 ;;
        *) return 1 ;;
    esac
}

convert_ova() {
    local ova="$1" name="$2" file_size req_space idx vmdk target
    file_size=$(stat -c%s "$ova" 2>/dev/null || stat -f%z "$ova")
    req_space=$(( file_size * 3 ))
    check_free_space "$VM_STORAGE_DIR" "$req_space" || return 1
    echo -e "${AZUL_BRILLANTE}[+] Extrayendo OVA multi-disco...${RESET}"
    TMP_OVA_DIR=$(mktemp -d -t qemu4me-ova-XXXXXX)
    tar -xf "$ova" -C "$TMP_OVA_DIR" || return 1
    local vmdks=()
    mapfile -t vmdks < <(find "$TMP_OVA_DIR" -type f -name "*.vmdk" | sort)
    [ ${#vmdks[@]} -eq 0 ] && { echo -e "${ROJO}[!] No hay .vmdk dentro del OVA.${RESET}"; return 1; }
    IMPORT_EXTRA_DISKS=""
    for idx in "${!vmdks[@]}"; do
        vmdk="${vmdks[$idx]}"
        if [ "$idx" -eq 0 ]; then target="$VM_STORAGE_DIR/${name}.qcow2"
        else target="$VM_STORAGE_DIR/${name}-disk${idx}.qcow2"; IMPORT_EXTRA_DISKS+="disk${idx},"; fi
        echo -e "  └─ $(basename "$vmdk") -> $(basename "$target")"
        qemu-img convert -f vmdk -O qcow2 "$vmdk" "$target" || return 1
    done
    IMPORT_EXTRA_DISKS="${IMPORT_EXTRA_DISKS%,}"
    rm -rf "$TMP_OVA_DIR"; TMP_OVA_DIR=""
    IMPORT_PRIMARY_DISK="$VM_STORAGE_DIR/${name}.qcow2"
}

# ==============================================================================
# Asistente de creación (perfiles General / Laboratorio)
# ==============================================================================
start_and_report() {
    local name="$1" log="$CONFIG_DIR/$1.log" mac ip i
    load_vm_meta "$name" || return 1
    echo -e "${AZUL_BRILLANTE}[+] Iniciando la VM '$name' en segundo plano...${RESET}"
    setsid nohup "$VM_CONFIG_DIR/$name.sh" >"$log" 2>&1 < /dev/null &
    sleep 3
    if ! pgrep -f "qemu-system-x86_64.*-name $name" >/dev/null; then
        echo -e "${ROJO}[!] La VM no pudo iniciarse. Revisa: $log${RESET}"
        tail -n 15 "$log"
        return 1
    fi
    echo -e "${VERDE}[✓] ACTIVA (PID: $(pgrep -f "qemu.*-name $name" | head -1))${RESET}"
    echo -e "  ├─ MAC: \e[33m${META[MAC]}\e[0m"
    echo -e "  ├─ Red: ${META[NETWORK]}$([[ -n "${META[HOSTFWD]}" ]] && echo " | reenvío ${META[HOSTFWD]}")"
    ip=$(get_vm_ip_address "${META[MAC]}" "${META[NETWORK]}")
    if [[ "${META[NETWORK]}" != "nat" ]]; then
        echo -en "  └─ Buscando IP asignada por DHCP "
        for i in {1..15}; do
            [[ "$ip" != *"No detectada"* ]] && break
            echo -n "."; sleep 3
            ip=$(get_vm_ip_address "${META[MAC]}" "${META[NETWORK]}")
        done
        echo ""
    fi
    echo -e "  └─ IP: ${VERDE}$ip${RESET}\n"
}

create_vm() {
    local profile="${1:-}" mode="${2:-iso}" preset="${3:-}" preset_iso="${4:-}"
    local raw name guest iso="" ram cpus disk_size="" firmware tpm="no" disk_ctrl
    local virtio_iso="no" net_display pcap="no" image_attached="no" def_fw def_ctrl def_net req fw_disk=""
    show_logo
    echo -e "${AMARILLO}--- Crear Máquina Virtual ---${RESET}\n"

    read -rp "--> Nombre de la VM: " raw
    name=$(sanitize_name "$raw")
    VM_NAME="$name"
    IMPORT_EXTRA_DISKS=""
    if [[ -z "$name" || -f "$VM_CONFIG_DIR/$name.conf" || -f "$VM_CONFIG_DIR/$name.sh" ]]; then
        echo -e "${ROJO}[!] Nombre inválido o la VM ya existe.${RESET}"
        read -rp "Presiona Enter..."; return
    fi

    if [[ -z "$profile" ]]; then
        profile=$(select_profile)
        case "$profile" in
            *Laboratorio*) profile="lab" ;;
            *General*)     profile="general" ;;
            *)             profile="" ;;
        esac
    fi
    [[ -n "$profile" ]] || { read -rp "Presiona Enter..."; return; }
    guest=$(select_guest_os linux)
    [[ -n "$guest" ]] || guest="linux"

    case "$mode" in
        disk)
            [[ -f "$preset" ]] || { echo -e "${ROJO}[!] Imagen no encontrada.${RESET}"; read -rp "Presiona Enter..."; return; }
            [[ "$preset" == "$VM_STORAGE_DIR/$name.qcow2" ]] || cp -- "$preset" "$VM_STORAGE_DIR/$name.qcow2"
            fw_disk="$VM_STORAGE_DIR/$name.qcow2"
            ;;
        ova)
            convert_ova "$preset" "$name" || { read -rp "Presiona Enter..."; return; }
            fw_disk="${IMPORT_PRIMARY_DISK:-}"
            ;;
        *)
            local disk_ready="no" imported=""
            if [[ -n "$preset_iso" ]]; then
                iso="$preset_iso"
            else
                iso=$(select_image "Selecciona ISO o disco para instalar:" "iso ova qcow2 img raw vmdk" "yes")
            fi
            [[ -n "$iso" ]] || { read -rp "Presiona Enter..."; return; }
            case "$iso" in
                *.qcow2|*.img|*.raw|*.vmdk)
                    echo -e "${AZUL_BRILLANTE}[+] Importando disco: $(basename "$iso")${RESET}"
                    req=$(stat -c %s "$iso" 2>/dev/null || echo 0)
                    check_free_space "$VM_STORAGE_DIR" "$req" || { read -rp "Presiona Enter..."; return; }
                    imported=$(prepare_disk_image "$iso") || {
                        echo -e "${ROJO}[!] No se pudo importar el disco.${RESET}"
                        read -rp "Presiona Enter..."; return
                    }
                    cp -- "$imported" "$VM_STORAGE_DIR/$name.qcow2" || {
                        rm -rf "$(dirname "$imported")"
                        echo -e "${ROJO}[!] No se pudo copiar el disco.${RESET}"
                        read -rp "Presiona Enter..."; return
                    }
                    rm -rf "$(dirname "$imported")"
                    fw_disk="$VM_STORAGE_DIR/$name.qcow2"
                    iso=""; disk_ready="yes"
                    ;;
                *.ova)
                    convert_ova "$iso" "$name" || { read -rp "Presiona Enter..."; return; }
                    fw_disk="${IMPORT_PRIMARY_DISK:-}"
                    iso=""; disk_ready="yes"
                    ;;
                NONE) iso="" ;;
                *) ISO_PATH="$iso"; image_attached="yes" ;;
            esac
            if [[ "$disk_ready" == "no" ]]; then
                disk_size=$(select_disk_size)
                req=$(( disk_size * 1073741824 ))
                check_free_space "$VM_STORAGE_DIR" "$req" || { read -rp "Presiona Enter..."; return; }
                echo -e "${AZUL_BRILLANTE}[+] Creando disco QCOW2...${RESET}"
                if ! qemu-img create -f qcow2 "$VM_STORAGE_DIR/$name.qcow2" "${disk_size}G"; then
                    echo -e "${ROJO}[!] No se pudo crear el disco.${RESET}"
                    read -rp "Presiona Enter..."; return
                fi
            fi
            ;;
    esac

    ram=$(select_ram)
    cpus=$(select_cpus)

    if [[ "$profile" == lab && "$guest" != windows ]]; then def_fw="bios"; else def_fw="$DEFAULT_FIRMWARE"; fi
    # En discos ya instalados el firmware viene marcado en la tabla de
    # particiones: lo detectamos y lo aplicamos sin preguntar.
    local fw_context="" detected_fw=""
    [[ -n "$fw_disk" ]] && detected_fw=$(detect_disk_firmware "$fw_disk") || detected_fw=""
    if [[ -n "$detected_fw" ]]; then
        echo -e "${AZUL_BRILLANTE}[i] Firmware detectado en el disco: ${detected_fw^^} (tabla de particiones).${RESET}"
        echo -e "${GRIS_CLARO}    Si no arranca, cámbialo en Editar Recursos → Firmware.${RESET}"
        firmware="$detected_fw"
    else
        [[ -n "$fw_disk" ]] && fw_context="disk"
        firmware=$(select_firmware "$def_fw" "$fw_context")
    fi
    if [[ "$firmware" == "uefi" ]]; then
        ensure_optional_deps uefi
        if [[ -z "$OVMF_CODE_PATH" ]]; then
            echo -e "${AMARILLO}[!] OVMF no disponible; se usará BIOS.${RESET}"
            firmware="bios"
        fi
    fi

    if [[ "$guest" == windows ]]; then
        if confirm_action "--> ¿Habilitar TPM 2.0 (swtpm)? Necesario para Windows 11" "Sí" "$(tpm_help_text)"; then
            ensure_optional_deps tpm
            command -v swtpm &>/dev/null && tpm="yes"
        fi
    elif [[ "$profile" != lab ]] && confirm_action "--> ¿Habilitar TPM 2.0 (swtpm)?" "No" "$(tpm_help_text)"; then
        ensure_optional_deps tpm
        command -v swtpm &>/dev/null && tpm="yes"
    fi

    detect_virtio_iso || true
    if [[ "$guest" == windows && -z "$VIRTIO_ISO_PATH" ]]; then def_ctrl="ide"; else def_ctrl="virtio"; fi
    disk_ctrl=$(select_disk_ctrl "$def_ctrl")
    if [[ "$guest" == windows && "$disk_ctrl" == "virtio" ]]; then
        if [[ -n "$VIRTIO_ISO_PATH" ]]; then
            confirm_action "--> ¿Adjuntar ISO de drivers VirtIO ($(basename "$VIRTIO_ISO_PATH"))?" "Sí" && virtio_iso="yes"
        else
            echo -e "${AMARILLO}[!] Sin ISO de drivers VirtIO: Windows no verá el disco.${RESET}"
        fi
    fi

    NEW_HOSTFWD=""; NEW_TAP=""
    [[ "$profile" == lab ]] && def_net="bridge" || def_net="$DEFAULT_NETWORK"
    select_network_mode "$def_net" || { read -rp "Presiona Enter..."; return; }

    net_display=$(menu_fzf "Default GTK/SDL GUI\nHeadless / Sin GUI\nVNC Server :1 (solo localhost)" \
        --prompt="Modo de pantalla: " \
        --preview='case {} in
            *Default*) echo -e "VENTANA NATIVA (GTK/SDL):\n - Una ventana en tu escritorio. No expone ningún puerto.\n - La opción más cómoda para instalar el SO." ;;
            *Headless*) echo -e "HEADLESS (-display none):\n - Sin ventana: interactúas por SSH desde el host.\n - Ideal para VMs de laboratorio ya instaladas (ahorra recursos).\n - Requiere red Bridge/NAT+reenvío y servidor SSH en el invitado." ;;
            *VNC*) echo -e "VNC :1 -> 127.0.0.1:5901:\n - Consola gráfica accesible SOLO desde tu ordenador.\n - Sin contraseña: si lo expusieras, cualquiera podría entrar.\n - Conecta con: vncviewer 127.0.0.1:5901" ;;
        esac' --preview-window=right:55%:wrap)
    case "$net_display" in
        *Headless*) net_display="none" ;; *VNC*) net_display="vnc" ;; *) net_display="default" ;;
    esac

    confirm_action "--> ¿Activar captura PCAP nativa?" "No" "$(pcap_help_text)" && pcap="yes"
    warn_tcg

    META=(
        [NAME]="$name" [PROFILE]="$profile" [GUEST_OS]="$guest" [FIRMWARE]="$firmware"
        [TPM]="$tpm" [DISK_CTRL]="$disk_ctrl" [NETWORK]="$NET_MODE" [MAC]="$(generate_mac)"
        [HOSTFWD]="$NEW_HOSTFWD"
        [ISO_PATH]="$([[ "$image_attached" == yes ]] && echo "$iso" || echo "")"
        [ISO_ATTACHED]="$image_attached" [VIRTIO_ISO]="$virtio_iso" [DISPLAY]="$net_display"
        [RAM]="$ram" [CPUS]="$cpus" [DISK_SIZE]="${disk_size:-0}" [ACCEL]="$(detect_accel)"
        [ACCEL_MODE]="auto" [CPU_MODEL]="host" [VGA]="std" [SSH_USER]="user"
        [CREATED]="$(date +%F)" [NOTES]="" [EXTRA_DISKS]="${IMPORT_EXTRA_DISKS:-}" [EXTRA_ISOS]=""
        [PCAP]="$pcap" [TAP_IFACE]="${NEW_TAP:-}"
    )
    save_vm_meta
    generate_vm_script "$name"
    echo -e "${VERDE}[✓] VM '$name' registrada (perfil: $profile, red: $NET_MODE).${RESET}"

    if confirm_action "--> ¿Deseas arrancar la VM '$name' ahora?" "Sí"; then
        start_and_report "$name"
    fi
    read -rp "Presiona Enter para continuar..."
}

# ==============================================================================
# Importación, clonación y bundles
# ==============================================================================
# Detecta el firmware con que se instaló un disco leyendo solo su primer MB.
# Devuelve 'uefi' si hay GPT con partición ESP, 'bios' si es MBR.
detect_disk_firmware() {
    local image="$1" tmpdir head
    command -v qemu-img >/dev/null 2>&1 || return 1
    tmpdir=$(mktemp -d -p "$VM_STORAGE_DIR" .fwdetect-XXXXXX) || return 1
    head="$tmpdir/head.bin"
    if ! qemu-img dd -O raw if="$image" of="$head" bs=512 count=2048 >/dev/null 2>&1; then
        rm -rf "$tmpdir"; return 1
    fi
    local fw=""
    if grep -aq 'EFI PART' "$head"; then
        # GUID de EFI System Partition: C12A7328-F81F-11D2-BA4B-00A0C93EC93B
        if od -An -tx1 -j 1024 -N 16384 "$head" | tr -s ' ' | grep -qi '28 73 2a c1 1f f8 d2 11'; then
            fw="uefi"
        else
            fw="uefi"   # GPT sin ESP: UEFI sigue siendo la apuesta segura
        fi
    else
        fw="bios"       # MBR sin partición EFI
    fi
    rm -rf "$tmpdir"
    [[ -n "$fw" ]] && { echo "$fw"; return 0; }
    return 1
}

# Deja un QCOW2 listo en un temporal de VM_STORAGE_DIR e imprime su ruta.
# Quien llama debe borrar el directorio: rm -rf "$(dirname "$target")".
prepare_disk_image() {
    local path="$1" tmpdir target
    tmpdir=$(mktemp -d -p "$VM_STORAGE_DIR" .import-XXXXXX) || return 1
    target="$tmpdir/disk.qcow2"
    if [[ "$path" == *.qcow2 ]]; then
        cp -- "$path" "$target" || { rm -rf "$tmpdir"; return 1; }
    elif qemu-img convert -O qcow2 "$path" "$target"; then
        :
    else
        rm -rf "$tmpdir"; return 1
    fi
    printf '%s\n' "$target"
}

import_image_menu() {
    local choice path raw name target
    show_logo
    echo -e "${AMARILLO}--- Importar imagen / Bundle ---${RESET}\n"
    choice=$(menu_fzf "1. Importar imagen (QCOW2 / IMG / RAW / VMDK / OVA)\n2. Importar Bundle (.tar.gz)\n3. Volver" \
        --prompt="Acción: " --preview='case {} in
            1*) echo -e "Convierte la imagen a QCOW2 y te guía por el asistente de creación." ;;
            2*) echo -e "Restaura un bundle exportado por QEMU4ME (tar con rutas absolutas)." ;;
            *) echo -e "Volver al menú principal." ;;
        esac')
    case "$choice" in
        1*)
            path=$(select_image "Selecciona imagen a importar:" "ova qcow2 img raw vmdk" "no")
            [[ -z "$path" || "$path" == "NONE" ]] && return
            if [[ "$path" == *.ova ]]; then
                create_vm general ova "$path"
            else
                echo -e "${AZUL_BRILLANTE}[+] Convirtiendo a QCOW2...${RESET}"
                target=$(prepare_disk_image "$path") || {
                    echo -e "${ROJO}[!] No se pudo importar la imagen.${RESET}"
                    read -rp "Presiona Enter..."; return
                }
                create_vm general disk "$target"
                rm -rf "$(dirname "$target")"
            fi
            ;;
        2*) import_bundle ;;
        *) return ;;
    esac
}

export_bundle() {
    local vm_name="$1" export_tar="$HOME/${1}_bundle.tar.gz" d
    show_logo
    echo -e "${AMARILLO}--- Exportar Bundle (.tar.gz) ---${RESET}\n"
    load_vm_meta "$vm_name" || return
    [[ -f "$VM_CONFIG_DIR/$vm_name.conf" ]] || save_vm_meta
    local files_to_pack=("$VM_CONFIG_DIR/$vm_name.sh" "$VM_CONFIG_DIR/$vm_name.conf")
    for d in "$VM_STORAGE_DIR/${vm_name}"*.qcow2; do
        [[ -f "$d" ]] && files_to_pack+=("$d")
    done
    tar -czvf "$export_tar" "${files_to_pack[@]}"
    echo -e "${VERDE}[✓] Bundle exportado en: $export_tar${RESET}"
    read -rp "Presiona Enter..."
}

import_bundle() {
    local bundle path name
    show_logo
    echo -e "${AMARILLO}--- Importar Bundle (.tar.gz) ---${RESET}\n"
    read -rp "--> Ruta completa del .tar.gz: " bundle
    [[ -f "$bundle" ]] || { echo -e "${ROJO}[!] El archivo no existe.${RESET}"; read -rp "Presiona Enter..."; return; }
    tar -xzvf "$bundle" -C /
    for path in "$VM_CONFIG_DIR"/*.conf; do
        [[ -f "$path" ]] || continue
        name=$(basename "$path" .conf)
        load_vm_meta "$name" && generate_vm_script "$name"
    done
    echo -e "${VERDE}[✓] Importación completada.${RESET}"
    read -rp "Presiona Enter..."
}

clone_vm() {
    local src raw name clone_disk tap="" vms
    show_logo
    echo -e "${AMARILLO}--- Clonación Rápida (Linked Clone) ---${RESET}\n"
    vms=$(list_vms)
    [[ -n "$vms" ]] || { echo -e "${ROJO}[!] No hay VMs registradas.${RESET}"; read -rp "Presiona Enter..."; return; }
    src=$(menu_fzf "$vms" --prompt="Selecciona VM origen: " --preview="cat \"$VM_CONFIG_DIR/{}.conf\" 2>/dev/null || cat \"$VM_CONFIG_DIR/{}.sh\" 2>/dev/null")
    [[ -z "$src" ]] && return
    load_vm_meta "$src" || return
    [[ -f "$VM_STORAGE_DIR/$src.qcow2" ]] || { echo -e "${ROJO}[!] Disco base no encontrado.${RESET}"; read -rp "Presiona Enter..."; return; }

    read -rp "--> Nombre del clon: " raw
    name=$(sanitize_name "$raw")
    if [[ -z "$name" || -f "$VM_CONFIG_DIR/$name.conf" || -f "$VM_CONFIG_DIR/$name.sh" ]]; then
        echo -e "${ROJO}[!] Nombre inválido o ya existente.${RESET}"; read -rp "Presiona Enter..."; return
    fi
    clone_disk="$VM_STORAGE_DIR/${name}.qcow2"
    qemu-img create -f qcow2 -b "$VM_STORAGE_DIR/$src.qcow2" -F qcow2 "$clone_disk" || return
    META[NAME]="$name"
    META[MAC]="$(generate_mac)"
    META[HOSTFWD]=""
    META[CREATED]="$(date +%F)"
    META[TAP_IFACE]=""
    if [[ "${META[NETWORK]}" == "lan" ]]; then
        VM_NAME="$name"
        tap=$(setup_lan_bridge "$name") || { META[NETWORK]="nat"; echo -e "${AMARILLO}[!] Clon cambiado a NAT.${RESET}"; }
        META[TAP_IFACE]="$tap"
    fi
    save_vm_meta
    generate_vm_script "$name"
    echo -e "${VERDE}[✓] Clon vinculado '$name' creado.${RESET}"
    read -rp "Presiona Enter..."
}

# ==============================================================================
# Información y control de VMs existentes
# ==============================================================================
show_vm_header() {
    local vm_name="$1" profile_label mac ip disk_size status_socket
    load_vm_meta "$vm_name" || return 1
    [[ "${META[PROFILE]}" == "lab" ]] && profile_label="Laboratorio (Pentest)" || profile_label="General"
    mac="${META[MAC]:-Desconocida}"
    ip=$(get_vm_ip_address "$mac" "${META[NETWORK]:-nat}")
    disk_size="N/A"
    [[ -f "$VM_STORAGE_DIR/${vm_name}.qcow2" ]] && disk_size=$(du -sh "$VM_STORAGE_DIR/${vm_name}.qcow2" | cut -f1)
    if [[ -S "$QMP_DIR/${vm_name}-monitor.sock" ]]; then
        status_socket="${VERDE}ACTIVO${RESET}"
    else
        status_socket="${ROJO}INACTIVO${RESET}"
    fi
    echo -e "${AZUL_OSCURO}==========================================================${RESET}"
    echo -e "\e[1m  VM: \e[33m$vm_name\e[0m  |  Perfil: \e[36m$profile_label\e[0m"
    echo -e "  ├─ Invitado: ${META[GUEST_OS]:-linux} | Firmware: ${META[FIRMWARE]:-bios} | TPM: ${META[TPM]:-no} | Disco: ${META[DISK_CTRL]:-ide}"
    echo -e "  ├─ Red: ${META[NETWORK]:-nat}$([[ -n "${META[HOSTFWD]}" ]] && echo " | hostfwd: ${META[HOSTFWD]}")"
    echo -e "  ├─ MAC: $mac | IP: ${VERDE}$ip${RESET}"
    echo -e "  ├─ RAM: ${META[RAM]} MB | vCPUs: ${META[CPUS]} | ISO: ${META[ISO_PATH]:-ninguna}"
    echo -e "  ├─ Tamaño disco: $disk_size | PCAP: ${META[PCAP]:-no}"
    echo -e "  ├─ Acel: ${META[ACCEL_MODE]:-auto} | CPU: ${META[CPU_MODEL]:-host} | VGA: ${META[VGA]:-std} | SSH: ${META[SSH_USER]:-user}"
    echo -e "  └─ Monitor QEMU: $status_socket"
    echo -e "${AZUL_OSCURO}==========================================================${RESET}\n"
}

memory_dump() {
    local vm_name="$1" socket="$QMP_DIR/$1-monitor.sock" dump_path
    [[ -S "$socket" ]] || { echo -e "${ROJO}[!] Monitor inactivo: arranca la VM primero.${RESET}"; read -rp "Presiona Enter..."; return; }
    read -rp "--> Ruta de guardado del dump: " dump_path
    [[ -z "$dump_path" ]] && return
    send_qmp_cmd "$socket" "pmemsave 0 0x10000000 $dump_path"
    echo -e "${VERDE}[✓] Dump enviado.${RESET}"
    read -rp "Presiona Enter..."
}

quick_access_menu() {
    local vm_name="$1" script_path="$VM_CONFIG_DIR/$1.sh" fwd_rules rule hport
    local labels=() cmds=() idx CHOICE ssh_user net ip rule_list
    show_logo
    show_vm_header "$vm_name"
    echo -e "${AMARILLO}--- Atajos y Acceso Rápido (SSH / nmap) ---${RESET}\n"
    load_vm_meta "$vm_name" || return
    ssh_user="${META[SSH_USER]:-user}"
    net="${META[NETWORK]:-nat}"
    fwd_rules="${META[HOSTFWD]:-}"
    if [[ -n "$fwd_rules" ]]; then
        IFS=',' read -ra rule_list <<< "$fwd_rules"
        for rule in "${rule_list[@]}"; do
            [[ -z "$rule" ]] && continue
            hport=$(awk -F: '{print $(NF-1)}' <<< "$rule")
            labels+=("SSH al puerto reenviado $hport (localhost)")
            cmds+=("ssh ${ssh_user}@127.0.0.1 -p $hport")
            labels+=("nmap al puerto reenviado $hport (localhost)")
            cmds+=("nmap -sV -p $hport 127.0.0.1")
        done
    elif [[ "$net" == "nat" ]]; then
        echo -e "${AMARILLO}[i] NAT sin reenvío: el host NO puede alcanzar la VM.${RESET}"
        echo -e "${AMARILLO}    Para nmap libre desde el host, cambia la red a Bridge (virbr0).${RESET}\n"
    fi
    ip=$(get_vm_ip_address "${META[MAC]}" "$net")
    if [[ "$net" == "bridge" || "$net" == "lan" ]] && [[ "$ip" != *"No detectada"* ]]; then
        ip="${ip%% *}"
        labels+=("nmap rápido a la VM ($ip)")
        cmds+=("nmap -sV $ip")
        labels+=("nmap completo a la VM ($ip)")
        cmds+=("nmap -sV -sC $ip")
        labels+=("SSH directo a la VM ($ip)")
        cmds+=("ssh ${ssh_user}@$ip")
    fi
    if [[ "$net" == "bridge" ]]; then
        labels+=("nmap a TODO el laboratorio (192.168.122.0/24)")
        cmds+=("nmap -sV 192.168.122.0/24")
    fi
    if [[ "$net" == "none" ]]; then
        echo -e "${AMARILLO}[i] Sin red: la VM está aislada; no hay comandos de red para copiar.${RESET}\n"
    fi
    labels+=("Copiar comando de ejecución directo")
    cmds+=("$script_path")
    CHOICE=$(menu_fzf "$(printf "%s\n" "${labels[@]}")" --prompt="Comando a copiar: " \
        --preview='case {} in
            *SSH*) echo -e "SSH:\n - Necesita servidor SSH arrancado en el invitado.\n - Usa el usuario SSH configurado en Editar Recursos." ;;
            *nmap*) echo -e "NMAP:\n - Se ejecuta en TU ordenador (host), no dentro de la VM.\n - -sV detecta versiones; -sC ejecuta scripts por defecto.\n - Solo Bridge/LAN permiten escanear la VM sin reenvíos." ;;
            *ejecución*) echo -e "ARRANQUE DIRECTO:\n - Ruta al script .sh generado; se copia tal cual." ;;
        esac' --preview-window=right:55%:wrap)
    [[ -z "$CHOICE" ]] && return
    for idx in "${!labels[@]}"; do
        if [[ "${labels[$idx]}" == "$CHOICE" ]]; then
            copy_to_clipboard "${cmds[$idx]}"
            read -rp "Presiona Enter..."; return
        fi
    done
}

qmp_control_menu() {
    local vm_name="$1" monitor_socket="$QMP_DIR/$1-monitor.sock" CMD_CHOICE i
    if [[ ! -S "$monitor_socket" ]]; then
        echo -e "${ROJO}[!] Socket del monitor inactivo. ¿Está corriendo la VM?${RESET}"
        read -rp "Presiona Enter..."; return
    fi
    while true; do
        show_logo
        show_vm_header "$vm_name"
        echo -e "${AMARILLO}--- Control QEMU / Monitor ---${RESET}\n"
        CMD_CHOICE=$(menu_fzf "1. Pausar VM (stop)\n2. Reanudar VM (cont)\n3. Reiniciar (system_reset)\n4. Memory Dump\n5. Apagado limpio (system_powerdown)\n6. Consola Interactiva\n7. Volver" \
            --prompt="Comando: " --preview='case {} in
                1*) echo -e "PAUSAR (stop): congela la CPU. Útil antes de volcar memoria." ;;
                2*) echo -e "REANUDAR (cont): continúa desde el estado pausado." ;;
                3*) echo -e "REINICIO DURO (system_reset): como pulsar reset; NO guarda cambios." ;;
                4*) echo -e "MEMORY DUMP (pmemsave): vuelca los primeros 256 MB de RAM.\n - Para Volatility; si la VM tiene más RAM, el volcado es parcial." ;;
                5*) echo -e "APAGADO LIMPIO (system_powerdown): pide ACPI shutdown y espera 10 s.\n - Si no responde, el gestor mata el proceso (puede perder datos)." ;;
                6*) echo -e "Consola directa sobre el socket del monitor." ;;
                *) echo -e "Volver al menú anterior." ;;
            esac' --preview-window=right:50%:wrap)
        case "$CMD_CHOICE" in
            1*) send_qmp_cmd "$monitor_socket" "stop" ;;
            2*) send_qmp_cmd "$monitor_socket" "cont" ;;
            3*) send_qmp_cmd "$monitor_socket" "system_reset" ;;
            4*) memory_dump "$vm_name" ;;
            5*)
                send_qmp_cmd "$monitor_socket" "system_powerdown"
                for i in {1..10}; do
                    pgrep -f "qemu-system-x86_64.*-name $vm_name" >/dev/null || break
                    sleep 1
                done
                if pgrep -f "qemu-system-x86_64.*-name $vm_name" >/dev/null; then
                    pkill -f "qemu-system-x86_64.*-name $vm_name" 2>/dev/null || true
                fi
                rm -f "$QMP_DIR/${vm_name}"*.sock
                echo -e "${VERDE}[✓] VM apagada.${RESET}"
                read -rp "Presiona Enter..."
                ;;
            6*)
                if command -v socat &>/dev/null; then socat - "UNIX-CONNECT:$monitor_socket" || true
                else nc -U "$monitor_socket" || true; fi
                ;;
            *) break ;;
        esac
    done
}

manage_snapshots() {
    local vm_name="$1" primary_disk="$VM_STORAGE_DIR/$1.qcow2" SNAP_ACTION RAW_SNAP SNAP_NAME TARGET_SNAP
    local SNAPS=()
    if [[ ! -f "$primary_disk" ]]; then
        echo -e "${ROJO}[!] No se encontró el disco principal.${RESET}"; read -rp "Presiona Enter..."; return
    fi
    while true; do
        show_logo
        show_vm_header "$vm_name"
        echo -e "${AMARILLO}--- Gestión de Snapshots ---${RESET}\n"
        SNAP_ACTION=$(menu_fzf "1. Crear Snapshot\n2. Listar Snapshots\n3. Restaurar Snapshot\n4. Eliminar Snapshot\n5. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Guarda un punto de restauración del disco." ;;
                2*) echo -e "Lista las instantáneas del QCOW2." ;;
                3*) echo -e "Regresa el disco a una instantánea." ;;
                4*) echo -e "Borra permanentemente una instantánea." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:40%:wrap)
        case "$SNAP_ACTION" in
            1*)
                read -rp "--> Nombre del Snapshot: " RAW_SNAP
                SNAP_NAME=$(sanitize_name "$RAW_SNAP")
                [[ -n "$SNAP_NAME" ]] && { qemu-img snapshot -c "$SNAP_NAME" "$primary_disk"; echo -e "${VERDE}[✓] Snapshot creado.${RESET}"; }
                read -rp "Presiona Enter..."
                ;;
            2*) qemu-img snapshot -l "$primary_disk" || echo "Sin snapshots."; read -rp "Presiona Enter..." ;;
            3*|4*)
                mapfile -t SNAPS < <(qemu-img snapshot -l "$primary_disk" | tail -n +3 | awk '{print $2}')
                if [ ${#SNAPS[@]} -eq 0 ]; then echo -e "${ROJO}[!] No hay snapshots.${RESET}"
                else
                    TARGET_SNAP=$(menu_fzf "$(printf "%s\n" "${SNAPS[@]}")" --prompt="Selecciona snapshot: ")
                    if [[ -n "$TARGET_SNAP" ]]; then
                        if [[ "$SNAP_ACTION" == 3* ]]; then
                            qemu-img snapshot -a "$TARGET_SNAP" "$primary_disk"; echo -e "${VERDE}[✓] Restaurado.${RESET}"
                        else
                            qemu-img snapshot -d "$TARGET_SNAP" "$primary_disk"; echo -e "${VERDE}[✓] Eliminado.${RESET}"
                        fi
                    fi
                fi
                read -rp "Presiona Enter..."
                ;;
            *) break ;;
        esac
    done
}

append_csv() {
    local cur="$1" val="$2"
    [[ -z "$cur" ]] && echo "$val" || echo "$cur,$val"
}

graceful_shutdown() {
    local vm_name="$1" socket="$QMP_DIR/$1-monitor.sock" i
    if [[ -S "$socket" ]]; then
        send_qmp_cmd "$socket" "system_powerdown"
        for i in {1..10}; do
            pgrep -f "qemu-system-x86_64.*-name $vm_name" >/dev/null || break
            sleep 1
        done
    fi
    if pgrep -f "qemu-system-x86_64.*-name $vm_name" >/dev/null; then
        pkill -f "qemu-system-x86_64.*-name $vm_name" 2>/dev/null || true
    fi
    rm -f "$QMP_DIR/${vm_name}"*.sock
    echo -e "${VERDE}[✓] VM '$vm_name' apagada.${RESET}"
    read -rp "Presiona Enter..."
}

toggle_iso() {
    local vm_name="$1" iso
    load_vm_meta "$vm_name" || return
    if [[ "${META[ISO_ATTACHED]}" == "yes" ]]; then
        META[ISO_ATTACHED]="no"
        META[ISO_PATH]=""
        echo -e "${VERDE}[✓] ISO expulsada. La VM arrancará desde disco.${RESET}"
    else
        iso=$(select_image "Selecciona ISO a adjuntar:" "iso ova" "no")
        [[ -z "$iso" || "$iso" == "NONE" ]] && return
        if [[ "$iso" == *.ova ]]; then
            echo -e "${AMARILLO}[!] Los OVA no se pueden adjuntar como CD-ROM; impórtalos como VM.${RESET}"
            read -rp "Presiona Enter..."; return
        fi
        META[ISO_PATH]="$iso"
        META[ISO_ATTACHED]="yes"
        echo -e "${VERDE}[✓] ISO '$iso' adjuntada. Reinicia la VM para usarla.${RESET}"
    fi
    save_vm_meta
    generate_vm_script "$vm_name"
    read -rp "Presiona Enter..."
}

attach_resources() {
    local vm_name="$1" action label sec_size sec_path iso
    show_logo
    show_vm_header "$vm_name"
    echo -e "${AMARILLO}--- Gestión de Recursos (Discos e ISOs) ---${RESET}\n"
    action=$(menu_fzf "1. Adjuntar Disco Secundario QCOW2\n2. Cambiar ISO principal\n3. Adjuntar ISO adicional\n4. Volver" \
        --prompt="Acción: " --preview='case {} in
            1*) echo -e "Crea y conecta un disco nuevo." ;;
            2*) echo -e "Sustituye la ISO desde la que arranca la VM." ;;
            3*) echo -e "Añade otra ISO como unidad adicional." ;;
            *) echo -e "Volver." ;;
        esac' --preview-window=right:40%:wrap)
    load_vm_meta "$vm_name" || return
    case "$action" in
        1*)
            read -rp "--> Identificador del disco extra: " label
            label=$(sanitize_name "$label")
            [[ -z "$label" ]] && return
            sec_size=$(select_disk_size)
            sec_path="$VM_STORAGE_DIR/${vm_name}-${label}.qcow2"
            qemu-img create -f qcow2 "$sec_path" "${sec_size}G"
            META[EXTRA_DISKS]=$(append_csv "${META[EXTRA_DISKS]:-}" "$label")
            echo -e "${VERDE}[✓] Disco secundario añadido.${RESET}"
            ;;
        2*)
            iso=$(select_image "Selecciona ISO principal:" "iso" "no")
            [[ -z "$iso" || "$iso" == "NONE" ]] && return
            META[ISO_PATH]="$iso"; META[ISO_ATTACHED]="yes"
            echo -e "${VERDE}[✓] ISO principal actualizada. Reinicia la VM.${RESET}"
            ;;
        3*)
            iso=$(select_image "Selecciona ISO adicional:" "iso" "no")
            [[ -z "$iso" || "$iso" == "NONE" ]] && return
            META[EXTRA_ISOS]=$(append_csv "${META[EXTRA_ISOS]:-}" "$iso")
            echo -e "${VERDE}[✓] ISO adicional vinculada.${RESET}"
            ;;
        *) return ;;
    esac
    save_vm_meta
    generate_vm_script "$vm_name"
    read -rp "Presiona Enter..."
}

edit_vm_resources() {
    local vm_name="$1" action fw tpm ctrl ram cpus ans display old_net tap guest notes mode vga ssh_user
    VM_NAME="$vm_name"
    while true; do
        show_logo
        show_vm_header "$vm_name"
        echo -e "${AMARILLO}--- Editar Recursos de '$vm_name' ---${RESET}\n"
        action=$(menu_fzf "1. RAM y vCPUs\n2. Firmware / TPM / Controladora / VGA\n3. Red y reenvío de puertos\n4. Modo de pantalla\n5. Captura PCAP\n6. Invitado y notas\n7. Restaurar red del host (puente LAN)\n8. Aceleración (KVM/TCG) y CPU\n9. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Modifica memoria y CPUs; requiere reiniciar la VM." ;;
                2*) echo -e "BIOS/UEFI, TPM 2.0 (swtpm), IDE/VirtIO y VGA." ;;
                3*) echo -e "NAT / virbr0 / sin red / puente a LAN, con consecuencias visibles." ;;
                4*) echo -e "GUI, VNC (:1) o headless." ;;
                5*) echo -e "Activa o desactiva el volcado PCAP del tráfico." ;;
                6*) echo -e "Etiqueta del invitado y notas libres." ;;
                7*) echo -e "Deshace un puente a red física y devuelve la IP al host." ;;
                8*) echo -e "Auto/KVM/TCG y CPU host/qemu64. TCG oculta KVM pero es muy lento." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
        case "$action" in
            1*)
                ram=$(select_ram); cpus=$(select_cpus)
                META[RAM]="$ram"; META[CPUS]="$cpus"
                ;;
            2*)
                fw=$(select_firmware "${META[FIRMWARE]}" edit)
                if [[ "$fw" == "uefi" ]]; then
                    ensure_optional_deps uefi
                    [[ -n "$OVMF_CODE_PATH" ]] && META[FIRMWARE]=uefi || { META[FIRMWARE]=bios; echo -e "${AMARILLO}[!] Sin OVMF: BIOS.${RESET}"; }
                else META[FIRMWARE]=bios; fi
                if confirm_action "--> ¿TPM 2.0 (swtpm)?" "$([[ "${META[TPM]}" == yes ]] && echo Sí || echo No)" "$(tpm_help_text)"; then
                    ensure_optional_deps tpm
                    META[TPM]=$(command -v swtpm &>/dev/null && echo yes || echo no)
                else META[TPM]=no; fi
                ctrl=$(select_disk_ctrl "${META[DISK_CTRL]}")
                META[DISK_CTRL]="$ctrl"
                detect_virtio_iso || true
                if [[ "${META[GUEST_OS]}" == windows && "$ctrl" == virtio && -n "$VIRTIO_ISO_PATH" ]]; then
                    confirm_action "--> ¿Adjuntar ISO de drivers VirtIO?" "Sí" && META[VIRTIO_ISO]=yes || META[VIRTIO_ISO]=no
                fi
                vga=$(select_vga "${META[VGA]:-std}")
                META[VGA]="$vga"
                ;;
            3*)
                old_net="${META[NETWORK]}"
                NEW_HOSTFWD="${META[HOSTFWD]:-}"; NEW_TAP=""
                select_network_mode "$old_net" || continue
                if [[ "$old_net" == "lan" && "$NET_MODE" != "lan" && -f "$NET_BACKUP_DIR/$vm_name.env" ]]; then
                    restore_host_network "$vm_name"
                    load_vm_meta "$vm_name"
                fi
                META[NETWORK]="$NET_MODE"
                META[HOSTFWD]="$NEW_HOSTFWD"
                META[TAP_IFACE]="${NEW_TAP:-}"
                ;;
            4*)
                display=$(menu_fzf "Default GTK/SDL GUI\nHeadless / Sin GUI\nVNC Server :1 (solo localhost)" \
                    --prompt="Pantalla: " \
                    --preview='case {} in
                        *Default*) echo -e "VENTANA NATIVA: cómoda para instalar; sin puertos expuestos." ;;
                        *Headless*) echo -e "HEADLESS: sin ventana; úsalo con SSH (Bridge o NAT+reenvío)." ;;
                        *VNC*) echo -e "VNC: 127.0.0.1:5901, solo local, sin contraseña." ;;
                    esac' --preview-window=right:50%:wrap)
                case "$display" in
                    *Headless*) META[DISPLAY]=none ;; *VNC*) META[DISPLAY]=vnc ;; *) META[DISPLAY]=default ;;
                esac
                ;;
            5*)
                META[PCAP]=$(confirm_action "--> ¿Captura PCAP activada?" "$([[ "${META[PCAP]}" == yes ]] && echo Sí || echo No)" "$(pcap_help_text)" && echo yes || echo no)
                ;;
            6*)
                guest=$(select_guest_os "${META[GUEST_OS]:-linux}")
                [[ -n "$guest" ]] && META[GUEST_OS]="$guest"
                read -rp "--> Usuario SSH del invitado [${META[SSH_USER]:-user}]: " ssh_user
                [[ -n "$ssh_user" ]] && META[SSH_USER]="$ssh_user"
                read -rp "--> Notas (una línea): " notes
                META[NOTES]="$notes"
                ;;
            7*)
                restore_host_network "$vm_name"
                load_vm_meta "$vm_name"
                ;;
            8*)
                mode=$(select_accel_mode "${META[ACCEL_MODE]:-auto}")
                META[ACCEL_MODE]="$mode"
                if [[ "$mode" == "tcg" ]]; then
                    META[CPU_MODEL]="qemu64"
                else
                    META[CPU_MODEL]="$(select_cpu_model "${META[CPU_MODEL]:-host}")"
                fi
                META[ACCEL]="$(detect_accel)"
                ;;
            9*) break ;;
        esac
        save_vm_meta
        generate_vm_script "$vm_name"
        echo -e "${AMARILLO}[i] Cambios guardados. Reinicia la VM para aplicarlos.${RESET}"
        read -rp "Presiona Enter..."
    done
}

vm_lab_tools() {
    local vm_name="$1" action
    while true; do
        show_logo
        show_vm_header "$vm_name"
        echo -e "${ROJO_BRILLANTE}--- Modo Laboratorio / Pentest: $vm_name ---${RESET}\n"
        action=$(menu_fzf "1. Arrancar en Sandbox (-snapshot)\n2. Activar / desactivar captura PCAP\n3. Memory Dump (forense)\n4. Acceso Rápido (SSH)\n5. Control QMP / Monitor\n6. Volver" \
            --prompt="Herramienta: " --preview='case {} in
                1*) echo -e "SANDBOX (-snapshot):\n - Arranca con GUI y descarta TODOS los cambios de disco al apagar.\n - Ideal para malware: cada reinicio vuelve al estado limpio.\n - Ojo: si queda una ISO adjunta, seguirá arrancando de ella." ;;
                2*) echo -e "CAPTURA PCAP:\n - filter-dump sobre la NIC virtual: tráfico VM<->host y VM<->VM.\n - Se guarda en captures/ y requiere reiniciar la VM.\n - Funciona igual con KVM o TCG." ;;
                3*) echo -e "MEMORY DUMP:\n - pmemsave por el monitor: vuelca los primeros 256 MB de RAM.\n - Para análisis forense con Volatility; no captura toda la RAM\n   si la VM tiene más de 256 MB." ;;
                4*) echo -e "ACCESO RÁPIDO (SSH / nmap):\n - Copia comandos para EJECUTAR EN TU HOST.\n - Bridge: ssh <usuario>@<IP> y nmap -sV <IP>.\n - NAT: SSH por puerto reenviado en 127.0.0.1; nmap limitado." ;;
                5*) echo -e "CONTROL QMP:\n - Pausa/reanuda, reset, apagado ACPI limpio y consola.\n - No depende de la red: funciona por socket Unix local." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:55%:wrap)
        case "$action" in
            1*) launch_vm "$vm_name" --snapshot --gui ;;
            2*)
                load_vm_meta "$vm_name" || continue
                META[PCAP]=$(confirm_action "--> ¿Captura PCAP activada?" "$([[ "${META[PCAP]}" == yes ]] && echo Sí || echo No)" "$(pcap_help_text)" && echo yes || echo no)
                save_vm_meta; generate_vm_script "$vm_name"
                echo -e "${AMARILLO}[i] Reinicia la VM para aplicar el cambio.${RESET}"; read -rp "Presiona Enter..."
                ;;
            3*) memory_dump "$vm_name" ;;
            4*) quick_access_menu "$vm_name" ;;
            5*) qmp_control_menu "$vm_name" ;;
            *) break ;;
        esac
    done
}

select_vm() {
    local vms
    vms=$(list_vms)
    [[ -n "$vms" ]] || { echo -e "${ROJO}[!] No hay VMs registradas.${RESET}"; read -rp "Presiona Enter..."; return 1; }
    menu_fzf "$vms" --prompt="Selecciona una VM: " \
        --preview='vm={}; echo "VM: $vm"; if test -S "'"$QMP_DIR"'/"$vm"-monitor.sock"; then echo "Estado: ACTIVA"; else echo "Estado: INACTIVA"; fi; grep -E "^(PROFILE|GUEST_OS|NETWORK|ISO_ATTACHED|ACCEL_MODE|CPU_MODEL|SSH_USER|HOSTFWD|RAM|CPUS)=" "'"$VM_CONFIG_DIR"'/"$vm".conf 2>/dev/null' \
        --preview-window=right:50%:wrap
}

lab_network_help() {
    cat <<'EOF'
🌐 GUÍA DE RED Y ACCESO SEGURO DESDE EL HOST (para nmap / SSH)

  RED BRIDGE virbr0  ← LA RECOMENDADA PARA LABORATORIO
   · El host es 192.168.122.1; las VMs reciben IP DHCP 192.168.122.x.
   · TÚ puedes escanear y conectarte: nmap -sV <IP>, ssh <usuario>@<IP>.
   · Las VMs se ven entre sí: monta VM atacante + VM víctima.
   · Tu LAN física NO ve el laboratorio (el tráfico sale por NAT del host).
   · Cómo saber la IP: cabecera de la VM o "Acceso Rápido" (la detecta
     por DHCP/ARP de virbr0). Si no aparece, espera unos segundos al DHCP.

  NAT  ← uso normal, NO adecuado para escanear
   · La VM tiene internet, pero el host no puede llegar a ella.
   · Solo puedes abrir puertos concretos (hostfwd), enlazados a 127.0.0.1.
   · nmap solo ve esos puertos reenviados, no la VM completa.

  SIN RED
   · Aislamiento total. Solo consola gráfica/VNC. Sin nmap ni SSH.

  PUENTE A LAN FÍSICA  ← AVANZADO / RIESGO
   · La VM obtiene IP real de tu router: tu LAN SÍ la ve y puede escanearla.
   · Puede cortar la red del host unos segundos y no funciona en Wi-Fi.
   · Usa "Restaurar red del host" en Configuración al terminar.

  ACCESO A LA CONSOLA
   · GUI: ventana local. VNC: 127.0.0.1:5901 (solo tu equipo, sin clave).
   · Headless: sin ventana; combínalo con SSH sobre Bridge.

  FLUJO TÍPICO
   1) Crea VM de Laboratorio (Bridge, BIOS, MAC aleatoria).
   2) Instala el SO y expulsa la ISO desde "Adjuntar / Expulsar ISO".
   3) Arranca en Sandbox si vas a ejecutar malware.
   4) Activa PCAP si quieres el tráfico en Wireshark.
   5) Desde el host: "Acceso Rápido" copia nmap/SSH con la IP ya detectada.
EOF
}

lab_menu() {
    local choice vm
    while true; do
        show_logo
        echo -e "${ROJO_BRILLANTE}--- Modo Laboratorio / Pentest ---${RESET}\n"
        echo -e "${AMARILLO}Igual motor QEMU, pero con red virbr0 aislada y herramientas de análisis.${RESET}\n"
        choice=$(menu_fzf "1. Crear VM de Laboratorio\n2. Arrancar VM en Sandbox\n3. Captura PCAP / Memory Dump / SSH\n4. Gestionar una VM (menú completo)\n5. Guía: red y acceso seguro (nmap/SSH)\n6. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "CREAR VM DE LABORATORIO:\n - Asistente con virbr0, BIOS y MAC aleatoria.\n - Elige NAT/Bridge/Sin red/LAN en el paso de red (la guía explica cada una)." ;;
                2*) echo -e "SANDBOX (-snapshot):\n - Arranca con GUI y descarta cambios de disco al apagar.\n - Perfecto para malware: cada arranque parte del estado limpio." ;;
                3*) echo -e "HERRAMIENTAS DE LA VM:\n - PCAP, memory dump, SSH/nmap y control QMP.\n - Necesitas elegir la VM sobre la que trabajar." ;;
                4*) echo -e "MENÚ COMPLETO DE LA VM:\n - Arrancar, editar recursos, ISO, snapshots, exportar, apagar..." ;;
                5*) echo -e "GUÍA DE RED Y ACCESO:\n - Explica Bridge vs NAT vs Sin red vs LAN, y los comandos\n   nmap/SSH que se copian desde Acceso Rápido." ;;
                *) echo -e "Volver al menú principal." ;;
            esac' --preview-window=right:55%:wrap)
        case "$choice" in
            1*) create_vm lab ;;
            2*) vm=$(select_vm) || continue; launch_vm "$vm" --snapshot --gui ;;
            3*) vm=$(select_vm) || continue; vm_lab_tools "$vm" ;;
            4*) vm=$(select_vm) || continue; manage_single_vm "$vm" ;;
            5*) lab_network_help; read -rp "Presiona Enter..." ;;
            *) break ;;
        esac
    done
}

iso_library_menu() {
    local choice d img dirs=()
    while true; do
        show_logo
        echo -e "${AMARILLO}--- Biblioteca de ISOs / Imágenes ---${RESET}\n"
        echo -e "${CIAN}Directorios configurados:${RESET}"
        IFS=':' read -ra dirs <<< "$ISO_DIRS_CUSTOM"
        printf '  - %s\n' "${ISO_SEARCH_DIRS[@]}" "${dirs[@]}"
        echo ""
        choice=$(menu_fzf "1. Ver imágenes y crear VM con una de ellas\n2. Añadir directorio de búsqueda\n3. Quitar directorio personalizado\n4. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Lista .iso/.ova/.qcow2/.img/.raw/.vmdk encontradas y abre el asistente." ;;
                2*) echo -e "Añade una ruta a la configuración persistente." ;;
                3*) echo -e "Elimina una ruta personalizada." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
        case "$choice" in
            1*)
                img=$(select_image "Selecciona imagen:" "iso ova qcow2 img raw vmdk" "no")
                [[ -z "$img" || "$img" == "NONE" ]] && continue
                case "$img" in
                    *.ova) create_vm general ova "$img" ;;
                    *.iso) create_vm general iso "" "$img" ;;
                    *)
                        echo -e "${AZUL_BRILLANTE}[+] Convirtiendo a QCOW2...${RESET}"
                        local target
                        target=$(prepare_disk_image "$img") || {
                            echo -e "${ROJO}[!] No se pudo importar la imagen.${RESET}"
                            read -rp "Presiona Enter..."; continue
                        }
                        create_vm general disk "$target"
                        rm -rf "$(dirname "$target")"
                        ;;
                esac
                ;;
            2*)
                read -rp "--> Directorio a añadir: " d
                d="${d%/}"
                [[ -d "$d" && ":$ISO_DIRS_CUSTOM:" != *":$d:"* ]] && {
                    ISO_DIRS_CUSTOM=$(append_csv "$ISO_DIRS_CUSTOM" "$d" | tr ',' ':')
                    save_config
                    echo -e "${VERDE}[✓] Directorio añadido.${RESET}"
                } || echo -e "${ROJO}[!] Ruta inválida o ya presente.${RESET}"
                read -rp "Presiona Enter..."
                ;;
            3*)
                IFS=':' read -ra dirs <<< "$ISO_DIRS_CUSTOM"
                [ ${#dirs[@]} -eq 0 ] && { echo -e "${AMARILLO}[!] No hay directorios personalizados.${RESET}"; read -rp "Presiona Enter..."; continue; }
                d=$(menu_fzf "$(printf "%s\n" "${dirs[@]}")" --prompt="Directorio a quitar: ")
                [[ -z "$d" ]] && continue
                local kept=() x
                for x in "${dirs[@]}"; do [[ "$x" == "$d" ]] || kept+=("$x"); done
                local IFS=':'; ISO_DIRS_CUSTOM="${kept[*]}"; unset IFS
                save_config
                ;;
            4*) break ;;
        esac
    done
}

config_menu() {
    local choice ans d ram cpus disk net fw f
    while true; do
        show_logo
        echo -e "${AMARILLO}--- Configuración de qemu4me ---${RESET}\n"
        echo -e "  ISO_DIRS:     ${ISO_DIRS_CUSTOM:-(predeterminadas)}"
        echo -e "  Defaults:     ${DEFAULT_RAM} MB / ${DEFAULT_CPUS} vCPUs / ${DEFAULT_DISK} GB / ${DEFAULT_NETWORK} / ${DEFAULT_FIRMWARE}"
        echo -e "  OVMF:         ${OVMF_CODE_PATH:-no detectado}"
        echo -e "  VirtIO ISO:   ${VIRTIO_ISO_PATH:-no detectada}\n"
        choice=$(menu_fzf "1. Editar directorios de ISOs\n2. Valores por defecto\n3. Verificar herramientas opcionales (OVMF / TPM / libvirt)\n4. Restaurar red del host tras puente LAN\n5. Reiniciar configuración\n6. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Rutas separadas por ':' que se añaden a las rutas habituales." ;;
                2*) echo -e "RAM, CPUs, disco, red y firmware propuestos al crear VMs." ;;
                3*) echo -e "Instala OVMF, swtpm y prepara virbr0 bajo demanda." ;;
                4*) echo -e "Deshace el bridge creado por el modo puente a LAN." ;;
                5*) echo -e "Borra config.conf y vuelve a los valores de fábrica." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
        case "$choice" in
            1*) read -rp "--> Directorios (separados por ':') [${ISO_DIRS_CUSTOM}]: " ans
                [[ -n "$ans" ]] && { ISO_DIRS_CUSTOM="$ans"; save_config; } ;;
            2*)
                read -rp "--> RAM por defecto [${DEFAULT_RAM}]: " ram
                read -rp "--> vCPUs por defecto [${DEFAULT_CPUS}]: " cpus
                read -rp "--> Disco GB por defecto [${DEFAULT_DISK}]: " disk
                net=$(menu_fzf "nat\nbridge\nnone\nlan" --prompt="Red por defecto [${DEFAULT_NETWORK}]: ")
                fw=$(menu_fzf "uefi\nbios" --prompt="Firmware por defecto [${DEFAULT_FIRMWARE}]: ")
                DEFAULT_RAM=$(echo "${ram:-$DEFAULT_RAM}" | tr -cd '0-9')
                DEFAULT_CPUS=$(echo "${cpus:-$DEFAULT_CPUS}" | tr -cd '0-9')
                DEFAULT_DISK=$(echo "${disk:-$DEFAULT_DISK}" | tr -cd '0-9')
                [[ -n "$net" ]] && DEFAULT_NETWORK="$net"
                [[ -n "$fw" ]] && DEFAULT_FIRMWARE="$fw"
                save_config
                ;;
            3*) ensure_optional_deps uefi; ensure_optional_deps tpm; ensure_bridge_network; read -rp "Presiona Enter..." ;;
            4*)
                local backups=() b
                for f in "$NET_BACKUP_DIR"/*.env; do [[ -f "$f" ]] && backups+=("$(basename "$f" .env)"); done
                [ ${#backups[@]} -eq 0 ] && { echo -e "${AMARILLO}[!] No hay puentes activos.${RESET}"; read -rp "Presiona Enter..."; continue; }
                b=$(menu_fzf "$(printf "%s\n" "${backups[@]}")" --prompt="VM a restaurar: ")
                [[ -n "$b" ]] && restore_host_network "$b"
                read -rp "Presiona Enter..."
                ;;
            5*)
                if confirm_action "¿Reiniciar configuración a valores de fábrica?" "No"; then
                    rm -f "$CONF_FILE"
                    ISO_DIRS_CUSTOM=""; DEFAULT_RAM=2048; DEFAULT_CPUS=2; DEFAULT_DISK=20
                    DEFAULT_NETWORK=nat; DEFAULT_FIRMWARE=uefi
                    write_default_config
                fi
                ;;
            6*) break ;;
        esac
    done
}

manage_single_vm() {
    local selected_vm="$1" action
    VM_NAME="$selected_vm"
    while true; do
        show_logo
        show_vm_header "$selected_vm"
        echo -e "${AMARILLO}--- Gestión de Máquina Virtual ---${RESET}\n"
        action=$(menu_fzf "Arrancar (GUI)\nArrancar Sandbox / Read-Only (-snapshot)\nArrancar (VNC Server :1)\nArrancar (Headless / Sin GUI)\nAdjuntar / Expulsar ISO\nAdjuntar Discos/ISOs\nEditar Recursos (RAM/CPU/Red/Firmware)\nAcceso Rápido / Copiar Comandos\nControl QMP / Monitor\nGestionar Snapshots\nModo Laboratorio (Pentest)\nExportar Bundle (.tar.gz)\nApagar (QMP limpio)\nApagar Forzado (Kill)\nEliminar VM (Script + Discos)\nVolver" \
            --prompt="Acción [$selected_vm]: " \
            --preview='case {} in
                *"GUI") echo -e "Arranca con ventana gráfica local." ;;
                *Sandbox*) echo -e "SANDBOX (-snapshot): arranca con GUI y descarta los cambios de DISCO al apagar. Ideal para malware; reinicia en estado limpio." ;;
                *VNC*) echo -e "VNC: consola en 127.0.0.1:5901 (solo tu ordenador). Conecta con vncviewer 127.0.0.1:5901." ;;
                *Headless*) echo -e "Segundo plano sin GUI." ;;
                *"Adjuntar / Expulsar ISO"*) echo -e "Expulsa la ISO tras instalar o adjunta otra." ;;
                *"Adjuntar Discos"*) echo -e "Discos e ISOs adicionales." ;;
                *"Editar Recursos"*) echo -e "Cambia RAM/vCPUs, firmware, TPM, controladora, VGA, red, hostfwd, pantalla, PCAP, aceleración/CPU y usuario SSH." ;;
                *"Acceso Rápido"*) echo -e "Copia comandos para TU host: SSH y nmap (con la IP detectada en Bridge/LAN) o por puerto reenviado en NAT." ;;
                *"Control QMP"*) echo -e "Pausa, reinicio, dump y apagado limpio." ;;
                *Snapshots*) echo -e "Puntos de restauración QCOW2." ;;
                *"Modo Laboratorio"*) echo -e "Herramientas de pentest: Sandbox, PCAP, dump, SSH/nmap, QMP y guía de red." ;;
                *Exportar*) echo -e "Genera un tar.gz con la VM y sus discos." ;;
                *"Apagar (QMP"*) echo -e "Apagado ACPI limpio antes de matar el proceso." ;;
                *Apagar*) echo -e "Detiene el proceso QEMU inmediatamente." ;;
                *Eliminar*) echo -e "Borra script, metadatos y todos los discos." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:40%:wrap)
        case "$action" in
            *"Arrancar (GUI)"*)          launch_vm "$selected_vm" --gui ;;
            *Sandbox*)                   launch_vm "$selected_vm" --snapshot --gui ;;
            *"Arrancar (VNC"*)           launch_vm "$selected_vm" --vnc ;;
            *"Arrancar (Headless"*)      launch_vm "$selected_vm" --headless ;;
            *"Adjuntar / Expulsar ISO"*) toggle_iso "$selected_vm" ;;
            *"Adjuntar Discos/ISOs"*)    attach_resources "$selected_vm" ;;
            *"Editar Recursos"*)         edit_vm_resources "$selected_vm" ;;
            *"Acceso Rápido"*)           quick_access_menu "$selected_vm" ;;
            *"Control QMP"*)             qmp_control_menu "$selected_vm" ;;
            *Snapshots*)                 manage_snapshots "$selected_vm" ;;
            *"Modo Laboratorio"*)        vm_lab_tools "$selected_vm" ;;
            *Exportar*)                  export_bundle "$selected_vm" ;;
            *"Apagar (QMP"*)             graceful_shutdown "$selected_vm" ;;
            *Apagar*)
                if pkill -f "qemu-system-x86_64.*-name $selected_vm"; then
                    echo -e "${AMARILLO}[!] Proceso detenido.${RESET}"
                    rm -f "$QMP_DIR/${selected_vm}"*.sock
                else echo -e "${ROJO}[!] La VM no estaba en ejecución.${RESET}"; fi
                read -rp "Presiona Enter..."
                ;;
            *Eliminar*)
                if confirm_action "¿Confirmas eliminar '$selected_vm' y TODOS sus discos?" "No"; then
                    [[ -f "$NET_BACKUP_DIR/$selected_vm.env" ]] && restore_host_network "$selected_vm"
                    pkill -f "qemu-system-x86_64.*-name $selected_vm" 2>/dev/null || true
                    rm -f "$VM_CONFIG_DIR/${selected_vm}.sh" "$VM_CONFIG_DIR/${selected_vm}.conf"
                    rm -f "$VM_STORAGE_DIR/${selected_vm}"*.qcow2
                    rm -f "$QMP_DIR/${selected_vm}"*.sock
                    rm -f "$FIRMWARE_DIR/${selected_vm}-OVMF_VARS.fd"
                    rm -rf "$TPM_DIR/$selected_vm"
                    echo -e "${ROJO}[✓] VM eliminada.${RESET}"
                    read -rp "Presiona Enter para continuar..."; break
                fi
                ;;
            *) break ;;
        esac
    done
}

manage_vms() {
    local selected_vm
    show_logo
    echo -e "${AMARILLO}--- Gestión de Máquinas Virtuales ---${RESET}\n"
    selected_vm=$(select_vm) || return
    manage_single_vm "$selected_vm"
}

main_menu() {
    local option vm need_bridge=0
    load_config
    detect_ovmf || true
    check_base_dependencies
    while IFS= read -r vm; do
        load_vm_meta "$vm" || continue
        if [[ "${META[PROFILE]}" == "lab" || "${META[NETWORK]}" == "bridge" ]]; then need_bridge=1; break; fi
    done < <(list_vms)
    (( need_bridge )) && ensure_bridge_network

    while true; do
        show_logo
        local options=(
            "1. Crear Máquina Virtual"
            "2. Gestionar / Listar VMs"
            "3. Clonación Rápida (Linked)"
            "4. Importar imagen / Bundle (.tar.gz)"
            "5. Biblioteca de ISOs"
            "6. Modo Laboratorio (Pentest)"
            "7. Configuración"
            "8. Salir"
        )
        option=$(menu_fzf "$(printf "%s\n" "${options[@]}")" --ansi \
            --prompt="Selecciona una acción: " --preview='case {} in
                1*) echo -e "CREAR VM:\n - Perfil General (NAT, UEFI/TPM) o Laboratorio (virbr0, sandbox).\n - Instala una ISO o importa un disco QCOW2/IMG/RAW/VMDK.\n - El firmware se detecta solo en discos ya instalados." ;;
                2*) echo -e "GESTIONAR VMs:\n - Arrancar, editar recursos, ISO, snapshots, exportar y borrar." ;;
                3*) echo -e "CLONACIÓN RÁPIDA:\n - Disco enlazado copy-on-write con metadatos propios." ;;
                4*) echo -e "IMPORTAR:\n - QCOW2/IMG/RAW/VMDK/OVA o bundle .tar.gz." ;;
                5*) echo -e "BIBLIOTECA DE IMÁGENES:\n - Lista ISO/OVA/QCOW2/IMG/RAW/VMDK y crea VMs desde una." ;;
                6*) echo -e "MODO LABORATORIO:\n - Red aislada, sandbox, PCAP, memory dump y acceso SSH." ;;
                7*) echo -e "CONFIGURACIÓN:\n - Rutas ISO, defaults, herramientas opcionales y red del host." ;;
                8*) echo -e "Salir del gestor QEMU4ME." ;;
            esac')
        case "$option" in
            1*) create_vm ;;
            2*) manage_vms ;;
            3*) clone_vm ;;
            4*) import_image_menu ;;
            5*) iso_library_menu ;;
            6*) lab_menu ;;
            7*) config_menu ;;
            8*|*) break ;;
        esac
    done
}

main_menu
