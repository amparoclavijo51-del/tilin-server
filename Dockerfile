FROM python:3.11-slim

RUN apt-get update && apt-get install -y ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir aiohttp edge-tts openai

WORKDIR /app
COPY server.py /app/server.py

CMD ["python", "server.py"]
