"""Intervalle des notifications au choix (15 min à 24 h) et abonnements Web Push.

Révision : 0006
Précédente : 0005
Créée le : 2026-10-14
"""

from alembic import op

revision = "0006"
down_revision = "0005"
branch_labels = None
depends_on = None


def upgrade() -> None:
    """Intervalle libre ; table des navigateurs abonnés aux notifications."""
    op.execute("ALTER TABLE reglage DROP CONSTRAINT ck_reglage_intervalle_notifications;")
    op.execute(
        "ALTER TABLE reglage ADD CONSTRAINT ck_reglage_intervalle_notifications "
        "CHECK (intervalle_notifications_min = 0 OR intervalle_notifications_min BETWEEN 15 AND 1440);"
    )
    op.execute(
        """
        CREATE TABLE abonnement_push (
            id uuid PRIMARY KEY,
            endpoint text NOT NULL UNIQUE,
            p256dh text NOT NULL,
            auth text NOT NULL,
            fuseau text NOT NULL,
            cree_le timestamptz NOT NULL DEFAULT now()
        );
        """
    )


def downgrade() -> None:
    """Revient aux intervalles fixes (l'intervalle le plus proche au-dessus est gardé)."""
    op.execute("DROP TABLE abonnement_push;")
    op.execute("ALTER TABLE reglage DROP CONSTRAINT ck_reglage_intervalle_notifications;")
    op.execute(
        "UPDATE reglage SET intervalle_notifications_min = CASE "
        "WHEN intervalle_notifications_min = 0 THEN 0 "
        "WHEN intervalle_notifications_min <= 30 THEN 30 "
        "WHEN intervalle_notifications_min <= 60 THEN 60 "
        "WHEN intervalle_notifications_min <= 120 THEN 120 "
        "WHEN intervalle_notifications_min <= 180 THEN 180 "
        "WHEN intervalle_notifications_min <= 240 THEN 240 "
        "ELSE 360 END;"
    )
    op.execute(
        "ALTER TABLE reglage ADD CONSTRAINT ck_reglage_intervalle_notifications "
        "CHECK (intervalle_notifications_min IN (0,30,60,120,180,240,360));"
    )
