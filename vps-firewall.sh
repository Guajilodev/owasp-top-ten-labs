#!/usr/bin/env bash
# Endurecimiento de egress para el VPS (ovhGuaji) que hospeda labot10.
# Bloquea que un container comprometido alcance el host (SSH, paneles,
# otros servicios en 0.0.0.0) o redes internas; los labs siguen saliendo
# a internet (A10 SSRF funciona normal).
#
# Uso (en el VPS, como root):
#   ./vps-firewall.sh apply     # aplica las reglas (idempotente)
#   ./vps-firewall.sh verify    # muestra el estado efectivo
#   ./vps-firewall.sh install    # unidad systemd: re-aplica en cada boot
#
# Subredes fijadas en docker-compose.yml:
#   backend  172.28.0.0/24  (web <-> db, red interna)
#   frontend 172.28.1.0/24  (web -> NAT/internet)
# Verificado en ovhGuaji: solo existe la bridge default (172.17.0.0/16),
# 172.28.x no colisiona. Si en el futuro se agregan otros stacks con sus
# propias redes docker, agregar sus subredes a ALLOW o re-scopear por
# interfaz, porque estas reglas DOCKER-USER aplican a todo el host.
#
# Persistencia: unit systemd (install) en vez de netfilter-persistent,
# porque su save() snapshottea los DNAT dinámicos de Docker con las IPs
# de los containers de hoy, y restaurar eso en boot (antes de que los
# containers existan) blackholea puertos publicados. La unidad re-aplica
# las reglas idempotentemente después de docker.service.
#
# Nota: Docker bypasea ufw; por eso DOCKER-USER + INPUT, no perfiles ufw.

set -euo pipefail

BACKEND="172.28.0.0/24"
FRONTEND="172.28.1.0/24"
UNIT_PATH="/etc/systemd/system/vps-firewall.service"

# Inserta la regla en <posicion> solo si no existe (idempotente).
# Uso: ipt_ensure <cadena> <posicion> <regla...>
#   ipt_ensure INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
ipt_ensure() {
  local chain="$1"; local pos="$2"; shift 2
  if ! iptables -C "$chain" "$@" 2>/dev/null; then
    iptables -I "$chain" "$pos" "$@"
  fi
}

require_docker_chains() {
  if ! iptables -nL DOCKER-USER >/dev/null 2>&1; then
    echo "ERROR: la cadena DOCKER-USER no existe (¿docker.service corriendo?). Nada fue mutado." >&2
    exit 1
  fi
}

apply() {
  require_docker_chains

  # 1. Containers -> host: solo conexiones iniciadas por el host vuelven
  #    (ESTABLISHED/RELATED); toda conexion NUEVA desde un container al
  #    host (SSH, paneles, gateway) se cae. Sin el ACCEPT de established,
  #    los puertos publicados (127.0.0.1:8081) se romperian.
  ipt_ensure INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  ipt_ensure INPUT 2 -i docker0 -j DROP
  ipt_ensure INPUT 3 -i br-+ -j DROP

  # 2. DOCKER-USER: el container solo sale a internet y a las subredes
  #    propias del proyecto (backend y frontend).
  ipt_ensure DOCKER-USER 1 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  ipt_ensure DOCKER-USER 2 --dst "$BACKEND" -j RETURN
  ipt_ensure DOCKER-USER 3 --dst "$FRONTEND" -j RETURN
  ipt_ensure DOCKER-USER 4 --dst 169.254.0.0/16 -j DROP
  ipt_ensure DOCKER-USER 5 --dst 192.168.0.0/16 -j DROP
  ipt_ensure DOCKER-USER 6 --dst 172.16.0.0/12 -j DROP
  ipt_ensure DOCKER-USER 7 --dst 10.0.0.0/8 -j DROP

  echo "OK: reglas aplicadas."
  verify
}

verify() {
  echo "== INPUT (docker) =="
  iptables -S INPUT | grep -E 'docker0|br-\+|ESTABLISHED,RELATED' || echo "(sin reglas)"
  echo "== DOCKER-USER =="
  iptables -S DOCKER-USER 2>/dev/null || echo "(DOCKER-USER no existe: ¿docker corriendo?)"
}

install() {
  local script_path
  script_path="$(readlink -f "$0")"
  # systemd no cita ExecStart de forma literal: espacios, % (specifiers)
  # o saltos de linea romperian la unidad o inyectarian directivas,
  # y un script escribible por no-root ejecuta como root en cada boot.
  if [[ ! "$script_path" =~ ^/[A-Za-z0-9._/-]+$ ]]; then
    echo "ERROR: ruta del script con caracteres no seguros para ExecStart ('$script_path'). Copialo a /root/ primero." >&2
    exit 1
  fi
  local perms
  perms=$(( 8#$(stat -c %a "$script_path") ))
  if [ "$(stat -c %U "$script_path")" != "root" ] || [ $(( perms & 8#22 )) -ne 0 ]; then
    echo "ERROR: '$script_path' debe ser de root y no escribible por grupo/otros (la unidad lo ejecuta como root en cada boot)." >&2
    exit 1
  fi
  cat > "$UNIT_PATH" <<EOF
[Unit]
Description=vps-firewall egress rules for labot10 containers
After=docker.service
Wants=docker.service

[Service]
Type=oneshot
ExecStart=$script_path apply
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now vps-firewall.service
  echo "OK: unit instalada y habilitada (se re-aplica en cada boot tras docker.service)."
  systemctl status vps-firewall.service --no-pager | head -6
}

case "${1:-}" in
  apply)   apply ;;
  verify)  verify ;;
  install) install ;;
  *) echo "Uso: $0 {apply|verify|install}"; exit 1 ;;
esac
