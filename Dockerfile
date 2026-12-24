FROM python:3.11-slim

RUN apt-get update && apt-get install -y git ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*

ENV HOST_GIT="github.com"
ENV REPO_PATH="xinnan-tech/xiaozhi-esp32-server.git"

WORKDIR /app
RUN git clone "https://${HOST_GIT}/${REPO_PATH}" .

WORKDIR /app/main/xiaozhi-server
RUN pip install --no-cache-dir -r requirements.txt

COPY .config.yaml /app/main/xiaozhi-server/.config.yaml

EXPOSE 8000
CMD ["python", "app.py"]
