FROM python:3.11-slim

RUN apt-get update && apt-get install -y git ffmpeg libopus0 && rm -rf /var/lib/apt/lists/*

ENV HOST_GIT="github.com"
ENV REPO_PATH="xinnan-tech/xiaozhi-esp32-server.git"

WORKDIR /app
RUN git clone "https://${HOST_GIT}/${REPO_PATH}" .

WORKDIR /app/main/xiaozhi-server

# Instala solo lo ligero + onnxruntime para no agotar los 512 MB de RAM
RUN grep -viE "torch|funasr|sherpa|silero|modelscope|ollama|pgvector|webrtcvad|pyaudio" requirements.txt > req_light.txt && \
    pip install --no-cache-dir -r req_light.txt && \
    pip install --no-cache-dir onnxruntime && \
    pip install --no-cache-dir --no-deps silero-vad

# Crea un módulo ligero para que silero-vad use onnxruntime sin exigir torch
RUN python -c "import site, os; p = os.path.join(site.getsitepackages()[0], 'torch.py'); open(p, 'w').write('class hub:\n @staticmethod\n def load(*a, **k): raise ImportError\n')"

RUN cat << 'EOF' > patch_config.py
import os, yaml

with open("config.yaml", "r", encoding="utf-8") as f:
    cfg = yaml.safe_load(f)

cfg["server"]["ip"] = "0.0.0.0"
cfg["server"]["port"] = 8000

groq_url = os.environ.get("GROQ_BASE_URL", "")
groq_key = os.environ.get("GROQ_API_KEY", "")

# Configurar ASR con Groq Whisper
cfg.setdefault("ASR", {})["GroqASR"] = {
    "type": "openai",
    "model_name": "whisper-large-v3-turbo",
    "api_key": groq_key,
    "base_url": groq_url,
    "url": groq_url
}
cfg["selected_module"]["ASR"] = "GroqASR"

# Configurar LLM con Groq Llama 3.3
cfg.setdefault("LLM", {})["GroqLLM"] = {
    "type": "openai",
    "model_name": "llama-3.3-70b-versatile",
    "api_key": groq_key,
    "base_url": groq_url,
    "url": groq_url
}
cfg["selected_module"]["LLM"] = "GroqLLM"

# Configurar voz tipo caricatura con EdgeTTS
cfg.setdefault("TTS", {})["EdgeTTS"] = {
    "type": "edge",
    "voice": "es-MX-DaliaNeural",
    "pitch": "+25Hz",
    "rate": "+15%",
    "output_dir": "tmp/"
}
cfg["selected_module"]["TTS"] = "EdgeTTS"

# Usar SileroVAD en modo ONNX (ligero)
if "SileroVAD" in cfg.get("VAD", {}):
    cfg["VAD"]["SileroVAD"]["use_onnx"] = True
cfg["selected_module"]["VAD"] = "SileroVAD"
cfg["selected_module"]["Memory"] = "nomem"
cfg["selected_module"]["Intent"] = "nointent"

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
