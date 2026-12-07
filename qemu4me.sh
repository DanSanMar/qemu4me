#!/usr/bin/env bash

# ==============================================================================
#  qemu4me v4.0 - Gestor de máquinas virtuales QEMU nativo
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

VER="v 4.0"
TMP_OVA_DIR=""

declare -A META
META_KEYS=(NAME PROFILE GUEST_OS FIRMWARE TPM DISK_CTRL NETWORK MAC HOSTFWD
           ISO_PATH ISO_ATTACHED VIRTIO_ISO DISPLAY RAM CPUS DISK_SIZE ACCEL
           CREATED NOTES EXTRA_DISKS EXTRA_ISOS PCAP TAP_IFACE)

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

detect_accel() {
    if [[ -r /dev/kvm && -w /dev/kvm ]] && lsmod 2>/dev/null | grep -q kvm; then
        echo "-enable-kvm -cpu host,kvm=on"
    else
        echo "-accel tcg,thread=multi -cpu qemu64"
    fi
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
# qemu4me v4.0 - KEY=valor. ISO_DIRS separada por ':'.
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
    local code="" c v base
    for c in /usr/share/OVMF/OVMF_CODE.fd /usr/share/edk2/ovmf/OVMF_CODE.fd \
             /usr/share/ovmf/x64/OVMF_CODE.fd /usr/share/qemu/OVMF/OVMF_CODE.fd; do
        [[ -f "$c" ]] && { code="$c"; break; }
    done
    if [[ -n "$code" ]]; then
        base="${code%OVMF_CODE.fd}"
        for v in "${base}OVMF_VARS.fd" /usr/share/OVMF/OVMF_VARS.fd \
                 /usr/share/edk2/ovmf/OVMF_VARS.fd; do
            [[ -f "$v" ]] && { OVMF_CODE_PATH="$code"; OVMF_VARS_PATH="$v"; return 0; }
        done
        OVMF_CODE_PATH="$code"
        return 0
    fi
    for c in /usr/share/ovmf/OVMF.fd /usr/share/ovmf/x64/OVMF.fd /usr/share/qemu/OVMF.fd; do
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
    for d in "${ISO_SEARCH_DIRS[@]}" "${custom_dirs[@]}"; do
        [[ -d "$d" ]] && valid_dirs+=("$d")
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
    case "$DISTRO" in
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
    case "$DISTRO" in
        arch)   install_packages qemu-desktop fzf gawk tar iproute2 openbsd-netcat socat xclip ;;
        fedora) install_packages qemu-kvm fzf gawk tar iproute nc socat xclip ;;
        debian) install_packages qemu-system-x86 fzf gawk tar iproute2 netcat-openbsd socat xclip ;;
    esac

    if ! lsmod 2>/dev/null | grep -q "^tun"; then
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
    if ! lsmod 2>/dev/null | grep -q kvm; then
        sudo modprobe kvm 2>/dev/null || true
        sudo modprobe kvm_intel 2>/dev/null || sudo modprobe kvm_amd 2>/dev/null || true
    fi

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
                case "$DISTRO" in
                    arch)   install_packages ovmf ;;
                    fedora) install_packages edk2-ovmf ;;
                    debian) install_packages ovmf ;;
                esac
                detect_ovmf || echo -e "${ROJO}[!] No se pudo localizar OVMF; se usará BIOS.${RESET}"
            fi
            ;;
        tpm)
            if ! command -v swtpm &>/dev/null; then
                case "$DISTRO" in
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
    [[ -z "$iface" ]] && { echo -e "${ROJO}[!] No se detectó interfaz física activa.${RESET}"; return 1; }
    echo -e "${ROJO_BRILLANTE}⚠️  MODO AVANZADO: PUENTE A RED FÍSICA${RESET}"
    echo -e "${AMARILLO}  La VM obtendrá una IP real de tu router y será visible/accesible desde otros equipos.${RESET}"
    echo -e "${AMARILLO}  Requiere sudo, puede interrumpir la red del host unos segundos y no funciona con Wi-Fi.${RESET}"
    echo -e "${CIAN}  Interfaz detectada: $iface | Bridge: $br${RESET}"
    confirm_action "¿Entiendes el riesgo y deseas continuar?" "No" || return 1

    ipcidr=$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '{print $4}' | head -n1)
    gw=$(ip route 2>/dev/null | awk '/default/ {print $3; exit}')
    [[ -z "$ipcidr" || -z "$gw" ]] && { echo -e "${ROJO}[!] No se pudo leer IP/gateway de $iface.${RESET}"; return 1; }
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
    echo -e "${VERDE}[✓] Tap '$tap' conectado a '$br' (IP del host: $ipcidr).${RESET}"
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
        [ACCEL]="${accel:--enable-kvm -cpu host,kvm=on}" [CREATED]="$(date +%F)"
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
    local name="$1" idx=0 display_opt helper
    local script="$VM_CONFIG_DIR/$name.sh"
    local -a ARGS=() PRE=() eds=() eis=() fwr=() tmp
    load_vm_meta "$name" || return 1

    case "${META[DISPLAY]}" in
        vnc)  display_opt="-vnc :1" ;;
        none) display_opt="-display none" ;;
        *)    display_opt="-display default" ;;
    esac

    ARGS+=("-name \"$name\"")
    ARGS+=("${META[ACCEL]:--enable-kvm -cpu host,kvm=on}")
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
                fw+=",hostfwd=tcp::${rule/:/-:}"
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
    ARGS+=("-monitor unix:\"$mon\",server,nowait")
    ARGS+=("-qmp unix:\"$qmp\",server,nowait")
    ARGS+=("-vga std")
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
        --vnc) DISPLAY_OPT="-vnc :1" ;;
        --headless) DISPLAY_OPT="-display none" ;;
        --gui) DISPLAY_OPT="-display default" ;;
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
            *"1024"*) echo -e "1024 MB:\n - Distros muy ligeras, routers o sistemas CLI." ;;
            *"2048"*) echo -e "2048 MB:\n - Estándar equilibrado para la mayoría de sistemas." ;;
            *"4096"*) echo -e "4096 MB:\n - Recomendado para entornos gráficos completos." ;;
            *"8192"*) echo -e "8192 MB:\n - Alto rendimiento o múltiples tareas." ;;
            *) echo -e "Personalizado:\n - Introduce cualquier valor en MB." ;;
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
            *"1 CPU"*) echo -e "1 vCPU:\n - Rendimiento básico para máquinas ligeras." ;;
            *"2 CPUs"*) echo -e "2 vCPUs:\n - Configuración estándar rápida y eficiente." ;;
            *"4 CPUs"*) echo -e "4 vCPUs:\n - Recomendado para tareas pesadas." ;;
            *"8 CPUs"*) echo -e "8 vCPUs:\n - Máxima capacidad de cómputo." ;;
            *) echo -e "Personalizado:\n - Introduce manualmente la cantidad." ;;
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
            *"10 GB"*) echo -e "10 GB:\n - Instalaciones mínimas." ;;
            *"20 GB"*) echo -e "20 GB:\n - Suficiente para sistemas operativos comunes." ;;
            *"40 GB"*) echo -e "40 GB:\n - Herramientas adicionales y capturas." ;;
            *"80 GB"*) echo -e "80 GB:\n - Análisis forense o almacenamiento pesado." ;;
            *) echo -e "Personalizado:\n - Ingresa un tamaño en GB." ;;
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
            *General*) echo -e "MODO GENERAL:\n - Instalar cualquier ISO (Linux/Windows) para uso normal.\n - Red NAT por defecto: internet sí, VM no expuesta al host ni a la LAN.\n - UEFI/TPM/VirtIO disponibles, expulsión del ISO tras instalar." ;;
            *Laboratorio*) echo -e "MODO LABORATORIO (PENTEST):\n - Aislamiento en virbr0: las VMs se ven entre sí y tienen DHCP.\n - Sandbox (-snapshot), captura PCAP, memory dump y acceso SSH rápido.\n - BIOS por defecto para máquinas vulnerables antiguas." ;;
        esac' --preview-window=right:55%:wrap
}

select_guest_os() {
    local default="$1" choice
    choice=$(menu_fzf "Linux\nWindows\nOtro" --prompt="Tipo de invitado: " \
        --preview='case {} in
            Linux*) echo -e "Linux:\n - VirtIO recomendado, firmware BIOS o UEFI." ;;
            Windows*) echo -e "Windows:\n - UEFI + TPM 2.0 para Windows 11; ISO de drivers VirtIO opcional." ;;
            *) echo -e "Otro:\n - Configuración genérica; ajusta manualmente desde Editar Recursos." ;;
        esac' --preview-window=right:50%:wrap)
    case "$choice" in Linux*) echo linux ;; Windows*) echo windows ;; Otro*) echo other ;; *) echo "$default" ;; esac
}

select_firmware() {
    local default="$1" choice
    if [[ "$default" == "uefi" ]]; then
        choice=$(menu_fzf "UEFI (OVMF)\nBIOS (Legacy)" --prompt="Firmware [UEFI]: " \
            --preview='case {} in
                UEFI*) echo -e "UEFI (OVMF):\n - Necesario para Windows 11 y distros modernas con Secure Boot.\n - Guarda un archivo VARS por VM para conservar la configuración." ;;
                BIOS*) echo -e "BIOS (Legacy):\n - Máxima compatibilidad con invitados antiguos y laboratorio." ;;
            esac' --preview-window=right:50%:wrap)
    else
        choice=$(menu_fzf "BIOS (Legacy)\nUEFI (OVMF)" --prompt="Firmware [BIOS]: " \
            --preview='case {} in
                BIOS*) echo -e "BIOS (Legacy):\n - Máxima compatibilidad con invitados antiguos." ;;
                UEFI*) echo -e "UEFI (OVMF):\n - Necesario para Windows 11 y distros modernas." ;;
            esac' --preview-window=right:50%:wrap)
    fi
    [[ "$choice" == *UEFI* ]] && echo uefi || echo bios
}

select_disk_ctrl() {
    local default="$1" choice
    if [[ "$default" == "virtio" ]]; then
        choice=$(menu_fzf "VirtIO (Rendimiento)\nIDE (Compatibilidad)" --prompt="Controladora de disco: " \
            --preview='case {} in
                VirtIO*) echo -e "VirtIO:\n - Mejor rendimiento. Windows necesita los drivers VirtIO." ;;
                IDE*) echo -e "IDE:\n - Compatibilidad universal, sin drivers adicionales." ;;
            esac' --preview-window=right:50%:wrap)
    else
        choice=$(menu_fzf "IDE (Compatibilidad)\nVirtIO (Rendimiento)" --prompt="Controladora de disco: " \
            --preview='case {} in
                IDE*) echo -e "IDE:\n - Compatibilidad universal, sin drivers adicionales." ;;
                VirtIO*) echo -e "VirtIO:\n - Mejor rendimiento. Windows necesita drivers." ;;
            esac' --preview-window=right:50%:wrap)
    fi
    [[ "$choice" == *VirtIO* ]] && echo virtio || echo ide
}

ask_hostfwd() {
    local hf
    read -rp "--> Reenvío de puertos (host:guest, ej. 2222:22,8080:80; vacío = ninguno): " hf
    NEW_HOSTFWD=$(echo "$hf" | tr -d '[:space:]')
}

select_network_mode() {
    local default="$1" choice
    choice=$(menu_fzf "NAT (QEMU) - Internet sí, VM aislada\nBridge virbr0 (Laboratorio) - VMs se ven entre sí\nSin red - Aislamiento total\n⚠️ Puente a LAN física (Avanzado) - IP real, visible en tu red" \
        --prompt="Modo de red (actual: $default): " --ansi \
        --preview='case {} in
            *"NAT ("*) echo -e "NAT (QEMU) — por defecto en modo GENERAL:\n · INTERNET: sí, a través del host.\n · HOST → VM: no, salvo reenvío de puertos (hostfwd).\n · VM ↔ VM: no (cada VM tiene su propio NAT).\n · RED FÍSICA: invisible. No requiere libvirt ni sudo." ;;
            *Bridge*) echo -e "BRIDGE virbr0 — por defecto en LABORATORIO:\n · INTERNET: sí, vía NAT del host.\n · HOST → VM: sí (192.168.122.1) con DHCP automático.\n · VM ↔ VM: sí, mismo segmento aislado.\n · RED FÍSICA: no; el laboratorio no se expone a tu LAN." ;;
            *"Sin red"*) echo -e "SIN RED (-net none):\n · INTERNET: no. HOST: no. OTRAS VMs: no.\n · Aislamiento total para análisis offline o malware." ;;
            *"Puente a LAN"*) echo -e "⚠️ PUENTE A RED FÍSICA (AVANZADO):\n · INTERNET: sí, con IP real del router.\n · HOST → VM: sí. VM ↔ VM: sí. RED FÍSICA: visible para otros equipos.\n · Requiere sudo, puede cortar la red unos segundos y NO funciona en Wi-Fi.\n · Se pide confirmación y se guarda backup para restaurar el host." ;;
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
    local virtio_iso="no" net_display pcap="no" image_attached="no" def_fw def_ctrl def_net req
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
            [[ "$preset" == "$VM_STORAGE_DIR/$name.qcow2" ]] || cp "$preset" "$VM_STORAGE_DIR/$name.qcow2"
            ;;
        ova)
            convert_ova "$preset" "$name" || { read -rp "Presiona Enter..."; return; }
            ;;
        *)
            if [[ -n "$preset_iso" ]]; then
                iso="$preset_iso"
            else
                iso=$(select_image "Selecciona ISO para instalar:" "iso ova" "yes")
            fi
            [[ -n "$iso" ]] || { read -rp "Presiona Enter..."; return; }
            if [[ "$iso" == "NONE" ]]; then
                iso=""
            elif [[ "$iso" == *.ova ]]; then
                convert_ova "$iso" "$name" || { read -rp "Presiona Enter..."; return; }
                iso=""
            else
                ISO_PATH="$iso"; image_attached="yes"
            fi
            if [[ -z "$iso" || "$image_attached" == "yes" ]]; then
                disk_size=$(select_disk_size)
                req=$(( disk_size * 1073741824 ))
                check_free_space "$VM_STORAGE_DIR" "$req" || { read -rp "Presiona Enter..."; return; }
                echo -e "${AZUL_BRILLANTE}[+] Creando disco QCOW2...${RESET}"
                qemu-img create -f qcow2 "$VM_STORAGE_DIR/$name.qcow2" "${disk_size}G"
            fi
            ;;
    esac

    ram=$(select_ram)
    cpus=$(select_cpus)

    if [[ "$profile" == lab && "$guest" != windows ]]; then def_fw="bios"; else def_fw="$DEFAULT_FIRMWARE"; fi
    firmware=$(select_firmware "$def_fw")
    if [[ "$firmware" == "uefi" ]]; then
        ensure_optional_deps uefi
        if [[ -z "$OVMF_CODE_PATH" ]]; then
            echo -e "${AMARILLO}[!] OVMF no disponible; se usará BIOS.${RESET}"
            firmware="bios"
        fi
    fi

    if [[ "$guest" == windows ]]; then
        if confirm_action "--> ¿Habilitar TPM 2.0 (swtpm)? Necesario para Windows 11" "Sí"; then
            ensure_optional_deps tpm
            command -v swtpm &>/dev/null && tpm="yes"
        fi
    elif [[ "$profile" != lab ]] && confirm_action "--> ¿Habilitar TPM 2.0 (swtpm)?" "No"; then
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

    net_display=$(menu_fzf "Default GTK/SDL GUI\nHeadless / Sin GUI\nVNC Server :1" \
        --prompt="Modo de pantalla: " \
        --preview='case {} in
            *Default*) echo -e "Ventana gráfica nativa del sistema." ;;
            *Headless*) echo -e "Sin GUI, en segundo plano." ;;
            *VNC*) echo -e "Servidor VNC en el puerto 5901 (:1)." ;;
        esac' --preview-window=right:50%:wrap)
    case "$net_display" in
        *Headless*) net_display="none" ;; *VNC*) net_display="vnc" ;; *) net_display="default" ;;
    esac

    confirm_action "--> ¿Activar captura PCAP nativa?" "No" "$(pcap_help_text)" && pcap="yes"

    META=(
        [NAME]="$name" [PROFILE]="$profile" [GUEST_OS]="$guest" [FIRMWARE]="$firmware"
        [TPM]="$tpm" [DISK_CTRL]="$disk_ctrl" [NETWORK]="$NET_MODE" [MAC]="$(generate_mac)"
        [HOSTFWD]="$NEW_HOSTFWD"
        [ISO_PATH]="$([[ "$image_attached" == yes ]] && echo "$iso" || echo "")"
        [ISO_ATTACHED]="$image_attached" [VIRTIO_ISO]="$virtio_iso" [DISPLAY]="$net_display"
        [RAM]="$ram" [CPUS]="$cpus" [DISK_SIZE]="${disk_size:-0}" [ACCEL]="$(detect_accel)"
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
            path=$(select_image "Selecciona imagen a importar:" "iso ova qcow2 img raw vmdk" "no")
            [[ -z "$path" || "$path" == "NONE" ]] && return
            if [[ "$path" == *.ova ]]; then
                create_vm general ova "$path"
            else
                local tmpdir
                tmpdir=$(mktemp -d -p "$VM_STORAGE_DIR" .import-XXXXXX)
                target="$tmpdir/disk.qcow2"
                echo -e "${AZUL_BRILLANTE}[+] Convirtiendo a QCOW2...${RESET}"
                if [[ "$path" == *.qcow2 ]]; then cp "$path" "$target"
                elif ! qemu-img convert -O qcow2 "$path" "$target"; then
                    rm -rf "$tmpdir"; read -rp "Presiona Enter..."; return
                fi
                create_vm general disk "$target"
                rm -rf "$tmpdir"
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
    local labels=() cmds=() idx CHOICE
    show_logo
    show_vm_header "$vm_name"
    echo -e "${AMARILLO}--- Atajos y Acceso Rápido ---${RESET}\n"
    load_vm_meta "$vm_name" || return
    fwd_rules="${META[HOSTFWD]:-}"
    if [[ -n "$fwd_rules" ]]; then
        IFS=',' read -ra rule_list <<< "$fwd_rules"
        for rule in "${rule_list[@]}"; do
            [[ -z "$rule" ]] && continue
            hport=$(echo "$rule" | cut -d: -f1)
            labels+=("Copiar comando SSH (Puerto Host $hport)")
            cmds+=("ssh user@127.0.0.1 -p $hport")
        done
    fi
    labels+=("Copiar comando de ejecución directo")
    cmds+=("$script_path")
    CHOICE=$(menu_fzf "$(printf "%s\n" "${labels[@]}")" --prompt="Selecciona acción: " \
        --preview='echo -e "Copia la cadena exacta al portapapeles."' --preview-window=right:40%:wrap)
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
                1*) echo -e "Pausar: detiene el procesador en tiempo real." ;;
                2*) echo -e "Reanudar: restaura la ejecución." ;;
                3*) echo -e "Reinicio duro del sistema guest." ;;
                4*) echo -e "Volca la RAM a disco para análisis forense." ;;
                5*) echo -e "Apagado ACPI limpio; espera a que se detenga antes de matar el proceso." ;;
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
    local vm_name="$1" action fw tpm ctrl ram cpus ans display old_net tap guest notes
    VM_NAME="$vm_name"
    while true; do
        show_logo
        show_vm_header "$vm_name"
        echo -e "${AMARILLO}--- Editar Recursos de '$vm_name' ---${RESET}\n"
        action=$(menu_fzf "1. RAM y vCPUs\n2. Firmware / TPM / Controladora\n3. Red y reenvío de puertos\n4. Modo de pantalla\n5. Captura PCAP\n6. Invitado y notas\n7. Restaurar red del host (puente LAN)\n8. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Modifica memoria y CPUs; requiere reiniciar la VM." ;;
                2*) echo -e "BIOS/UEFI, TPM 2.0 (swtpm) e IDE/VirtIO." ;;
                3*) echo -e "NAT / virbr0 / sin red / puente a LAN, con consecuencias visibles." ;;
                4*) echo -e "GUI, VNC (:1) o headless." ;;
                5*) echo -e "Activa o desactiva el volcado PCAP del tráfico." ;;
                6*) echo -e "Etiqueta del invitado y notas libres." ;;
                7*) echo -e "Deshace un puente a red física y devuelve la IP al host." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
        case "$action" in
            1*)
                ram=$(select_ram); cpus=$(select_cpus)
                META[RAM]="$ram"; META[CPUS]="$cpus"
                ;;
            2*)
                fw=$(select_firmware "${META[FIRMWARE]}")
                if [[ "$fw" == "uefi" ]]; then
                    ensure_optional_deps uefi
                    [[ -n "$OVMF_CODE_PATH" ]] && META[FIRMWARE]=uefi || { META[FIRMWARE]=bios; echo -e "${AMARILLO}[!] Sin OVMF: BIOS.${RESET}"; }
                else META[FIRMWARE]=bios; fi
                if confirm_action "--> ¿TPM 2.0 (swtpm)?" "$([[ "${META[TPM]}" == yes ]] && echo Sí || echo No)"; then
                    ensure_optional_deps tpm
                    META[TPM]=$(command -v swtpm &>/dev/null && echo yes || echo no)
                else META[TPM]=no; fi
                ctrl=$(select_disk_ctrl "${META[DISK_CTRL]}")
                META[DISK_CTRL]="$ctrl"
                detect_virtio_iso || true
                if [[ "${META[GUEST_OS]}" == windows && "$ctrl" == virtio && -n "$VIRTIO_ISO_PATH" ]]; then
                    confirm_action "--> ¿Adjuntar ISO de drivers VirtIO?" "Sí" && META[VIRTIO_ISO]=yes || META[VIRTIO_ISO]=no
                fi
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
                display=$(menu_fzf "Default GTK/SDL GUI\nHeadless / Sin GUI\nVNC Server :1" --prompt="Pantalla: ")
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
                read -rp "--> Notas (una línea): " notes
                META[NOTES]="$notes"
                ;;
            7*)
                restore_host_network "$vm_name"
                load_vm_meta "$vm_name"
                ;;
            8*) break ;;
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
                1*) echo -e "Cambios en disco descartados al apagar." ;;
                2*) echo -e "Captura PCAP nativa del tráfico de la VM." ;;
                3*) echo -e "Vuelca la RAM a un archivo." ;;
                4*) echo -e "Copia comandos SSH con el puerto reenviado." ;;
                5*) echo -e "Pausa, reinicia, apaga y consola del monitor." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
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
        --preview='vm={}; echo "VM: $vm"; if test -S "'"$QMP_DIR"'/"$vm"-monitor.sock"; then echo "Estado: ACTIVA"; else echo "Estado: INACTIVA"; fi; grep -E "^(PROFILE|GUEST_OS|NETWORK|ISO_ATTACHED)=" "'"$VM_CONFIG_DIR"'/"$vm".conf 2>/dev/null' \
        --preview-window=right:40%:wrap
}

lab_menu() {
    local choice vm
    while true; do
        show_logo
        echo -e "${ROJO_BRILLANTE}--- Modo Laboratorio / Pentest ---${RESET}\n"
        echo -e "${AMARILLO}Igual motor QEMU, pero con red virbr0 aislada y herramientas de análisis.${RESET}\n"
        choice=$(menu_fzf "1. Crear VM de Laboratorio\n2. Arrancar VM en Sandbox\n3. Captura PCAP / Memory Dump / SSH\n4. Gestionar una VM (menú completo)\n5. Volver" \
            --prompt="Acción: " --preview='case {} in
                1*) echo -e "Asistente con red virbr0, BIOS y MAC aleatoria por defecto." ;;
                2*) echo -e "Los cambios en disco se descartan al apagar (-snapshot)." ;;
                3*) echo -e "Herramientas forenses y de acceso sobre la VM elegida." ;;
                4*) echo -e "Abre el menú completo de gestión de esa VM." ;;
                *) echo -e "Volver al menú principal." ;;
            esac' --preview-window=right:50%:wrap)
        case "$choice" in
            1*) create_vm lab ;;
            2*) vm=$(select_vm) || continue; launch_vm "$vm" --snapshot --gui ;;
            3*) vm=$(select_vm) || continue; vm_lab_tools "$vm" ;;
            4*) vm=$(select_vm) || continue; manage_single_vm "$vm" ;;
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
                1*) echo -e "Lista .iso/.ova encontradas y abre el asistente con la elegida." ;;
                2*) echo -e "Añade una ruta a la configuración persistente." ;;
                3*) echo -e "Elimina una ruta personalizada." ;;
                *) echo -e "Volver." ;;
            esac' --preview-window=right:45%:wrap)
        case "$choice" in
            1*)
                img=$(select_image "Selecciona imagen:" "iso ova" "no")
                [[ -z "$img" || "$img" == "NONE" ]] && continue
                create_vm general iso "" "$img"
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
                *Sandbox*) echo -e "Cambios en disco descartados al apagar (-snapshot)." ;;
                *VNC*) echo -e "Conexión remota por VNC 5901." ;;
                *Headless*) echo -e "Segundo plano sin GUI." ;;
                *"Adjuntar / Expulsar ISO"*) echo -e "Expulsa la ISO tras instalar o adjunta otra." ;;
                *"Adjuntar Discos"*) echo -e "Discos e ISOs adicionales." ;;
                *"Editar Recursos"*) echo -e "Cambia RAM, CPU, red, firmware, TPM y pantalla." ;;
                *"Acceso Rápido"*) echo -e "Copia comandos SSH/ejecución al portapapeles." ;;
                *"Control QMP"*) echo -e "Pausa, reinicio, dump y apagado limpio." ;;
                *Snapshots*) echo -e "Puntos de restauración QCOW2." ;;
                *"Modo Laboratorio"*) echo -e "Herramientas de pentest para esta VM." ;;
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
                1*) echo -e "CREAR VM:\n - Perfil General (NAT, UEFI/TPM) o Laboratorio (virbr0, sandbox).\n - Instala cualquier ISO de Linux o Windows." ;;
                2*) echo -e "GESTIONAR VMs:\n - Arrancar, editar recursos, ISO, snapshots, exportar y borrar." ;;
                3*) echo -e "CLONACIÓN RÁPIDA:\n - Disco enlazado copy-on-write con metadatos propios." ;;
                4*) echo -e "IMPORTAR:\n - QCOW2/IMG/RAW/VMDK/OVA o bundle .tar.gz." ;;
                5*) echo -e "BIBLIOTECA DE ISOs:\n - Lista, añade directorios y crea VMs desde una imagen." ;;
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
