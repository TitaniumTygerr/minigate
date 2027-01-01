# MiniGate

The network layer of MiniHub, on a Raspberry Pi 4 B: WireGuard, Pi-hole, the SWAG reverse proxy, DuckDNS and a Cloudflare tunnel, all in Docker Compose. It's the only machine the internet can reach, and it lets VPN peers in to the services that [MiniLab](https://github.com/TitaniumTygerr/minilab) hosts.

## What this is

- **A base, not a turnkey product.** It's built around my own hardware and habits, and around MiniLab. Read it, take what's useful, adapt the rest (see [Adapting it](#adapting-it)).
- **Sized for a Raspberry Pi 4 B.** The OS runs from the SD card, all data lives on a USB SSD mounted at `/mnt/ssd`.
- **Private by design.** One UDP port is open to the internet: WireGuard. Web apps, game servers, DNS and admin access all go through the tunnel. There is one deliberate exception, [described below](#the-one-exception-pingvin-share).
- **One piece of a bigger whole.** MiniGate belongs to MiniHub, my personal set of small machines: MiniLab hosts the services, MiniCraft runs my 3D printer, and MinisButler keeps an eye on them from Discord.

MiniGate used to be MiniLab's network brick, when MiniLab ran on this same Pi. The services moved to a ThinkCentre, and the Pi kept the network.

## Network architecture

```mermaid
flowchart TB
    peers["VPN peers<br/>admins and guests"]
    visitor["Anyone with a<br/>Pingvin share link"]
    cf["Cloudflare<br/>quick tunnel"]
    router["Home router<br/>forwards 51820/udp only"]

    subgraph gate["MiniGate · Raspberry Pi 4 B · UFW denies everything but 51820/udp"]
        subgraph wgns["WireGuard network namespace"]
            wg["WireGuard<br/>10.13.13.1 · firewall.sh"]
            swag["SWAG<br/>reverse proxy, wildcard TLS"]
        end
        subgraph bridge["minigate bridge network · 172.20.0.0/24"]
            pihole["Pi-hole<br/>DNS + local records"]
            cloudflared["cloudflared"]
            proxy["Socket proxy<br/>+ probe"]
        end
        host["Host<br/>SSH"]
    end

    subgraph lab["MiniLab · home LAN"]
        apps["Web apps<br/>MinisButler"]
        games["Game servers<br/>Gitea SSH"]
        pingvin["Pingvin Share<br/>public port"]
    end

    minicraft["MiniCraft<br/>VPN peer 10.13.13.20"]

    peers -- "WireGuard · 51820/udp" --> router --> wg
    wg --> swag -- "LAN ports" --> apps
    swag --> minicraft
    wg -- "forwarded" --> games
    wg -- "DNS" --> pihole
    wg -. "admins only" .-> host
    wg -. "admins only" .-> lab
    visitor --> cf -- "outbound tunnel" --> cloudflared --> pingvin
    apps -- "MinisButler, relayed" --> wg
    wg --> minicraft
    apps -- "MinisButler watches MiniGate" --> proxy
```

### What's exposed

- The router forwards a single port, `51820/udp`, to WireGuard. UFW on the host denies everything else. SSH only accepts connections from the LAN and the VPN.
- SWAG shares WireGuard's network namespace (`network_mode: service:wireguard`), so peers reach it directly on the tunnel address. It proxies each app to the port MiniLab publishes on the LAN.
- The game servers and Gitea's SSH run on MiniLab. [services/wireguard/firewall.sh](services/wireguard/firewall.sh) forwards their ports from the tunnel address to MiniLab, so peers still connect to `10.13.13.1`.
- Peers use a full tunnel (`AllowedIPs = 0.0.0.0/0`): all their traffic goes through the Pi, so Pi-hole blocks ads on their devices wherever they are.
- MiniGate also publishes four ports on the LAN, for MiniLab: 7125 and 7180 [relay MiniCraft](#minicraft) to MinisButler, 2375 lets [MinisButler watch MiniGate](#minisbutler), and 20241 gives Pingvin the tunnel URL. Docker opens them ahead of UFW, and the router keeps them off the internet.

### How names resolve

Every web app has a real domain, `<app>.<subdomain>.duckdns.org`, with a valid wildcard TLS certificate. SWAG gets the certificate through a DNS challenge with DuckDNS, so no HTTP port ever has to be opened.

Publicly, those names point at the home IP, where nothing answers but WireGuard. Inside the tunnel, Pi-hole local records point them at `10.13.13.1`, where SWAG answers. The result: the names only work for VPN peers, and everyone gets proper HTTPS without self-signed certificates.

Pi-hole also holds the machines' names. SWAG reaches MiniLab as `mini.lab`, so that record must point at MiniLab's LAN IP.

### Admins and guests

WireGuard peers come in two kinds. `firewall.sh` applies the rules when the tunnel comes up, and the admin peers are listed in `.env` (`WG_ADMIN_PEERS`).

| Access | Guests | Admins |
|---|:-:|:-:|
| Web apps through SWAG | ✅ | ✅ |
| Game servers | ✅ | ✅ |
| Pi-hole DNS and internet through the tunnel | ✅ | ✅ |
| Gitea over SSH (port 2222) | ✅ | ✅ |
| Pi-hole admin UI, Vaultwarden admin page, Jellyfin metrics, MiniCraft's Mainsail | ❌ | ✅ |
| MiniGate's SSH | ❌ | ✅ |
| Home LAN (MiniLab's SSH and MariaDB, MiniCraft, …) | ❌ | ✅ |

Guests still need an account in each app: sign-ups are disabled in Nextcloud, Vaultwarden and Gitea.

### MiniCraft

MiniCraft only answers through the tunnel. MinisButler runs on MiniLab, so it reaches MiniCraft through MiniGate: MiniLab maps `mini.craft` to MiniGate's LAN IP, and `firewall.sh` relays port 7125 to Moonraker and port 7180 to Mainsail (which also serves the webcam), for MiniLab's IP only.

### MinisButler

MinisButler runs on MiniLab and watches MiniGate from there: its containers, the VPN peers, CPU, RAM, temperature, disks and backups. It goes through `docker-socket-proxy`, published on port 2375 and open to MiniLab's IP only. The proxy lets it list containers, read their stats, and run commands in two containers: `wireguard`, for `wg show` and the peer names, and `probe`. That one is an Alpine container that only sleeps, with no network, as `nobody`, with MiniGate's host files mounted read-only: MinisButler reads them in it through `docker exec`. Running commands through Docker comes close to root on the Pi, hence the IP restriction.

### The one exception: Pingvin Share

Pingvin Share is a file-sharing app on MiniLab, and its point is to send files to people who don't have the VPN. So it's published through a Cloudflare quick tunnel: `cloudflared` opens an outbound connection to Cloudflare, which serves Pingvin on a random `trycloudflare.com` URL. No port is opened, and the URL changes every time the tunnel restarts. Pingvin reads it from cloudflared's metrics port, and restarts itself within a minute when it changes.

The tunnel only reaches Pingvin's public port, 3001, which lets visitors open and download shares, nothing else. Signing up, signing in, uploading and the admin pages only work over the VPN.

## Services

| Category | File | Runs | Services |
|---|---|---|---|
| Network | [compose/network.yml](compose/network.yml) | always | WireGuard, Pi-hole, SWAG, DuckDNS (dynamic DNS), cloudflared |
| Utils | [compose/utils.yml](compose/utils.yml) | always | socket proxy and probe for MinisButler, backup, monthly reboot |

[docker-compose.yml](docker-compose.yml) defines the network and includes both files. As in MiniLab, each service's environment and Docker labels live in [compose/environments/](compose/environments/) and [compose/definition-labels/](compose/definition-labels/), loaded with `env_file` and `label_file` (Docker Compose 2.32 or later).

## Automation

- **Ordered startup.** [scripts/setup-boot.sh](scripts/setup-boot.sh) installs a `minigate.service` systemd unit. On boot it runs `docker compose up -d`, which respects `depends_on` and healthchecks. Without it, Docker would restart containers in random order, and SWAG could start before WireGuard, whose network namespace it shares, and stay broken.
- **Updates on every boot.** Once the stack is up, [scripts/boot-update.sh](scripts/boot-update.sh) pulls every image, rebuilds the local ones and recreates the containers. Images track `:latest` on purpose.
- **Nightly backups at 4:00.** The [backup](services/backup/backup.sh) container archives the WireGuard, Pi-hole, SWAG and DuckDNS configs. It skips archives identical to the previous one and keeps the last 5. Backups go to `/mnt/ssd/backups`.
- **Monthly reboot.** On the 1st at 4:00, the [reboot](services/reboot/reboot.sh) container waits for that night's backup, gives MinisButler 10 min to announce it, then reboots the Pi through the host's D-Bus. The boot then applies updates.

## Getting started

### Requirements

- A Raspberry Pi 4 B, a USB SSD for data, and an SD card for the OS.
- A 64-bit Linux distribution with systemd. `setup-rpi.sh` assumes a Debian-based one (apt, UFW), like Ubuntu Server or Raspberry Pi OS Lite.
- A public IPv4 address and a router that can forward a UDP port.
- A [DuckDNS](https://www.duckdns.org) subdomain.
- MiniLab, or whatever hosts the services, with a fixed LAN IP. MiniGate needs one too.

### Install

Run these on the Pi, from the repo:

1. `sudo ./scripts/setup-rpi.sh`: system updates, Docker, UFW, fail2ban, unattended upgrades.
2. `sudo ./scripts/setup-ssd.sh`: formats the SSD, mounts it on `/mnt/ssd` and creates the folders. **It wipes the disk**: check `DEVICE` at the top of the script first.
3. `cp .env.example .env` and fill it in.
4. `sudo ./scripts/setup-boot.sh`: installs `minigate.service` and starts the stack.

Then, outside the repo:

- Forward `51820/udp` on the router to the Pi.
- Make WireGuard's `PostUp` and `PostDown` call `sh /minigate/firewall.sh up %i` and `sh /minigate/firewall.sh down %i`, in both `/mnt/ssd/wireguard/config/templates/server.conf` (used whenever the image regenerates the config, for example when `WG_PEERS` changes) and `/mnt/ssd/wireguard/config/wg_confs/wg0.conf` (used at each start). Then run `docker exec wireguard sh /minigate/firewall.sh up wg0`: restarting `wireguard` would cut off SWAG, which shares its network. Until these rules are in place, `wireguard` stays unhealthy.
- Create `/mnt/ssd/swag/config/nginx/admin-peers.conf` with one `allow <admin peer IP>;` line per admin peer.
- Add Pi-hole local DNS records: your app domains to `10.13.13.1`, `mini.lab` to MiniLab's LAN IP, `mini.craft` to `10.13.13.20`.
- Hand out peer configs: WireGuard generates them in `/mnt/ssd/wireguard/config/peer_<name>/`, QR code included.
- On MiniLab, set `MINIGATE_IP` to MiniGate's LAN IP. Its README lists the rest of its side.

### Adapting it

Values that are specific to my setup and worth checking:

- Time zone `Europe/Paris` in every service.
- Fixed container IPs in `172.20.0.0/24`. Peers use `172.20.0.3` as their DNS, and `firewall.sh` relies on the others.
- MiniLab's ports, in `firewall.sh` and the SWAG confs in [services/swag/](services/swag/): they must match what MiniLab publishes.
- MiniCraft's tunnel IP and ports in `firewall.sh`.
- `/dev/sda` in `setup-ssd.sh`, uid/gid `1000`, and `MINIGATE_USER` in `setup-rpi.sh` (default `minigate`).
- A new web app needs a SWAG proxy conf in [services/swag/](services/swag/), mounted in the compose file, and a Pi-hole record.

The rule I follow: logic lives in the repo, personal values live in `.env` or on the SSD.

## Known limitations

- **Backups live on the same SSD as the configs.** They protect against mistakes and bad updates, not against a dead disk. There's no off-machine copy yet.
- **After a power cut,** Docker restarts the containers that were running in random order, before `minigate.service` can start things properly. The `up -d` that follows repairs what failed.

## Roadmap

- MiniGate and MiniLab back up on each other, so that a dead disk loses nothing.

## Questions

Open a [GitHub issue](https://github.com/TitaniumTygerr/minigate/issues), whether it's about a design choice or adapting the setup to your own hardware.
