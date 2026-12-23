#!/usr/bin/env bash
# ==============================================================================
#  HCR-BTPASS · Panel Interactivo de Administración HCR (ARM64 / x86_64)
# ==============================================================================
set -euo pipefail

REPO_RAW="https://raw.githubusercontent.com/wilderr19/HCR-BTPASS/main"
BIN_PATH="/bin/HCR"
CONF_DIR="/etc/hcr"
CONF_FILE="/etc/hcr/hcr.conf"
SERVICE_FILE="/etc/systemd/system/hcr-server.service"

C_RESET='\033[0m'
C_BOLD='\033[1m'
C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_DIM='\033[0;37m'

if [[ "$(id -u)" -ne 0 ]]; then
  echo -e "${C_RED}[ERR] Ejecuta el panel como root: sudo hcr${C_RESET}"
  exit 1
fi

load_conf() {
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
  fi
}

save_and_apply() {
  mkdir -p "${CONF_DIR}"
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
  open_fw "${LISTEN_PORT}"
}

open_fw() {
  local port="$1"
  if command -v iptables >/dev/null 2>&1; then
    iptables -C INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || iptables -I INPUT 1 -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || true
    command -v ip6tables >/dev/null 2>&1 && {
      ip6tables -C INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || ip6tables -I INPUT 1 -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1 || true
    }
    if command -v netfilter-persistent >/dev/null 2>&1; then
      netfilter-persistent save >/dev/null 2>&1 || true
    elif [[ -d /etc/iptables ]]; then
      iptables-save > /etc/iptables/rules.v4 2>/dev/null || true
    fi
  fi
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
    ufw allow "${port}/tcp" >/dev/null 2>&1 || true
  fi
}

pause() {
  echo ""
  read -r -p "Presiona ENTER para continuar..." _ || true
}

draw_header() {
  load_conf
  clear 2>/dev/null || true
  local os_name arch_name status_txt active_conns mem_rss diag_txt
  os_name="$(grep '^PRETTY_NAME=' /etc/os-release 2>/dev/null | cut -d= -f2- | tr -d '"' || uname -s)"
  arch_name="$(uname -m)"
  if systemctl is-active --quiet hcr-server 2>/dev/null; then
    status_txt="${C_GREEN}ACTIVO ●${C_RESET}"
  else
    status_txt="${C_RED}DETENIDO ○${C_RESET}"
  fi
  active_conns="$(ss -tnp 2>/dev/null | grep -c ":${LISTEN_PORT}" || true)"
  active_conns="${active_conns:-0}"
  mem_rss="$(ps -C HCR -o rss= 2>/dev/null | awk '{sum+=$1} END {printf "%.1f MB", sum/1024}')"
  [[ -z "${mem_rss}" ]] && mem_rss="0.0 MB"
  if [[ "${STATS_INTERVAL}" != "0" && -n "${STATS_INTERVAL}" ]]; then
    diag_txt="${C_YELLOW}ON (${STATS_INTERVAL})${C_RESET}"
  else
    diag_txt="OFF"
  fi

  echo -e "${C_CYAN}╔══════════════════════════════════════════════════════════════╗${C_RESET}"
  echo -e "${C_CYAN}║         ⚡ HCR-BTPASS · PANEL DE CONTROL HCR SERVER          ║${C_RESET}"
  echo -e "${C_CYAN}╠══════════════════════════════════════════════════════════════╣${C_RESET}"
  echo -e "${C_CYAN}║${C_RESET}  Sistema     : ${os_name}"
  echo -e "${C_CYAN}║${C_RESET}  Arq / RAM   : ${arch_name}  ·  RAM HCR: ${mem_rss}"
  echo -e "${C_CYAN}║${C_RESET}  Estado      : ${status_txt}   (Conexiones TCP puerto ${LISTEN_PORT}: ${active_conns})"
  echo -e "${C_CYAN}║${C_RESET}  Modo / SSH  : ${C_BOLD}${TRANSPORT_MODE}${C_RESET}  ·  Puerto ${C_BOLD}${LISTEN_PORT}${C_RESET} → 127.0.0.1:${TARGET_PORT}"
  echo -e "${C_CYAN}║${C_RESET}  Límites     : Sesiones ${MAX_SESSIONS} (IP: ${MAX_SESSIONS_PER_IP}) · Frame ${MAX_DL_FRAME}B · Poll ${DL_POLL_TIMEOUT}"
  echo -e "${C_CYAN}║${C_RESET}  Diagnóstico : ${diag_txt}"
  echo -e "${C_CYAN}╚══════════════════════════════════════════════════════════════╝${C_RESET}"
  echo ""
  echo -e "  ${C_YELLOW}[1]${C_RESET} 🔌 Cambiar puerto HCR"
  echo -e "  ${C_YELLOW}[2]${C_RESET} 🔒 Cambiar modo de transporte (auto / plain / tls)"
  echo -e "  ${C_YELLOW}[3]${C_RESET} ⚙️  Ajustar límites y rendimiento (sesiones / frame / poll)"
  echo -e "  ${C_YELLOW}[4]${C_RESET} 🧪 Prueba real en vivo (Handshake HCR + Banner SSH)"
  echo -e "  ${C_YELLOW}[5]${C_RESET} 📊 Diagnóstico (activar/desactivar stats 5s) y ver logs"
  echo -e "  ${C_YELLOW}[6]${C_RESET} 🔄 Reiniciar / Detener / Iniciar servicio"
  echo -e "  ${C_YELLOW}[7]${C_RESET} 🛡️  Reabrir Firewall Oracle Cloud (iptables + ufw)"
  echo -e "  ${C_YELLOW}[8]${C_RESET} ⬆️  Actualizar binario y panel desde GitHub"
  echo -e "  ${C_YELLOW}[9]${C_RESET} 🗑️  Desinstalar HCR completamente"
  echo -e "  ${C_YELLOW}[0]${C_RESET} 🚪 Salir"
  echo ""
}

opt_change_port() {
  read -r -p "Nuevo puerto TCP HCR [${LISTEN_PORT}]: " np
  np="${np:-$LISTEN_PORT}"
  if ! [[ "${np}" =~ ^[0-9]+$ ]] || (( np < 1 || np > 65535 )); then
    echo -e "${C_RED}Puerto inválido.${C_RESET}"; pause; return
  fi
  local busy
  busy="$(ss -tlnp 2>/dev/null | grep -E "[:.]${np}[[:space:]]" | grep -v '"HCR"' || true)"
  if [[ -n "${busy}" ]]; then
    echo -e "${C_RED}Puerto ${np} ocupado por otro proceso:${C_RESET}\n${busy}"
    pause; return
  fi
  LISTEN_PORT="${np}"
  save_and_apply
  echo -e "${C_GREEN}✅ Puerto actualizado a ${LISTEN_PORT} y firewall abierto.${C_RESET}"
  pause
}

opt_change_mode() {
  echo "  [1] auto  (Plain + TLS en el mismo puerto — Recomendado)"
  echo "  [2] plain (Solo TCP plano)"
  echo "  [3] tls   (Solo TLS)"
  read -r -p "Selecciona modo [1-3]: " mc
  case "${mc}" in
    1) TRANSPORT_MODE="auto" ;;
    2) TRANSPORT_MODE="plain" ;;
    3) TRANSPORT_MODE="tls" ;;
    *) echo -e "${C_RED}Opción inválida.${C_RESET}"; pause; return ;;
  esac
  if [[ "${TRANSPORT_MODE}" != "plain" ]]; then
    read -r -p "Ruta certificado PEM (vacío = autofirmado automático) [${TLS_CERT}]: " cpath
    if [[ -n "${cpath}" ]]; then
      read -r -p "Ruta llave privada PEM [${TLS_KEY}]: " kpath
      if [[ -f "${cpath}" && -f "${kpath}" ]]; then
        TLS_CERT="${cpath}"; TLS_KEY="${kpath}"
      else
        echo -e "${C_YELLOW}Archivos no encontrados; se usará certificado autofirmado automático.${C_RESET}"
        TLS_CERT=""; TLS_KEY=""
      fi
    else
      TLS_CERT=""; TLS_KEY=""
    fi
  fi
  save_and_apply
  echo -e "${C_GREEN}✅ Modo actualizado a ${TRANSPORT_MODE}.${C_RESET}"
  pause
}

opt_tuning() {
  read -r -p "Máx sesiones globales [${MAX_SESSIONS}]: " v1
  read -r -p "Máx sesiones por IP [${MAX_SESSIONS_PER_IP}]: " v2
  read -r -p "Max download frame en bytes (1024-262140) [${MAX_DL_FRAME}]: " v3
  read -r -p "Download poll timeout (ej. 8s, 15s, 25s) [${DL_POLL_TIMEOUT}]: " v4
  [[ "${v1}" =~ ^[0-9]+$ ]] && MAX_SESSIONS="${v1}"
  [[ "${v2}" =~ ^[0-9]+$ ]] && MAX_SESSIONS_PER_IP="${v2}"
  [[ "${v3}" =~ ^[0-9]+$ ]] && MAX_DL_FRAME="${v3}"
  [[ -n "${v4}" ]] && DL_POLL_TIMEOUT="${v4}"
  save_and_apply
  echo -e "${C_GREEN}✅ Parámetros aplicados y servicio reiniciado.${C_RESET}"
  pause
}

opt_live_test() {
  echo -e "${C_CYAN}Probando 127.0.0.1:${LISTEN_PORT} (modo ${TRANSPORT_MODE})...${C_RESET}"
  if ! systemctl is-active --quiet hcr-server; then
    echo -e "${C_RED}❌ hcr-server está detenido.${C_RESET}"; pause; return
  fi
  python3 - "${LISTEN_PORT}" "${TRANSPORT_MODE}" <<'PY'
import hashlib, os, socket, ssl, struct, sys, time

port = int(sys.argv[1])
mode = sys.argv[2]

def transform(sid, op, seq, d, buf):
    bidx = 0
    for off in range(0, len(buf), 32):
        ks = hashlib.sha256(sid + bytes([op]) + struct.pack(">Q", seq) + bytes([d]) + struct.pack(">I", bidx)).digest()
        bidx += 1
        for i in range(min(32, len(buf) - off)):
            buf[off + i] ^= ks[i]

def run_test(use_tls):
    t0 = time.time()
    sid = os.urandom(16)
    def req(op, tok, seq, payload=b""):
        enc = bytearray(payload)
        transform(sid, op, seq, 0, enc)
        pkt = bytes([op, 1]) + sid + tok + struct.pack(">QI", seq, len(enc)) + bytes(enc)
        raw = socket.create_connection(("127.0.0.1", port), timeout=5)
        if use_tls:
            ctx = ssl.create_default_context()
            ctx.check_hostname = False
            ctx.verify_mode = ssl.CERT_NONE
            s = ctx.wrap_socket(raw, server_hostname="127.0.0.1")
        else:
            s = raw
        s.sendall(pkt)
        hdr = b""
        while len(hdr) < 14:
            c = s.recv(14 - len(hdr))
            if not c: break
            hdr += c
        st, _, rseq, rlen = struct.unpack(">BBQI", hdr)
        body = b""
        while len(body) < rlen:
            c = s.recv(rlen - len(body))
            if not c: break
            body += c
        s.close()
        dec = bytearray(body)
        transform(sid, op, rseq, 1, dec)
        return st, bytes(dec)
    st, d = req(1, bytes(32), 0, b"")
    assert st == 0 and len(d) >= 32, f"OpHello falló (status={st})"
    tok = d[:32]
    st2, d2 = req(3, tok, 0, b"")
    req(5, tok, 0, b"")
    banner = d2[4:].decode("utf-8", "ignore").strip() if len(d2) > 4 else "(sin banner)"
    ms = int((time.time() - t0) * 1000)
    lbl = "TLS" if use_tls else "PLAIN"
    print(f"  ✅ [{lbl}] Handshake OK en {ms} ms · OpenSSH: {banner}")

tests = [False, True] if mode == "auto" else ([True] if mode == "tls" else [False])
for t in tests:
    try:
        run_test(t)
    except Exception as e:
        print(f"  ❌ [{'TLS' if t else 'PLAIN'}] Error: {e}")
PY
  pause
}

opt_diag_logs() {
  echo "  [1] Alternar estadísticas de sesión cada 5s (actual: ${STATS_INTERVAL})"
  echo "  [2] Ver últimos 35 logs de hcr-server"
  echo "  [3] Ver logs en vivo (Ctrl+C para volver)"
  read -r -p "Opción [1-3]: " dc
  case "${dc}" in
    1)
      if [[ "${STATS_INTERVAL}" == "0" || -z "${STATS_INTERVAL}" ]]; then
        STATS_INTERVAL="5s"
      else
        STATS_INTERVAL="0"
      fi
      save_and_apply
      echo -e "${C_GREEN}✅ Diagnóstico ahora: ${STATS_INTERVAL}${C_RESET}"
      pause
      ;;
    2)
      journalctl -u hcr-server -n 35 --no-pager || true
      pause
      ;;
    3)
      echo -e "${C_DIM}Mostrando logs en vivo (pulsa Ctrl+C para salir)...${C_RESET}"
      journalctl -u hcr-server -f --no-pager || true
      ;;
  esac
}

opt_service_ctrl() {
  echo "  [1] Reiniciar"
  echo "  [2] Detener"
  echo "  [3] Iniciar"
  read -r -p "Opción [1-3]: " sc
  case "${sc}" in
    1) systemctl restart hcr-server && echo -e "${C_GREEN}✅ Reiniciado.${C_RESET}" ;;
    2) systemctl stop hcr-server && echo -e "${C_YELLOW}⏹️ Detenido.${C_RESET}" ;;
    3) systemctl start hcr-server && echo -e "${C_GREEN}✅ Iniciado.${C_RESET}" ;;
  esac
  pause
}

opt_update() {
  echo -e "${C_CYAN}Actualizando desde GitHub...${C_RESET}"
  bash <(curl -fsSL "${REPO_RAW}/install.sh")
  exit 0
}

opt_uninstall() {
  read -r -p "¿Seguro que deseas desinstalar HCR (no afecta ChumoGH ni SSH)? [s/N]: " yn
  if [[ "${yn,,}" != "s" ]]; then
    return
  fi
  systemctl stop hcr-server >/dev/null 2>&1 || true
  systemctl disable hcr-server >/dev/null 2>&1 || true
  rm -f "${SERVICE_FILE}" "${BIN_PATH}" "/usr/local/bin/hcr-panel" "/usr/local/bin/hcr"
  rm -rf "${CONF_DIR}"
  systemctl daemon-reload
  echo -e "${C_GREEN}✅ HCR desinstalado limpiamente.${C_RESET}"
  exit 0
}

while true; do
  draw_header
  read -r -p "Selecciona una opción [0-9]: " choice || break
  case "${choice}" in
    1) opt_change_port ;;
    2) opt_change_mode ;;
    3) opt_tuning ;;
    4) opt_live_test ;;
    5) opt_diag_logs ;;
    6) opt_service_ctrl ;;
    7) open_fw "${LISTEN_PORT}"; echo -e "${C_GREEN}✅ Firewall actualizado para TCP ${LISTEN_PORT}.${C_RESET}"; pause ;;
    8) opt_update ;;
    9) opt_uninstall ;;
    0) exit 0 ;;
    *) echo -e "${C_RED}Opción inválida.${C_RESET}"; sleep 1 ;;
  esac
done
