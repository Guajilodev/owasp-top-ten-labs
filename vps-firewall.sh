#!/usr/bin/env bash
# Endurecimiento de egress para el VPS que hospeda labot10.
# Bloquea que un container comprometido alcance el host (SSH, paneles),
# otras redes internas o el servicio de metadatos del proveedor.
# Los labs siguen funcionando: web->db y web->internet quedan habilitados.
#
# Uso (en el VPS, como root):
#   ./vps-firewall.sh apply     # aplica las reglas en caliente
#   ./vps-firewall.sh save      # las persiste entre reinicios
#
# Subredes fijadas en docker-compose.yml:
#   backend  172.28.0.0/24  (web <-> db, interna)
#   frontend 172.28.1.0/24  (web -> NAT/internet)
#
# Nota: Docker bypasea ufw; estas reglas van en la cadena propia
# de Docker (DOCKER-USER) y en INPUT del host. Aplican a TODOS los
# containers del host (incluidos otros proyectos): solo dejan salir
# trafico a internet y a la subred backend.

set -euo pipefail

BACKEND_SUBNET="172.28.0.0/24"

apply() {
  # 1. Containers -> host: cerrado (protege SSH y cualquier panel del VPS).
  iptables -I INPUT -i docker0 -j DROP
  iptables -I INPUT -i br-+ -j DROP

  # 2. DOCKER-USER: trafico between containers solo sale a internet + backend.
  #    Se insertan en orden: established primero, luego allow backend,
  #    luego bloquear resto de redes privadas y metadatos.
  iptables -I DOCKER-USER 1 -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
  iptables -I DOCKER-USER 2 --dst "$BACKEND_SUBNET" -j RETURN
  iptables -I DOCKER-USER 3 --dst 169.254.0.0/16 -j DROP
  iptables -I DOCKER-USER 4 --dst 192.168.0.0/16 -j DROP
  iptables -I DOCKER-USER 5 --dst 172.16.0.0/12 -j DROP
  iptables -I DOCKER-USER 6 --dst 10.0.0.0/8 -j DROP
}

save() {
  # Requiere iptables-persistent (apt install iptables-persistent).
  netfilter-persistent save
}

case "${1:-}" in
  apply) apply ;;
  save)  save ;;
  *) echo "Uso: $0 {apply|save}"; exit 1 ;;
esac
