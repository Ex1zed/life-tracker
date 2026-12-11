from functools import lru_cache
from pathlib import Path
from typing import Literal, Self

from pydantic import EmailStr, SecretStr, model_validator

from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy import URL

# .env lives in the repo root and is shared with docker-compose.
ENV_FILE = Path(__file__).resolve().parents[2] / ".env"


class Settings(BaseSettings):
    # extra="ignore": .env also has vars the backend doesn't need (root password).
    model_config = SettingsConfigDict(env_file=ENV_FILE, extra="ignore")

    mysql_host: str = "127.0.0.1"
    mysql_port: int = 3306
    mysql_database: str
    mysql_user: str
    mysql_password: str
    # Signs JWT and hashes login codes. Never commit the real value.
    secret_key: str

    auth_dev_print_codes: bool = False
    mail_transport: Literal["smtp", "apps_script"] = "smtp"
    apps_script_url: SecretStr | None = None
    apps_script_key: SecretStr | None = None
    smtp_host: str | None = None
    smtp_port: int | None = None
    smtp_security: Literal["starttls", "ssl"] = "starttls"
    smtp_from: EmailStr | None = None
    smtp_username: str | None = None
    smtp_password: SecretStr | None = None

    @model_validator(mode="after")
    def validate_mail_settings(self) -> Self:
        if self.mail_transport == "apps_script":
            if not self.apps_script_url or not self.apps_script_key or self.auth_dev_print_codes:
                raise ValueError("Apps Script requires URL and key; dev code printing must be disabled")
            return self
        if self.smtp_host and not self.smtp_from:
            raise ValueError("SMTP_FROM is required when SMTP_HOST is set")
        if (self.smtp_username is None) != (self.smtp_password is None):
            raise ValueError("SMTP_USERNAME and SMTP_PASSWORD must be set together")
        return self

    @property
    def database_url(self) -> URL:
        # URL.create escapes special characters in the password for us.
        return URL.create(
            "mysql+pymysql",
            username=self.mysql_user,
            password=self.mysql_password,
            host=self.mysql_host,
            port=self.mysql_port,
            database=self.mysql_database,
        )


@lru_cache
def get_settings() -> Settings:
    """Read settings once and reuse them everywhere."""
    return Settings()