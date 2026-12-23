#!/usr/bin/env bash
# ==============================================================================
#  HCR-BTPASS · Instalador Universal HCR Server (Oracle Cloud ARM64 + x86_64)
#  Compatible con Ubuntu 20.04 / 22.04 / 24.04 y Debian 11 / 12
#  Convive sin conflictos con ChumoGH, OpenSSH, ZIVPN, FastDNS y BHTTP
# ==============================================================================
set -euo pipefail

REPO_RAW="https://raw.githubusercontent.com/wilderr19/HCR-BTPASS/main"
BIN_PATH="/bin/HCR"
CONF_DIR="/etc/hcr"
CONF_FILE="/etc/hcr/hcr.conf"
SERVICE_FILE="/etc/systemd/system/hcr-server.service"
PANEL_PATH="/usr/local/bin/hcr-panel"
PANEL_LINK="/usr/local/bin/hcr"

# Colores
C_RESET='\033[0m'
C_BOLD='\033[1m'
C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_BLUE='\033[1;34m'
C_DIM='\033[0;37m'

info()  { echo -e "${C_CYAN}[INFO]${C_RESET} $*"; }
ok()    { echo -e "${C_GREEN}[ OK ]${C_RESET} $*"; }
warn()  { echo -e "${C_YELLOW}[WARN]${C_RESET} $*"; }
err()   { echo -e "${C_RED}[ERR ]${C_RESET} $*"; }

# Leer entrada del usuario de forma segura incluso si se ejecuta via curl | bash
ask() {
  local prompt="$1"
  local default_val="$2"
  local var_name="$3"
  local answer=""
  if [[ -r /dev/tty ]]; then
    read -r -p "$(echo -e "${C_BOLD}${prompt}${C_RESET} [${C_CYAN}${default_val}${C_RESET}]: ")" answer < /dev/tty || true
  fi
  if [[ -z "${answer}" ]]; then
    answer="${default_val}"
  fi
  printf -v "${var_name}" '%s' "${answer}"
}

require_root() {
  if [[ "$(id -u)" -ne 0 ]]; then
    err "Este instalador debe ejecutarse como root (usa: sudo bash install.sh)."
    exit 1
  fi
}

detect_system() {
  if [[ -f /etc/os-release ]]; then
    # shellcheck disable=SC1091
    source /etc/os-release
    OS_NAME="${PRETTY_NAME:-Linux}"
  else
    OS_NAME="$(uname -s)"
  fi

  local raw_arch
  raw_arch="$(uname -m)"
  case "${raw_arch}" in
    aarch64|arm64)
      GO_ARCH="arm64"
      ARCH_LABEL="ARM64 (aarch64 / Oracle Cloud)"
      ;;
    x86_64|amd64)
      GO_ARCH="amd64"
      ARCH_LABEL="x86_64 (amd64)"
      ;;
    *)
      err "Arquitectura no soportada: ${raw_arch}. Solo ARM64 y x86_64."
      exit 1
      ;;
  esac
}

install_deps() {
  info "Verificando dependencias base (sin alterar servicios existentes)..."
  local missing=()
  command -v curl >/dev/null 2>&1 || missing+=(curl)
  command -v ss >/dev/null 2>&1 || missing+=(iproute2)
  command -v iptables >/dev/null 2>&1 || missing+=(iptables)
  command -v python3 >/dev/null 2>&1 || missing+=(python3)
  [[ -f /etc/ssl/certs/ca-certificates.crt ]] || missing+=(ca-certificates)

  if [[ ${#missing[@]} -gt 0 ]]; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq >/dev/null 2>&1 || true
    apt-get install -y -qq "${missing[@]}" >/dev/null 2>&1 || {
      warn "No se pudieron instalar algunos paquetes opcionales: ${missing[*]}"
    }
  fi
  ok "Dependencias listas."
}

port_in_use_by_other() {
  local port="$1"
  if ! command -v ss >/dev/null 2>&1; then
    return 1
  fi
  local hit
  hit="$(ss -tlnp 2>/dev/null | grep -E "[:.]${port}[[:space:]]" | grep -v '"HCR"' || true)"
  if [[ -n "${hit}" ]]; then
    echo "${hit}"
    return 0
  fi
  return 1
}

open_firewall_port() {
  local port="$1"
  info "Configurando firewall para puerto TCP ${port} (Oracle Cloud / Ubuntu)..."

  if command -v iptables >/dev/null 2>&1; then
    if ! iptables -C INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1; then
      # Insertar al inicio de INPUT para quedar ANTES de la regla REJECT por defecto de Oracle Cloud
      iptables -I INPUT 1 -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || true
    fi
    if command -v ip6tables >/dev/null 2>&1; then
      if ! ip6tables -C INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1; then
        ip6tables -I INPUT 1 -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || true
      fi
    fi
    if command -v netfilter-persistent >/dev/null 2>&1; then
      netfilter-persistent save >/dev/null 2>&1 || true
    elif [[ -d /etc/iptables ]]; then
      iptables-save > /etc/iptables/rules.v4 2>/dev/null || true
      command -v ip6tables-save >/dev/null 2>&1 && ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true
    fi
  fi

  if command -v ufw >/dev/null 2>&1; then
    if ufw status 2>/dev/null | grep -qi "Status: active"; then
      ufw allow "${port}/tcp" >/dev/null 2>&1 || true
    fi
  fi
  ok "Regla de firewall TCP ${port} aplicada y guardada."
}

download_binary() {
  local bin_url="${REPO_RAW}/bin/hcr-server-linux-${GO_ARCH}"
  local tmp_bin="/tmp/hcr-server-download.$$"
  info "Descargando binario nativo HCR para ${ARCH_LABEL}..."
  if ! curl -fsSL --connect-timeout 15 --max-time 60 "${bin_url}" -o "${tmp_bin}"; then
    rm -f "${tmp_bin}"
    err "No se pudo descargar el binario desde ${bin_url}"
    exit 1
  fi

  # Verificar cabecera ELF válida
  local magic
  magic="$(head -c 4 "${tmp_bin}" | od -An -tx1 | tr -d ' \n')"
  if [[ "${magic}" != "7f454c46" ]]; then
    rm -f "${tmp_bin}"
    err "El archivo descargado no es un binario ELF válido."
    exit 1
  fi

  chmod 0755 "${tmp_bin}"

  # Verificar que el binario ejecuta en esta arquitectura
  local ver_out
  if ! ver_out="$("${tmp_bin}" -version 2>&1)"; then
    rm -f "${tmp_bin}"
    err "El binario no pudo ejecutarse en esta arquitectura (${GO_ARCH})."
    exit 1
  fi

  # Detener servicio actual si estaba corriendo antes de reemplazar /bin/HCR
  systemctl stop hcr-server >/dev/null 2>&1 || true

  if [[ -f "${BIN_PATH}" && ! -f "${BIN_PATH}.orig.bak" ]]; then
    cp -a "${BIN_PATH}" "${BIN_PATH}.orig.bak" 2>/dev/null || true
  fi

  mv -f "${tmp_bin}" "${BIN_PATH}"
  chmod 0755 "${BIN_PATH}"
  ok "Binario nativo instalado en ${BIN_PATH}: ${ver_out}"
}

download_panel() {
  info "Instalando panel interactivo (comando: hcr)..."
  local tmp_panel="/tmp/hcr-panel-download.$$"
  if curl -fsSL --connect-timeout 15 --max-time 30 "${REPO_RAW}/hcr-panel.sh" -o "${tmp_panel}"; then
    sed -i 's/\r$//' "${tmp_panel}"
    mv -f "${tmp_panel}" "${PANEL_PATH}"
    chmod 0755 "${PANEL_PATH}"
    ln -sf "${PANEL_PATH}" "${PANEL_LINK}"
    ok "Panel instalado: ejecuta 'hcr' en cualquier momento."
  else
    rm -f "${tmp_panel}"
    warn "No se pudo descargar hcr-panel.sh (el servicio HCR seguirá funcionando normal)."
  fi
}

write_config_and_service() {
  mkdir -p "${CONF_DIR}"
  chmod 0755 "${CONF_DIR}"

  cat > "${CONF_FILE}" <<EOF
LISTEN_PORT="${LISTEN_PORT}"
TARGET_PORT="${TARGET_PORT}"
TRANSPORT_MODE="${TRANSPORT_MODE}"
MAX_DL_FRAME="${MAX_DL_FRAME}"
DL_POLL_TIMEOUT="${DL_POLL_TIMEOUT}"
MAX_SESSIONS="${MAX_SESSIONS}"
MAX_SESSIONS_PER_IP="${MAX_SESSIONS_PER_IP}"
MAX_CONNECTIONS="${MAX_CONNECTIONS}"
TLS_CERT="${TLS_CERT}"
TLS_KEY="${TLS_KEY}"
STATS_INTERVAL="${STATS_INTERVAL}"
EXEC_MODE="systemd"
EOF
  chmod 0644 "${CONF_FILE}"

  local extra_args=""
  if [[ -n "${TLS_CERT}" && -n "${TLS_KEY}" ]]; then
    extra_args+=" --tls-cert ${TLS_CERT} --tls-key ${TLS_KEY}"
  fi
  if [[ "${STATS_INTERVAL}" != "0" && -n "${STATS_INTERVAL}" ]]; then
    extra_args+=" --session-stats-interval ${STATS_INTERVAL}"
  fi

  cat > "${SERVICE_FILE}" <<EOF
[Unit]
Description=Winzap HCR Relay Server (ARM64/AMD64)
Wants=network-online.target
After=network-online.target ssh.service sshd.service
StartLimitIntervalSec=60
StartLimitBurst=5

[Service]
Type=simple
User=root
Group=root
WorkingDirectory=${CONF_DIR}
ExecStart=${BIN_PATH} --listen 0.0.0.0:${LISTEN_PORT} --target 127.0.0.1:${TARGET_PORT} --transport ${TRANSPORT_MODE} --max-sessions ${MAX_SESSIONS} --max-sessions-per-ip ${MAX_SESSIONS_PER_IP} --max-connections ${MAX_CONNECTIONS} --max-download-frame ${MAX_DL_FRAME} --download-poll-timeout ${DL_POLL_TIMEOUT}${extra_args}
Restart=always
RestartSec=3s
TimeoutStopSec=15s
KillSignal=SIGTERM
LimitNOFILE=8192
MemoryMax=512M
StandardOutput=journal
StandardError=journal
SyslogIdentifier=hcr-server

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable hcr-server >/dev/null 2>&1 || true
  systemctl restart hcr-server
}

verify_live_handshake() {
  sleep 1.5
  if ! systemctl is-active --quiet hcr-server; then
    err "El servicio hcr-server no quedó activo. Revisa: journalctl -u hcr-server -n 30"
    exit 1
  fi
  ok "Servicio systemd hcr-server: ACTIVO"

  if command -v python3 >/dev/null 2>&1; then
    info "Ejecutando prueba real de conexión HCR + SSH local (127.0.0.1:${LISTEN_PORT})..."
    local test_res
    test_res="$(python3 - "${LISTEN_PORT}" "${TRANSPORT_MODE}" <<'PY'
import hashlib, os, socket, ssl, struct, sys

port = int(sys.argv[1])
mode = sys.argv[2]

def transform(sid, op, seq, d, buf):
    bidx = 0
    for off in range(0, len(buf), 32):
        ks = hashlib.sha256(sid + bytes([op]) + struct.pack(">Q", seq) + bytes([d]) + struct.pack(">I", bidx)).digest()
        bidx += 1
        for i in range(min(32, len(buf) - off)):
            buf[off + i] ^= ks[i]

def do_req(use_tls, op, sid, tok, seq, payload=b""):
    enc = bytearray(payload)
    transform(sid, op, seq, 0, enc)
    req = bytes([op, 1]) + sid + tok + struct.pack(">QI", seq, len(enc)) + bytes(enc)
    raw = socket.create_connection(("127.0.0.1", port), timeout=5)
    if use_tls:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        s = ctx.wrap_socket(raw, server_hostname="127.0.0.1")
    else:
        s = raw
    s.sendall(req)
    hdr = b""
    while len(hdr) < 14:
        c = s.recv(14 - len(hdr))
        if not c: break
        hdr += c
    st, ver, rseq, rlen = struct.unpack(">BBQI", hdr)
    body = b""
    while len(body) < rlen:
        c = s.recv(rlen - len(body))
        if not c: break
        body += c
    s.close()
    dec = bytearray(body)
    transform(sid, op, rseq, 1, dec)
    return st, bytes(dec)

use_tls = (mode == "tls")
sid = os.urandom(16)
st, data = do_req(use_tls, 1, sid, bytes(32), 0, b"")
if st != 0 or len(data) < 32:
    print(f"FAIL_HELLO status={st}")
    sys.exit(1)
tok = data[:32]
st2, data2 = do_req(use_tls, 3, sid, tok, 0, b"")
do_req(use_tls, 5, sid, tok, 0, b"")
banner = data2[4:].decode("utf-8", "ignore").strip() if len(data2) > 4 else ""
print(f"HANDSHAKE_OK tls={use_tls} ssh_banner={banner}")
PY
    )" || true
    if echo "${test_res}" | grep -q "HANDSHAKE_OK"; then
      ok "Prueba real exitosa: ${test_res}"
    else
      warn "Servicio activo pero la prueba local devolvió: ${test_res:-sin respuesta} (verifica que OpenSSH esté escuchando en 127.0.0.1:${TARGET_PORT})."
    fi
  fi
}

main() {
  require_root
  detect_system

  clear 2>/dev/null || true
  echo -e "${C_CYAN}╔══════════════════════════════════════════════════════════════╗${C_RESET}"
  echo -e "${C_CYAN}║       ⚡ HCR-BTPASS · INSTALADOR UNIVERSAL HCR SERVER        ║${C_RESET}"
  echo -e "${C_CYAN}╠══════════════════════════════════════════════════════════════╣${C_RESET}"
  echo -e "${C_CYAN}║${C_RESET}  Sistema      : ${C_BOLD}${OS_NAME}${C_RESET}"
  echo -e "${C_CYAN}║${C_RESET}  Arquitectura : ${C_GREEN}${ARCH_LABEL}${C_RESET}"
  echo -e "${C_CYAN}╚══════════════════════════════════════════════════════════════╝${C_RESET}"
  echo ""

  install_deps

  # Cargar valores previos si existe hcr.conf
  LISTEN_PORT="8880"
  TARGET_PORT="22"
  TRANSPORT_MODE="auto"
  MAX_DL_FRAME="16384"
  DL_POLL_TIMEOUT="8s"
  MAX_SESSIONS="64"
  MAX_SESSIONS_PER_IP="32"
  MAX_CONNECTIONS="2048"
  TLS_CERT=""
  TLS_KEY=""
  STATS_INTERVAL="0"

  if [[ -f "${CONF_FILE}" ]]; then
    # shellcheck disable=SC1090
    source "${CONF_FILE}" 2>/dev/null || true
    info "Configuración previa detectada en ${CONF_FILE} (puerto ${LISTEN_PORT}, modo ${TRANSPORT_MODE})."
  fi

  # 1) Puerto con detección de conflictos
  while true; do
    ask "Puerto TCP para HCR" "${LISTEN_PORT}" LISTEN_PORT
    if ! [[ "${LISTEN_PORT}" =~ ^[0-9]+$ ]] || (( LISTEN_PORT < 1 || LISTEN_PORT > 65535 )); then
      err "Puerto inválido. Debe ser un número entre 1 y 65535."
      LISTEN_PORT="8880"
      continue
    fi
    local conflict
    if conflict="$(port_in_use_by_other "${LISTEN_PORT}")"; then
      warn "El puerto ${LISTEN_PORT} ya está ocupado por otro servicio:"
      echo -e "${C_DIM}${conflict}${C_RESET}"
      warn "Elige otro puerto para no afectar tus servicios existentes."
      LISTEN_PORT="8881"
      continue
    fi
    break
  done

  # 2) Modo de transporte
  echo ""
  echo -e "  ${C_BOLD}Modo de transporte HCR:${C_RESET}"
  echo -e "    ${C_GREEN}[1] auto${C_RESET}  — Acepta Plain y TLS en el mismo puerto (Recomendado)"
  echo -e "    ${C_CYAN}[2] plain${C_RESET} — Solo TCP plano (sin TLS)"
  echo -e "    ${C_CYAN}[3] tls${C_RESET}   — Solo TLS (certificado autofirmado o propio)"
  local mode_choice="1"
  case "${TRANSPORT_MODE}" in
    plain) mode_choice="2" ;;
    tls)   mode_choice="3" ;;
    *)     mode_choice="1" ;;
  esac
  ask "Elige modo [1-3]" "${mode_choice}" mode_choice
  case "${mode_choice}" in
    2) TRANSPORT_MODE="plain" ;;
    3) TRANSPORT_MODE="tls" ;;
    *) TRANSPORT_MODE="auto" ;;
  esac

  # 3) Puerto SSH destino
  ask "Puerto OpenSSH interno" "${TARGET_PORT}" TARGET_PORT
  if ! [[ "${TARGET_PORT}" =~ ^[0-9]+$ ]] || (( TARGET_PORT < 1 || TARGET_PORT > 65535 )); then
    TARGET_PORT="22"
  fi

  echo ""
  download_binary
  download_panel
  write_config_and_service
  open_firewall_port "${LISTEN_PORT}"
  verify_live_handshake

  local pub_ip
  pub_ip="$(curl -s --max-time 4 https://api.ipify.org 2>/dev/null || hostname -I | awk '{print $1}')"

  echo ""
  echo -e "${C_GREEN}╔══════════════════════════════════════════════════════════════╗${C_RESET}"
  echo -e "${C_GREEN}║            ✅ HCR INSTALADO Y ACTIVO CORRECTAMENTE           ║${C_RESET}"
  echo -e "${C_GREEN}╠══════════════════════════════════════════════════════════════╣${C_RESET}"
  echo -e "${C_GREEN}║${C_RESET}  IP VPS       : ${C_BOLD}${pub_ip}${C_RESET}"
  echo -e "${C_GREEN}║${C_RESET}  Puerto HCR   : ${C_BOLD}${LISTEN_PORT}${C_RESET}  (SSH destino 127.0.0.1:${TARGET_PORT})"
  echo -e "${C_GREEN}║${C_RESET}  Modo         : ${C_BOLD}${TRANSPORT_MODE}${C_RESET}  (compatible Plain/TLS según modo)"
  echo -e "${C_GREEN}║${C_RESET}  Arquitectura : ${C_BOLD}${GO_ARCH}${C_RESET}"
  echo -e "${C_GREEN}║${C_RESET}  Panel HCR    : ejecuta ${C_CYAN}hcr${C_RESET} o ${C_CYAN}sudo hcr${C_RESET}"
  echo -e "${C_GREEN}╚══════════════════════════════════════════════════════════════╝${C_RESET}"
  echo ""
  echo -e "${C_YELLOW}📌 Importante en Oracle Cloud:${C_RESET}"
  echo -e "   Asegúrate de tener abierto el puerto ${C_BOLD}TCP ${LISTEN_PORT}${C_RESET} en las"
  echo -e "   ${C_BOLD}Ingress Rules (Security List)${C_RESET} de tu VCN en Oracle Cloud."
  echo ""
}

main "$@"
