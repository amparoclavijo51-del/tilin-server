FROM python:3.11-slim

RUN apt-get update && apt-get install -y git ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
RUN git clone https://github.com .

WORKDIR /app/main/xiaozhi-server
RUN pip install --no-cache-dir -r requirements.txt

COPY .config.yaml /app/main/xiaozhi-server/.config.yaml

EXPOSE 8000
CMD ["python", "app.py"]
