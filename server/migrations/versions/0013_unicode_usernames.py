"""Allow Unicode login names while preserving existing names and uniqueness."""

from alembic import op

revision = "0013_unicode_usernames"
down_revision = "0012_coop_room_name"
branch_labels = None
depends_on = None


def upgrade():
    op.execute("""
        ALTER TABLE users MODIFY COLUMN username
        VARCHAR(24) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL
    """)
