import os
from pydantic_settings import BaseSettings
from pydantic import Field, AliasChoices, model_validator
from typing import Optional


class Settings(BaseSettings):
    # App
    ENVIRONMENT: str = "development"
    DEBUG: bool = True
    APP_ENV: str = "development"
    APP_SECRET_KEY: str = "eduSHAMIIT-secret-key-2026"

    # Database
    DATABASE_URL: str = os.getenv("DATABASE_URL", "postgresql://postgres:eduSHAMIIT2026_pg@localhost:54322/postgres")
    DIRECT_DATABASE_URL: str = os.getenv("DIRECT_DATABASE_URL", "")
    POSTGRES_HOST: str = os.getenv("POSTGRES_HOST", "localhost")
    POSTGRES_PORT: int = int(os.getenv("POSTGRES_PORT", "54322"))
    POSTGRES_DB: str = os.getenv("POSTGRES_DB", "postgres")
    POSTGRES_USER: str = os.getenv("POSTGRES_USER", "postgres")
    POSTGRES_PASSWORD: str = os.getenv("POSTGRES_PASSWORD", "eduSHAMIIT2026_pg")

    # Supabase
    SUPABASE_URL: str = "http://127.0.0.1:8082"
    SUPABASE_ANON_KEY: str = Field(default="your-supabase-anon-key", validation_alias=AliasChoices("SUPABASE_ANON_KEY", "ANON_KEY"))
    SUPABASE_SERVICE_ROLE_KEY: str = Field(default="your-supabase-service-role-key", validation_alias=AliasChoices("SUPABASE_SERVICE_ROLE_KEY", "SERVICE_ROLE_KEY"))
    SUPABASE_JWT_SECRET: str = Field(default="eduSHAMIIT-jwt-secret-2026", validation_alias=AliasChoices("SUPABASE_JWT_SECRET", "JWT_SECRET"))

    # Redis
    REDIS_URL: str = os.getenv("REDIS_URL", "redis://localhost:6379")
    REDIS_HOST: str = os.getenv("REDIS_HOST", "localhost")
    REDIS_PORT: int = int(os.getenv("REDIS_PORT", "6379"))
    REDIS_PASSWORD: str = os.getenv("REDIS_PASSWORD", "")

    # RabbitMQ
    RABBITMQ_URL: str = "amqp://guest:guest@localhost:5672"
    RABBITMQ_HOST: str = "localhost"
    RABBITMQ_PORT: int = 5672
    RABBITMQ_USER: str = "guest"
    RABBITMQ_PASSWORD: str = "guest"

    # JWT
    JWT_SECRET: str = Field(default="eduSHAMIIT-jwt-secret-2026", validation_alias=AliasChoices("JWT_SECRET", "SUPABASE_JWT_SECRET"))
    JWT_ALGORITHM: str = "HS256"
    JWT_EXPIRATION_MINUTES: int = 10080

    # AI Models
    OPENAI_API_KEY: str = "sk-placeholder-openai-key"
    ANTHROPIC_API_KEY: str = "sk-ant-placeholder-anthropic-key"
    GOOGLE_API_KEY: str = "AIza-placeholder-google-key"

    # Payments
    UPI_MERCHANT_ID: str = "eduSHAMIIT-institute@upi"
    UPI_MERCHANT_NAME: str = "EduSHAMIIT Academy"
    RAZORPAY_KEY_ID: str = Field(default="", validation_alias=AliasChoices("RAZORPAY_KEY_ID"))
    RAZORPAY_SECRET: str = Field(default="", validation_alias=AliasChoices("RAZORPAY_SECRET"))
    RAZORPAY_WEBHOOK_SECRET: str = Field(default="", validation_alias=AliasChoices("RAZORPAY_WEBHOOK_SECRET"))
    WEBHOOK_SECRET: str = Field(default="", validation_alias=AliasChoices("WEBHOOK_SECRET"))
    MASTER_SYNC_SECRET: str = Field(default="", validation_alias=AliasChoices("MASTER_SYNC_SECRET"))

    # WhatsApp
    WHATSAPP_API_KEY: str = "placeholder_whatsapp_key"
    WHATSAPP_NUMBER: str = "917000000000"

    # MQTT / IoT
    MQTT_BROKER_HOST: str = "localhost"
    MQTT_BROKER_PORT: int = 1883

    # TTS
    GOOGLE_TTS_API_KEY: str = "placeholder_tts_key"
    ELEVENLABS_API_KEY: str = "placeholder_elevenlabs_key"

    # TomTom Maps & GIS (Loaded dynamically from .env environment variable)
    TOMTOM_API_KEY: str = Field(
        default="",
        validation_alias=AliasChoices("TOMTOM_API_KEY", "tomtom_api_key")
    )
    TOMTOM_BASE_URL: str = Field(
        default="https://api.tomtom.com/search/2",
        validation_alias=AliasChoices("TOMTOM_BASE_URL", "tomtom_base_url")
    )

    # Email Configuration
    SMTP_HOST: str = "mail.shamiit.com"
    SMTP_PORT: int = 465
    SMTP_ENCRYPTION: str = "SSL_TLS"
    SMTP_USER: str = Field(default="", validation_alias=AliasChoices("SMTP_USER", "EMAIL_FROM"))
    SMTP_PASSWORD: str = Field(default="", validation_alias=AliasChoices("SMTP_PASSWORD", "SMTP_PASS"))
    EMAIL_FROM: str = Field(default="support@shamiit.com", validation_alias=AliasChoices("EMAIL_FROM", "SMTP_USER"))
    SMTP_SENDER_NAME: str = "EduSHAMIIT"
    EMAIL_RETRY_ATTEMPTS: int = 3
    EMAIL_RETRY_DELAY: int = 1  # seconds (will be multiplied exponentially)

    # OTP Configuration
    OTP_LENGTH: int = 6
    OTP_EXPIRATION_MINUTES: int = 15
    OTP_RATE_LIMIT_PER_HOUR: int = 3
    CENTRAL_LOGIN_URL: str = os.getenv("CENTRAL_LOGIN_URL", "https://shamiit.com")

    @model_validator(mode="after")
    def validate_and_autofill_supabase(self) -> 'Settings':
        # Clean quotes and whitespaces from critical fields
        for field in ["SUPABASE_URL", "SUPABASE_ANON_KEY", "SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_JWT_SECRET", "DATABASE_URL"]:
            val = getattr(self, field, None)
            if isinstance(val, str):
                cleaned = val.strip().strip("'\"")
                setattr(self, field, cleaned)

        # If running outside Docker container, resolve internal docker hostnames to host port 54322 or 5432
        if not os.path.exists("/.dockerenv") and self.DATABASE_URL:
            target_port = 5432
            try:
                import socket
                with socket.create_connection(("127.0.0.1", 54322), timeout=0.5):
                    target_port = 54322
            except OSError:
                target_port = 5432
            self.DATABASE_URL = self.DATABASE_URL.replace("@db:5432/", f"@localhost:{target_port}/").replace("@supabase-db:5432/", f"@localhost:{target_port}/")
        if not self.DIRECT_DATABASE_URL and self.DATABASE_URL:
            self.DIRECT_DATABASE_URL = (
                self.DATABASE_URL
                .replace("@edu-pgbouncer:6432/", "@db:5432/")
                .replace("@pgbouncer:6432/", "@db:5432/")
                .replace(":6432/", ":5432/")
            )

        # If SUPABASE_URL is empty or invalid, try to derive it from DATABASE_URL
        if not self.SUPABASE_URL or not self.SUPABASE_URL.startswith(("http://", "https://")):
            import urllib.parse
            try:
                parsed = urllib.parse.urlparse(self.DATABASE_URL)
                hostname = parsed.hostname
                if hostname and hostname.endswith(".supabase.co"):
                    if hostname.startswith("db."):
                        project_id = hostname.split(".")[1]
                    else:
                        project_id = hostname.split(".")[0]
                    self.SUPABASE_URL = f"https://{project_id}.supabase.co"
            except Exception:
                pass

        # Clean trailing slash if present
        if self.SUPABASE_URL:
            self.SUPABASE_URL = self.SUPABASE_URL.rstrip("/")

        # Fail-fast security guardrail: never boot in production with default dev app/JWT/service secrets
        if (self.ENVIRONMENT or "").strip().lower() == "production":
            insecure_defaults = {
                "APP_SECRET_KEY": ("eduSHAMIIT-secret-key-2026", ""),
                "JWT_SECRET": ("eduSHAMIIT-jwt-secret-2026", ""),
                "SUPABASE_JWT_SECRET": ("eduSHAMIIT-jwt-secret-2026", ""),
                "SUPABASE_SERVICE_ROLE_KEY": ("your-supabase-service-role-key", ""),
            }
            bad_fields = [
                name for name, bad_vals in insecure_defaults.items()
                if (getattr(self, name, "") or "").strip() in bad_vals
            ]
            if bad_fields:
                raise RuntimeError(
                    f"Refusing to start in production with insecure default secret(s): {', '.join(bad_fields)}"
                )
            if "eduSHAMIIT2026_pg" in (self.DATABASE_URL or "") or "eduSHAMIIT2026_pg" == (self.POSTGRES_PASSWORD or ""):
                print(
                    "[SECURITY WARN] Production environment is using default Postgres password; "
                    "rotate DB password on the database server and update .env when convenient.",
                    flush=True,
                )

        return self

    class Config:
        env_file = (
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", ".env")),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".env")),
            os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".env")),
            ".env",
            "../.env",
        )
        case_sensitive = True
        extra = "ignore"


settings = Settings()