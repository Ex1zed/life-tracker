"""Add optional nickname/password accounts and shared request budgets."""
import sqlalchemy as sa
from alembic import op

revision = "a6c309758edf"
down_revision = "bff357cdc1f5"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column("users", sa.Column("session_version", sa.Integer(), server_default="0", nullable=False))
    op.create_table(
        "account_challenges",
        sa.Column("user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("purpose", sa.String(12), primary_key=True),
        sa.Column("code_hash", sa.String(64), nullable=False),
        sa.Column("issued_at", sa.DateTime(), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
    )
    op.create_table(
        "password_accounts",
        sa.Column("user_id", sa.String(36), sa.ForeignKey("users.id", ondelete="CASCADE"), primary_key=True),
        sa.Column("username", sa.String(32), nullable=False, unique=True),
        sa.Column("password_hash", sa.String(255), nullable=False),
        sa.Column("pending_email", sa.String(255), nullable=True),
    )
    op.create_table(
        "auth_password_budget",
        sa.Column("bucket", sa.String(16), primary_key=True),
        sa.Column("window_start", sa.Integer(), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
    )


def downgrade():
    op.drop_table("account_challenges")
    op.drop_column("users", "session_version")
    op.drop_table("auth_password_budget")
    op.drop_table("password_accounts")
