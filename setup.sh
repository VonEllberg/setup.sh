#!/bin/bash

### ============================================================
### CloudKey Gen 2 - Komplett setup
### Installerar: CasaOS, Pi-hole (Docker), Uptime Kuma (Docker)
### + Display-skript som visar Pi-hole statistik på OLED-displayen
###
### KÖR SOM ROOT
### ============================================================

echo "============================================================"
echo " CloudKey Gen 2 - Komplett Setup"
echo " CasaOS + Pi-hole + Uptime Kuma + Display"
echo "============================================================"
echo ""
echo "Detta skript installerar all mjukvara och konfigurerar"
echo "displayen på din CloudKey Gen 2."
echo ""
echo "Type: \"I understand.\""
read check

if [[ $check == "I understand." ]]; then
  echo "Startar installation..."
else
  echo "Avbrutet."
  exit 1
fi

# ============================================================
# STEG 1 - Uppdatera systemet
# ============================================================
echo ""
echo "[1/6] Uppdaterar systemet..."
apt update
apt -y upgrade
apt -y install curl wget python3 python3-pip python3-pil python3-requests jq fonts-dejavu-core

# ============================================================
# STEG 2 - Installera Docker
# ============================================================
echo ""
echo "[2/6] Installerar Docker..."
curl -fsSL https://get.docker.com | bash
systemctl enable docker
systemctl start docker

# ============================================================
# STEG 3 - Installera CasaOS
# ============================================================
echo ""
echo "[3/6] Installerar CasaOS..."
curl -fsSL https://get.casaos.io | bash

# ============================================================
# STEG 4 - Installera Pi-hole via Docker
# ============================================================
echo ""
echo "[4/6] Installerar Pi-hole..."

# Skapa mapp för Pi-hole config
mkdir -p /opt/pihole/etc-pihole
mkdir -p /opt/pihole/etc-dnsmasq.d

# Hämta maskinens IP
HOST_IP=$(hostname -I | awk '{print $1}')

docker run -d \
  --name pihole \
  --restart unless-stopped \
  --network host \
  -e TZ="Europe/Stockholm" \
  -e WEBPASSWORD="pihole" \
  -e FTLCONF_LOCAL_IPV4="$HOST_IP" \
  -e DNSMASQ_LISTENING=all \
  -v /opt/pihole/etc-pihole:/etc/pihole \
  -v /opt/pihole/etc-dnsmasq.d:/etc/dnsmasq.d \
  pihole/pihole:latest

echo ""
echo "Pi-hole installerat!"
echo "  Webbgränssnitt: http://$HOST_IP/admin"
echo "  Lösenord: pihole  (ändra detta efter installation!)"

# ============================================================
# STEG 5 - Installera Uptime Kuma via Docker
# ============================================================
echo ""
echo "[5/6] Installerar Uptime Kuma..."

mkdir -p /opt/uptime-kuma

docker run -d \
  --name uptime-kuma \
  --restart unless-stopped \
  -p 3001:3001 \
  -v /opt/uptime-kuma:/app/data \
  louislam/uptime-kuma:latest

echo ""
echo "Uptime Kuma installerat!"
echo "  Webbgränssnitt: http://$HOST_IP:3001"

# ============================================================
# STEG 6 - Konfigurera displayen
# ============================================================
echo ""
echo "[6/6] Konfigurerar display-skript..."

# Vänta lite så Pi-hole hinner starta
sleep 10

# Skapa display-skriptet
cat > /usr/local/bin/cloudkey-display.py << 'PYEOF'
#!/usr/bin/env python3
"""
CloudKey Gen 2 - Display skript
Visar Pi-hole statistik på den inbyggda 160x60 framebuffer-displayen.
Växlar mellan:
  - Sida 1: Totala queries & blockerade queries
  - Sida 2: Blockerade domäner & blockningsprocent
  - Sida 3: IP-adress & systeminfo
"""

import time
import struct
import os
import requests
import socket
from PIL import Image, ImageDraw, ImageFont

# ---- Konfiguration ----
DISPLAY_DEV   = "/dev/fb0"
DISPLAY_W     = 160
DISPLAY_H     = 60
PIHOLE_URL    = "http://localhost/api/stats/summary"
ROTATE_SECS   = 5   # sekunder per sida
FONT_LARGE    = 14
FONT_SMALL    = 10

# Försök hitta ett bra teckensnitt
FONT_PATHS = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/ttf-dejavu/DejaVuSans.ttf",
]

def get_font(size):
    for path in FONT_PATHS:
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except Exception:
                pass
    return ImageFont.load_default()

def get_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "N/A"

def get_pihole_stats():
    try:
        r = requests.get(PIHOLE_URL, timeout=3)
        data = r.json()
        queries      = data.get("queries", {})
        gravity      = data.get("gravity", {})
        total        = queries.get("total", 0)
        blocked      = queries.get("blocked", 0)
        pct          = queries.get("percent_blocked", 0.0)
        domains      = gravity.get("domains_being_blocked", 0)
        return {
            "total":    total,
            "blocked":  blocked,
            "pct":      pct,
            "domains":  domains,
            "ok":       True,
        }
    except Exception:
        return {"ok": False}

def render_frame(lines):
    """
    Renderar en lista med (text, font_size, y_position) till en RGB-bild
    och skriver den till framebuffern.
    lines = [(text, font_size, y), ...]
    """
    img  = Image.new("RGB", (DISPLAY_W, DISPLAY_H), color=(0, 0, 0))
    draw = ImageDraw.Draw(img)

    for (text, fsize, y) in lines:
        font = get_font(fsize)
        draw.text((2, y), text, font=font, fill=(255, 255, 255))

    # Konvertera till RGB565 (16-bit) för framebuffern
    pixels = list(img.getdata())
    raw = bytearray()
    for (r, g, b) in pixels:
        rgb565 = ((r & 0xF8) << 8) | ((g & 0xFC) << 3) | (b >> 3)
        raw += struct.pack("<H", rgb565)

    try:
        with open(DISPLAY_DEV, "wb") as fb:
            fb.write(raw)
    except PermissionError:
        print(f"Kan inte skriva till {DISPLAY_DEV} - kör som root?")
    except FileNotFoundError:
        print(f"Hittade inte {DISPLAY_DEV} - finns displayen?")

def page_queries(stats):
    total   = f"{stats['total']:,}".replace(",", " ")
    blocked = f"{stats['blocked']:,}".replace(",", " ")
    return [
        ("Pi-hole",          FONT_SMALL,  1),
        ("Queries totalt:",  FONT_SMALL, 16),
        (total,              FONT_LARGE, 27),
        ("Blockerade:",      FONT_SMALL, 46),
    ]

def page_blocked_count(stats):
    blocked = f"{stats['blocked']:,}".replace(",", " ")
    pct     = f"{stats['pct']:.1f}%"
    return [
        ("Blockerade queries:", FONT_SMALL,  1),
        (blocked,               FONT_LARGE, 13),
        ("Blockningsprocent:",  FONT_SMALL, 33),
        (pct,                   FONT_LARGE, 44),
    ]

def page_domains(stats):
    domains = f"{stats['domains']:,}".replace(",", " ")
    return [
        ("Blockerade domäner:", FONT_SMALL,  1),
        (domains,               FONT_LARGE, 13),
    ]

def page_network():
    ip = get_ip()
    return [
        ("CloudKey Gen 2",  FONT_SMALL,  1),
        ("IP-adress:",       FONT_SMALL, 16),
        (ip,                 FONT_SMALL, 28),
        ("Pi-hole aktiv",    FONT_SMALL, 44),
    ]

def page_error():
    return [
        ("Pi-hole",         FONT_SMALL,  1),
        ("Ej tillganglig",  FONT_LARGE, 15),
        ("Kontrollera",     FONT_SMALL, 36),
        ("Docker-containern", FONT_SMALL, 48),
    ]

def main():
    page_index = 0
    last_stats = None
    last_fetch = 0

    print("Startar CloudKey display-loop...")

    while True:
        now = time.time()

        # Hämta ny data var 30:e sekund
        if now - last_fetch > 30 or last_stats is None:
            last_stats = get_pihole_stats()
            last_fetch = now

        stats = last_stats

        if not stats.get("ok"):
            render_frame(page_error())
            time.sleep(ROTATE_SECS)
            continue

        # Välj sida
        if page_index == 0:
            render_frame(page_queries(stats))
        elif page_index == 1:
            render_frame(page_blocked_count(stats))
        elif page_index == 2:
            render_frame(page_domains(stats))
        elif page_index == 3:
            render_frame(page_network())

        page_index = (page_index + 1) % 4
        time.sleep(ROTATE_SECS)

if __name__ == "__main__":
    main()
PYEOF

chmod +x /usr/local/bin/cloudkey-display.py

# Installera Python-beroenden
pip3 install pillow requests --break-system-packages 2>/dev/null || \
pip3 install pillow requests

# Skapa systemd-tjänst för displayen
cat > /etc/systemd/system/cloudkey-display.service << 'SVCEOF'
[Unit]
Description=CloudKey Gen2 Display - Pi-hole statistik
After=network.target docker.service
Wants=docker.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/bin/cloudkey-display.py
Restart=always
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
SVCEOF

systemctl daemon-reload
systemctl enable cloudkey-display
systemctl start cloudkey-display

# ============================================================
# KLAR
# ============================================================
HOST_IP=$(hostname -I | awk '{print $1}')

echo ""
echo "============================================================"
echo " Installation klar!"
echo "============================================================"
echo ""
echo " CasaOS:       http://$HOST_IP"
echo " Pi-hole:      http://$HOST_IP/admin  (lösenord: pihole)"
echo " Uptime Kuma:  http://$HOST_IP:3001"
echo ""
echo " Displayen visar Pi-hole-statistik och växlar var 5:e sekund."
echo ""
echo " VIKTIGT: Byt Pi-hole-lösenordet!"
echo "   docker exec pihole pihole setpassword"
echo ""
echo " Kontrollera display-tjänsten:"
echo "   systemctl status cloudkey-display"
echo ""
echo " Ange routerns DNS till: $HOST_IP"
echo " för att Pi-hole ska blockera annonser."
echo "============================================================"
