"""Store cooperative rooms, membership and committed rule inputs."""

from alembic import op

revision = "0010_coop_rooms"
down_revision = "0009_match_details"


def upgrade():
    op.execute("""
        CREATE TABLE coop_rooms (
            room_id CHAR(36) PRIMARY KEY,
            invite_code VARCHAR(24) COLLATE utf8mb4_bin NOT NULL UNIQUE,
            content_hash CHAR(64) NOT NULL,
            rules_version SMALLINT UNSIGNED NOT NULL,
            journal_seq BIGINT UNSIGNED NOT NULL DEFAULT 0,
            checkpoint_seq BIGINT UNSIGNED NOT NULL DEFAULT 0,
            checkpoint MEDIUMTEXT,
            state VARCHAR(20) NOT NULL DEFAULT 'lobby',
            next_alarm BIGINT UNSIGNED,
            INDEX (next_alarm),
            updated_at DATETIME(6) NOT NULL DEFAULT CURRENT_TIMESTAMP(6)
                ON UPDATE CURRENT_TIMESTAMP(6)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    """)
    op.execute("""
        CREATE TABLE coop_members (
            room_id CHAR(36) NOT NULL,
            user_id CHAR(36) NOT NULL,
            seat_no SMALLINT UNSIGNED NOT NULL,
            PRIMARY KEY (room_id, seat_no), UNIQUE (room_id, user_id),
            INDEX (user_id),
            FOREIGN KEY (room_id) REFERENCES coop_rooms(room_id) ON DELETE CASCADE,
            FOREIGN KEY (user_id) REFERENCES users(user_id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    """)
    op.execute("""
        CREATE TABLE coop_journal (
            room_id CHAR(36) NOT NULL,
            seq BIGINT UNSIGNED NOT NULL,
            operation MEDIUMTEXT NOT NULL,
            receipt MEDIUMTEXT NOT NULL,
            PRIMARY KEY (room_id, seq),
            FOREIGN KEY (room_id) REFERENCES coop_rooms(room_id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    """)
    op.execute("""
        CREATE TABLE coop_invitations (
            user_id CHAR(36) NOT NULL,
            action VARCHAR(8) NOT NULL,
            request_id CHAR(36) NOT NULL,
            room_id CHAR(36) NOT NULL,
            fingerprint VARCHAR(64) NOT NULL,
            PRIMARY KEY (user_id, action, request_id),
            FOREIGN KEY (user_id) REFERENCES users(user_id) ON DELETE CASCADE,
            FOREIGN KEY (room_id) REFERENCES coop_rooms(room_id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    """)


def downgrade():
    for table in ("coop_invitations", "coop_journal", "coop_members", "coop_rooms"):
        op.execute(f"DROP TABLE {table}")
