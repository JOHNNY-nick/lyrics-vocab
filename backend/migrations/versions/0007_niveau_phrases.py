"""Niveau des phrases d'exercice choisi par l'utilisateur (facile, moyen, difficile).

Révision : 0007
Précédente : 0006
Créée le : 2026-10-20
"""

from alembic import op

revision = "0007"
down_revision = "0006"
branch_labels = None
depends_on = None


def upgrade() -> None:
    """« moyen » par défaut : le niveau des phrases d'origine."""
    op.execute(
        "ALTER TABLE reglage ADD COLUMN niveau_phrases text NOT NULL DEFAULT 'moyen' "
        "CONSTRAINT ck_reglage_niveau_phrases "
        "CHECK (niveau_phrases IN ('facile','moyen','difficile'));"
    )


def downgrade() -> None:
    """Supprime le niveau des phrases."""
    op.execute("ALTER TABLE reglage DROP COLUMN niveau_phrases;")
