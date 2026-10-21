"""Lance le backend sur deux ports dans un seul processus (tâches de fond lancées une fois).

- 8000 : le PC lui-même (navigateur, scripts, notifications Windows) ;
- PORT_PUBLIC (8001) : Tailscale (`tailscale funnel --bg --https=443 http://127.0.0.1:8001`,
  Internet et tailnet) et le tunnel Cloudflare ; un code d'invitation y est exigé, sauf pour
  un appareil du tailnet (identité Tailscale) : app/core/codes_acces.py.

Usage (depuis backend/) : python -m app.serveur
"""

import socket

import uvicorn

from app.core.config import obtenir_parametres

HOTE = "127.0.0.1"
PORT_PRINCIPAL = 8000


def ouvrir(port: int) -> socket.socket:
    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    sock.bind((HOTE, port))
    sock.set_inheritable(True)
    return sock


def main() -> None:
    port_public = obtenir_parametres().port_public
    sockets = [ouvrir(PORT_PRINCIPAL)]
    if port_public:
        sockets.append(ouvrir(port_public))
    config = uvicorn.Config("app.main:app", host=HOTE, port=PORT_PRINCIPAL)
    uvicorn.Server(config).run(sockets=sockets)


if __name__ == "__main__":
    main()
