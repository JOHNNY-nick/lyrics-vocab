"""Table abonnement_push : navigateurs abonnés aux notifications (Web Push, voir DECISIONS.md)."""

import uuid
from datetime import datetime

from sqlalchemy import DateTime, Text, text
from sqlalchemy.dialects.postgresql import UUID
from sqlalchemy.orm import Mapped, mapped_column

from app.models.base import Base


class AbonnementPush(Base):
    """Un navigateur (iPhone, PC…) qui reçoit les notifications d'un mot au hasard."""

    __tablename__ = "abonnement_push"

    id: Mapped[uuid.UUID] = mapped_column(UUID(as_uuid=True), primary_key=True)
    # Adresse du service de push du navigateur (Apple, Google, Mozilla) : unique par abonnement.
    endpoint: Mapped[str] = mapped_column(Text, nullable=False, unique=True)
    p256dh: Mapped[str] = mapped_column(Text, nullable=False)
    auth: Mapped[str] = mapped_column(Text, nullable=False)
    # Fuseau de l'appareil : les créneaux suivent son heure locale.
    fuseau: Mapped[str] = mapped_column(Text, nullable=False)
    cree_le: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=text("now()")
    )
