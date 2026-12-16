#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [ "$(id -u)" = 0 ]; then echo 'Ejecuta como usuario normal.'; exit 1; fi
if [ -e /opt/jarvis ] || [ -e /etc/jarvis.cred ] || [ -e /etc/systemd/system/jarvis.service ]; then
  echo 'Ya existe una instalación. No se ha sobrescrito.'; exit 1
fi
sudo apt-get update
sudo apt-get install -y python3-venv
sudo install -d -m 755 /opt/jarvis
sudo install -m 644 jarvis_local.py jarvis_search.py requirements.txt /opt/jarvis/
sudo python3 -m venv /opt/jarvis/venv
sudo /opt/jarvis/venv/bin/python -m pip install -r /opt/jarvis/requirements.txt
python3 configurar.py
sudo install -m 644 jarvis.service /etc/systemd/system/jarvis.service
sudo systemctl daemon-reload
sudo systemctl enable --now jarvis.service
echo 'Revisa el registro con sudo journalctl -u jarvis -n 30'
