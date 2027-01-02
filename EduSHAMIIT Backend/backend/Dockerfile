FROM python:3.11-slim

WORKDIR /app

# Only curl is needed for the HEALTHCHECK.
# gcc and libpq-dev are NOT needed — no C-extension DB drivers are used.
# ffmpeg is NOT needed — Flutter records WAV which SpeechRecognition handles natively.
RUN apt-get update && apt-get install -y --no-install-recommends \
    curl \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .
RUN mkdir -p /app/static_public_ui && cp -a /app/assets/public_ui/. /app/static_public_ui/

HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
  CMD curl -f http://localhost:8000/health || exit 1

EXPOSE 8000

# Use gunicorn with uvicorn workers for process management + graceful shutdown
# --max-requests: restart workers after handling N requests to prevent memory leaks
# --max-requests-jitter: adds randomness to prevent thundering herd restarts
CMD ["sh", "-c", "exec gunicorn app.main:app --preload --worker-class uvicorn.workers.UvicornWorker --bind 0.0.0.0:8000 --workers ${API_WORKERS:-2} --max-requests ${API_MAX_REQUESTS:-800} --max-requests-jitter ${API_MAX_REQUESTS_JITTER:-150} --graceful-timeout 30 --timeout ${API_TIMEOUT:-120} --keep-alive 75 --access-logfile -"]