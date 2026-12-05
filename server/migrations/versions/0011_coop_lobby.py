"""Add public room listings and optional password verification."""

from alembic import op

revision = "0011_coop_lobby"
down_revision = "0010_coop_rooms"


def upgrade():
    op.execute("""
        ALTER TABLE coop_rooms
        ADD COLUMN is_public BOOLEAN NOT NULL DEFAULT FALSE,
        ADD COLUMN password_hash VARCHAR(255) NULL,
        ADD COLUMN host_seat_no SMALLINT UNSIGNED NOT NULL DEFAULT 1,
        ADD INDEX coop_public_lobby (is_public, state, updated_at, room_id)
    """)


def downgrade():
    op.execute("""
        ALTER TABLE coop_rooms DROP INDEX coop_public_lobby,
        DROP COLUMN is_public, DROP COLUMN password_hash, DROP COLUMN host_seat_no
    """)
