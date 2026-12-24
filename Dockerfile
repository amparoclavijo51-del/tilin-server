FROM python:3.11-slim

RUN apt-get update && apt-get install -y git ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*

ENV HOST_GIT="github.com"
ENV REPO_PATH="xinnan-tech/xiaozhi-esp32-server.git"

WORKDIR /app
RUN git clone "https://${HOST_GIT}/${REPO_PATH}" .

WORKDIR /app/main/xiaozhi-server
RUN pip install --no-cache-dir -r requirements.txt

# Script que toma el config.yaml oficial completo y solo cambia Groq, puerto y voz
RUN cat << 'EOF' > patch_config.py
import os, yaml

with open("config.yaml", "r", encoding="utf-8") as f:
    cfg = yaml.safe_load(f)

cfg["server"]["ip"] = "0.0.0.0"
cfg["server"]["port"] = 8000

cfg["selected_module"]["ASR"] = "OpenAIASR"
cfg["selected_module"]["LLM"] = "OpenAILLM"
cfg["selected_module"]["TTS"] = "EdgeTTS"

groq_url = os.environ.get("GROQ_BASE_URL", "")
groq_key = os.environ.get("GROQ_API_KEY", "")

if "OpenAIASR" in cfg.get("ASR", {}):
    cfg["ASR"]["OpenAIASR"]["model_name"] = "whisper-large-v3-turbo"
    cfg["ASR"]["OpenAIASR"]["api_key"] = groq_key
    cfg["ASR"]["OpenAIASR"]["base_url"] = groq_url
    cfg["ASR"]["OpenAIASR"]["url"] = groq_url

if "OpenAILLM" in cfg.get("LLM", {}):
    cfg["LLM"]["OpenAILLM"]["model_name"] = "llama-3.3-70b-versatile"
    cfg["LLM"]["OpenAILLM"]["api_key"] = groq_key
    cfg["LLM"]["OpenAILLM"]["base_url"] = groq_url
    cfg["LLM"]["OpenAILLM"]["url"] = groq_url

if "EdgeTTS" in cfg.get("TTS", {}):
    cfg["TTS"]["EdgeTTS"]["voice"] = "es-MX-DaliaNeural"
    cfg["TTS"]["EdgeTTS"]["pitch"] = "+25Hz"
    cfg["TTS"]["EdgeTTS"]["rate"] = "+15%"

cfg["prompt"] = (
    "Eres Tilin, un personaje animado super entusiasta, jugueton y amigable que ensena ingles. "
    "Responde siempre en maximo 2 oraciones cortas con mucha energia. "
    "Si el usuario pregunta como decir algo en ingles, dale la frase en ingles y explicala rapido."
)

os.makedirs("data", exist_ok=True)
with open("config.yaml", "w", encoding="utf-8") as f:
    yaml.safe_dump(cfg, f, allow_unicode=True)
with open("data/.config.yaml", "w", encoding="utf-8") as f:
    yaml.safe_dump(cfg, f, allow_unicode=True)
EOF

EXPOSE 8000
CMD ["sh", "-c", "python patch_config.py && python app.py"]
