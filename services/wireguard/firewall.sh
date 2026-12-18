#!/bin/sh
# Tunnel iptables rules, called by wireguard's PostUp/PostDown:
# `sh /minigate/firewall.sh up|down %i`.
# Admins: full access. Guests: SWAG, MiniLab's games and Gitea SSH, Pi-hole DNS
# and internet.
# MiniLab's MinisButler: MiniCraft's web ports, relayed through the tunnel.
set -eu

WG="${2:-wg0}"
WG_IP=10.13.13.1
ADMINS=$(echo "${WG_ADMIN_PEERS:-}" | tr ',' ' ')
GUEST_TCP="80,443"
PIHOLE=172.20.0.3
HOST=172.20.0.1
MINILAB="$MINILAB_IP"
MINILAB_TCP="2222,25565"
MINILAB_UDP="2456:2458,16261:16262,27015,15637"
MINICRAFT=10.13.13.20

del() {
  while iptables "$@" 2>/dev/null; do :; done
}

down() {
  del -D INPUT -i "$WG" -j MINIGATE_IN
  del -D FORWARD -i "$WG" -j MINIGATE_FWD
  del -D FORWARD -i "$WG" -j ACCEPT
  del -D FORWARD -o "$WG" -j ACCEPT
  del -t nat -D PREROUTING -i "$WG" -d "$WG_IP" -j MINIGATE_DNAT
  del -t nat -D POSTROUTING -o eth+ -j MASQUERADE
  del -t nat -D PREROUTING -s "$MINILAB" -p tcp --dport 7125 -j DNAT --to-destination "$MINICRAFT:7125"
  del -t nat -D PREROUTING -s "$MINILAB" -p tcp --dport 7180 -j DNAT --to-destination "$MINICRAFT:80"
  del -t nat -D POSTROUTING -o "$WG" -s "$MINILAB" -j SNAT --to-source "$WG_IP"
  for chain in MINIGATE_IN MINIGATE_FWD; do
    iptables -F "$chain" 2>/dev/null || true
    iptables -X "$chain" 2>/dev/null || true
  done
  iptables -t nat -F MINIGATE_DNAT 2>/dev/null || true
  iptables -t nat -X MINIGATE_DNAT 2>/dev/null || true
}

up() {
  down

  iptables -A FORWARD -o "$WG" -j ACCEPT
  iptables -t nat -A POSTROUTING -o eth+ -j MASQUERADE

  iptables -t nat -A PREROUTING -s "$MINILAB" -p tcp --dport 7125 -j DNAT --to-destination "$MINICRAFT:7125"
  iptables -t nat -A PREROUTING -s "$MINILAB" -p tcp --dport 7180 -j DNAT --to-destination "$MINICRAFT:80"
  iptables -t nat -A POSTROUTING -o "$WG" -s "$MINILAB" -j SNAT --to-source "$WG_IP"

  iptables -t nat -N MINIGATE_DNAT
  iptables -t nat -A PREROUTING -i "$WG" -d "$WG_IP" -j MINIGATE_DNAT
  iptables -t nat -A MINIGATE_DNAT -p tcp -m multiport --dports "$MINILAB_TCP" -j DNAT --to-destination "$MINILAB"
  iptables -t nat -A MINIGATE_DNAT -p udp -m multiport --dports "$MINILAB_UDP" -j DNAT --to-destination "$MINILAB"
  for ip in $ADMINS; do
    iptables -t nat -A MINIGATE_DNAT -s "$ip" -p tcp --dport 22 -j DNAT --to-destination "$HOST:22"
  done

  iptables -N MINIGATE_FWD
  iptables -A FORWARD -i "$WG" -j MINIGATE_FWD
  iptables -A MINIGATE_FWD -m conntrack --ctstate ESTABLISHED,RELATED,DNAT -j ACCEPT
  for ip in $ADMINS; do
    iptables -A MINIGATE_FWD -s "$ip" -j ACCEPT
  done
  iptables -A MINIGATE_FWD -d "$PIHOLE" -p udp --dport 53 -j ACCEPT
  iptables -A MINIGATE_FWD -d "$PIHOLE" -p tcp --dport 53 -j ACCEPT
  for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16; do
    iptables -A MINIGATE_FWD -d "$net" -j DROP
  done
  iptables -A MINIGATE_FWD -j ACCEPT

  iptables -N MINIGATE_IN
  iptables -A INPUT -i "$WG" -j MINIGATE_IN
  iptables -A MINIGATE_IN -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  for ip in $ADMINS; do
    iptables -A MINIGATE_IN -s "$ip" -j ACCEPT
  done
  iptables -A MINIGATE_IN -p tcp -m multiport --dports "$GUEST_TCP" -j ACCEPT
  iptables -A MINIGATE_IN -p icmp -j ACCEPT
  iptables -A MINIGATE_IN -j DROP
}

case "${1:-}" in
  up) up ;;
  down) down ;;
  *) echo "usage: $0 up|down [interface]" >&2; exit 1 ;;
esac
