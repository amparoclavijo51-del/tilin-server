FROM python:3.11-slim

RUN apt-get update && apt-get install -y git ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*

ENV REPO_USER=xinnan-tech
ENV REPO_NAME=xiaozhi-esp32-server.git

WORKDIR /app
RUN git clone https://github.com{REPO_USER}/${REPO_NAME} .

WORKDIR /app/main/xiaozhi-server
RUN pip install --no-cache-dir -r requirements.txt

COPY .config.yaml /app/main/xiaozhi-server/.config.yaml

EXPOSE 8000
CMD ["python", "app.py"]
