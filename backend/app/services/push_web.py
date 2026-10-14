"""Notifications Web Push vers les navigateurs abonnés (iPhone, PC), voir DECISIONS.md.

Message chiffré pour le navigateur (RFC 8291, aes128gcm, bibliothèque http-ece) et signé par
la clé VAPID du serveur (RFC 8292). La clé privée est créée au premier démarrage dans
VAPID_FICHIER (hors du dépôt) ; la clé publique est donnée aux navigateurs qui s'abonnent.
"""

import asyncio
import base64
import json
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo

import http_ece
import httpx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature
from sqlalchemy import delete, select

from app.core.logging import journaliser
from app.models import AbonnementPush
from app.services import notifications_mots as nm
from app.services.calendrier import fuseau_valide

DUREE_JETON_S = 12 * 3600
DUREE_VIE_MESSAGE_S = 30 * 60  # notification sans intérêt après le créneau suivant
DELAI_ENVOI_S = 10
VERIFICATION_S = 30
ABONNEMENTS_MAX = 20  # par utilisateur : de quoi couvrir ses appareils


def b64url(octets: bytes) -> str:
    return base64.urlsafe_b64encode(octets).rstrip(b"=").decode()


def depuis_b64url(texte: str) -> bytes:
    return base64.urlsafe_b64decode(texte + "=" * (-len(texte) % 4))


class PushWeb:
    """Clé VAPID du serveur et envoi des messages."""

    def __init__(self, fichier_cle: str | None, contact: str, http: httpx.AsyncClient | None):
        self.contact = contact
        self.http = http
        self.cle = self._charger(Path(fichier_cle)) if fichier_cle else None

    @staticmethod
    def _charger(chemin: Path) -> ec.EllipticCurvePrivateKey:
        if chemin.exists():
            cle = serialization.load_pem_private_key(chemin.read_bytes(), password=None)
            assert isinstance(cle, ec.EllipticCurvePrivateKey)
            return cle
        cle = ec.generate_private_key(ec.SECP256R1())
        chemin.parent.mkdir(parents=True, exist_ok=True)
        chemin.write_bytes(
            cle.private_bytes(
                serialization.Encoding.PEM,
                serialization.PrivateFormat.PKCS8,
                serialization.NoEncryption(),
            )
        )
        journaliser("vapid_cle_creee")
        return cle

    @property
    def configure(self) -> bool:
        return self.cle is not None

    @property
    def cle_publique(self) -> str | None:
        """Clé publique (point non compressé, base64url) : applicationServerKey du navigateur."""
        if self.cle is None:
            return None
        return b64url(
            self.cle.public_key().public_bytes(
                serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
            )
        )

    def jeton(self, endpoint: str) -> str:
        """Jeton JWT ES256 pour l'origine du service de push."""
        assert self.cle is not None
        morceaux = urlsplit(endpoint)
        entete = {"typ": "JWT", "alg": "ES256"}
        charge = {
            "aud": f"{morceaux.scheme}://{morceaux.netloc}",
            "exp": int(time.time()) + DUREE_JETON_S,
            "sub": self.contact,
        }
        signe = ".".join(
            b64url(json.dumps(p, separators=(",", ":")).encode()) for p in (entete, charge)
        )
        r, s = decode_dss_signature(self.cle.sign(signe.encode(), ec.ECDSA(hashes.SHA256())))
        return f"{signe}.{b64url(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"

    @staticmethod
    def chiffrer(abonnement: AbonnementPush, donnees: dict) -> bytes:
        return http_ece.encrypt(
            json.dumps(donnees, ensure_ascii=False).encode(),
            private_key=ec.generate_private_key(ec.SECP256R1()),
            dh=depuis_b64url(abonnement.p256dh),
            auth_secret=depuis_b64url(abonnement.auth),
            version="aes128gcm",
        )

    async def envoyer(self, abonnement: AbonnementPush, donnees: dict) -> bool | None:
        """Vrai si le message est accepté, faux si l'abonnement n'existe plus (à oublier),
        None pour une autre erreur (nouvel essai au prochain créneau)."""
        if self.cle is None or self.http is None:
            return None
        vapid = f"vapid t={self.jeton(abonnement.endpoint)}, k={self.cle_publique}"
        try:
            reponse = await self.http.post(
                abonnement.endpoint,
                content=self.chiffrer(abonnement, donnees),
                headers={
                    "Content-Encoding": "aes128gcm",
                    "Content-Type": "application/octet-stream",
                    "TTL": str(DUREE_VIE_MESSAGE_S),
                    "Urgency": "normal",
                    "Authorization": vapid,
                },
                timeout=DELAI_ENVOI_S,
            )
        except (httpx.HTTPError, ValueError) as exc:
            journaliser("push_echec", "avertissement", erreur=type(exc).__name__)
            return None
        if reponse.status_code in (404, 410):
            return False
        if reponse.status_code >= 400:
            journaliser("push_refuse", "avertissement", statut=reponse.status_code)
            return None
        return True


def enregistrer(session, endpoint: str, p256dh: str, auth: str, fuseau: str) -> None:
    """Ajoute ou met à jour l'abonnement d'un navigateur (le plus ancien part au-delà de 20)."""
    abonnement = session.scalar(select(AbonnementPush).where(AbonnementPush.endpoint == endpoint))
    if abonnement is None:
        abonnement = AbonnementPush(id=uuid.uuid4(), endpoint=endpoint)
        session.add(abonnement)
    abonnement.p256dh, abonnement.auth, abonnement.fuseau = p256dh, auth, fuseau
    session.flush()
    surplus = session.scalars(
        select(AbonnementPush.id)
        .order_by(AbonnementPush.cree_le.desc(), AbonnementPush.id)
        .offset(ABONNEMENTS_MAX)
    ).all()
    if surplus:
        session.execute(delete(AbonnementPush).where(AbonnementPush.id.in_(surplus)))


def retirer(session, endpoint: str) -> None:
    session.execute(delete(AbonnementPush).where(AbonnementPush.endpoint == endpoint))


def message(notification: nm.Notification) -> dict:
    return {"titre": notification.titre, "texte": notification.texte, "mot_id": notification.mot_id}


async def envoyer_a_tous(push: PushWeb, fabrique, abonnements, donnees: dict) -> int:
    """Envoie à chaque abonnement ; oublie ceux que le service de push ne connaît plus."""
    envoyes, expires = 0, []
    for abonnement in abonnements:
        resultat = await push.envoyer(abonnement, donnees)
        if resultat:
            envoyes += 1
        elif resultat is False:
            expires.append(abonnement.endpoint)
    if expires:

        def oublier() -> None:
            with fabrique() as session:
                for endpoint in expires:
                    retirer(session, endpoint)
                session.commit()

        await asyncio.to_thread(oublier)
    return envoyes


def _dues(fabrique, fuseau_defaut: str, maintenant_utc: datetime):
    """Notifications dues maintenant, par fuseau des abonnés : [(notification, abonnés)]."""
    with fabrique() as session:
        abonnements = session.scalars(select(AbonnementPush)).all()
        par_fuseau: dict[str, list[AbonnementPush]] = {}
        for a in abonnements:
            par_fuseau.setdefault(a.fuseau, []).append(a)
        dues = []
        for fuseau, liste in par_fuseau.items():
            zone = fuseau_valide(fuseau, fuseau_defaut)
            local = maintenant_utc.astimezone(zone).replace(tzinfo=None)
            notification = nm.notification_due(session, local)
            if notification is not None:
                dues.append((fuseau, notification, liste))
        session.expunge_all()
        return dues


async def notifier_abonnes(
    push: PushWeb, locataires, deja: set, maintenant_utc: datetime, fuseau_defaut: str
) -> int:
    """Un passage : envoie la notification du créneau en cours à chaque utilisateur abonné,
    une seule fois par créneau (clé base, fuseau, créneau dans [deja])."""
    envoyes = 0
    for locataire in await asyncio.to_thread(locataires.tous):
        dues = await asyncio.to_thread(_dues, locataire.fabrique, fuseau_defaut, maintenant_utc)
        for fuseau, notification, abonnes in dues:
            cle = (locataire.base, fuseau, notification.creneau)
            if cle in deja:
                continue
            deja.add(cle)
            envoyes += await envoyer_a_tous(
                push, locataire.fabrique, abonnes, message(notification)
            )
            journaliser("notification_push", base=locataire.base, appareils=len(abonnes))
    # Créneaux de plus de deux jours : oubliés.
    limite = maintenant_utc.replace(tzinfo=None) - timedelta(days=2)
    for cle in [c for c in deja if c[2] < limite]:
        deja.discard(cle)
    return envoyes


async def boucle(push: PushWeb, locataires, fuseau_defaut: str) -> None:
    """Vérifie toutes les 30 s s'il faut notifier les navigateurs abonnés."""
    if not push.configure:
        return
    deja: set = set()
    while True:
        try:
            await notifier_abonnes(
                push, locataires, deja, datetime.now(ZoneInfo("UTC")), fuseau_defaut
            )
        except Exception as exc:
            journaliser("notification_push_echec", "avertissement", erreur=type(exc).__name__)
        await asyncio.sleep(VERIFICATION_S)
