# PodLocal — Self-Hosted Open-Source Local Podwise (Cross-Platform CPU/CUDA)
FROM python:3.12-slim

LABEL org.opencontainers.image.source="https://github.com/JinghaoZhao/podlocal" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.description="Open-source local-first Podwise alternative — Web Reader, faster-whisper, RSS auto-watch & Ask Episode Q&A"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PODLOCAL_EPISODES_DIR=/data/episodes

RUN apt-get update && apt-get install -y --no-install-recommends \
        ffmpeg \
        libsndfile1 \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

RUN useradd --create-home --uid 1000 --shell /bin/sh podlocal \
    && mkdir -p /app /data/episodes \
    && chown -R podlocal:podlocal /app /data

WORKDIR /app

COPY pyproject.toml README.md LICENSE SKILL.md server.json ./
COPY src ./src
COPY prompts ./prompts
COPY config ./config

RUN pip install --no-cache-dir ".[whisper]" \
    && chown -R podlocal:podlocal /app /data

USER podlocal
WORKDIR /data

EXPOSE 8765

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import os,urllib.request; r=urllib.request.Request('http://127.0.0.1:8765/api/health'); v=os.environ.get('PODLOCAL_API_TOKEN','').strip(); v and r.add_header('Authorization','Bearer '+v); urllib.request.urlopen(r, timeout=3)" || exit 1

CMD ["podlocal", "ui", "--host", "0.0.0.0", "--port", "8765", "--episodes-dir", "/data/episodes", "--no-open"]
