"""Store optional player-facing names independently of room identity."""

from alembic import op

revision = "0012_coop_room_name"
down_revision = "0011_coop_lobby"


def upgrade():
    op.execute("ALTER TABLE coop_rooms ADD COLUMN room_name VARCHAR(24) NOT NULL DEFAULT ''")


def downgrade():
    op.execute("ALTER TABLE coop_rooms DROP COLUMN room_name")
