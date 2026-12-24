import os, json, asyncio, tempfile, subprocess
from aiohttp import web
import edge_tts
from openai import AsyncOpenAI

GROQ_KEY = os.environ.get("GROQ_API_KEY", "")
GROQ_URL = os.environ.get("GROQ_BASE_URL", "https://groq.com")
PORT = int(os.environ.get("PORT", 8000))

client = AsyncOpenAI(api_key=GROQ_KEY, base_url=GROQ_URL)

PROMPT = (
    "Eres Tilin, un personaje animado super entusiasta, jugueton y amigable que ensena ingles. "
    "Responde siempre en maximo 2 oraciones cortas con mucha energia y sin emojis. "
    "Si el usuario pregunta como decir algo en ingles, dale la frase en ingles y explicala rapido."
)

# 1. Ruta OTA que consulta el ESP32-S3 al encender
async def handle_ota(request):
    host = request.headers.get("Host", "")
    ws_url = f"wss://{host}/xiaozhi/v1/"
    return web.json_response({
        "websocket": {
            "url": ws_url,
            "token": "tilin-token"
        },
        "server_time": {"timestamp": 1735000000000, "timezone_offset": -300}
    })

# 2. Genera audio de caricatura (EdgeTTS) y lo convierte a frames Opus para XiaoZhi
async def generar_audio_opus(texto):
    with tempfile.NamedTemporaryFile(suffix=".mp3", delete=False) as f_mp3:
        mp3_path = f_mp3.name
    ogg_path = mp3_path.replace(".mp3", ".ogg")

    communicate = edge_tts.Communicate(texto, "es-MX-DaliaNeural", pitch="+25Hz", rate="+15%")
    await communicate.save(mp3_path)

    # Convierte MP3 a Ogg/Opus 16kHz mono (formato nativo de XiaoZhi)
    subprocess.run([
        "ffmpeg", "-y", "-i", mp3_path, "-ar", "16000", "-ac", "1",
        "-c:a", "libopus", "-b:a", "16k", "-frame_duration", "60", ogg_path
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    with open(ogg_path, "rb") as f:
        data = f.read()

    os.remove(mp3_path)
    if os.path.exists(ogg_path):
        os.remove(ogg_path)
    return data

# 3. Extrae paquetes Opus crudos de un contenedor Ogg para enviarlos por WebSocket
def extraer_paquetes_opus(ogg_bytes):
    paquetes = []
    idx = 0
    pkt_num = 0
    while idx < len(ogg_bytes) - 27:
        if ogg_bytes[idx:idx+4] != b"OggS":
            idx += 1
            continue
        num_segs = ogg_bytes[idx + 26]
        seg_table = ogg_bytes[idx + 27 : idx + 27 + num_segs]
        data_start = idx + 27 + num_segs
        cur = data_start
        pkt_buf = bytearray()
        for seg_len in seg_table:
            pkt_buf.extend(ogg_bytes[cur : cur + seg_len])
            cur += seg_len
            if seg_len < 255:
                if pkt_num >= 2 and len(pkt_buf) > 0:  # Salta cabeceras OpusHead y OpusTags
                    paquetes.append(bytes(pkt_buf))
                pkt_num += 1
                pkt_buf = bytearray()
        idx = cur
    return paquetes

# 4. WebSocket principal de audio con el ESP32-S3
async def handle_ws(request):
    ws = web.WebSocketResponse()
    await ws.prepare(request)

    audio_chunks = []
    historial = [{"role": "system", "content": PROMPT}]

    async for msg in ws:
        if msg.type == web.WSMsgType.TEXT:
            data = json.loads(msg.data)
            tipo = data.get("type")

            if tipo == "hello":
                await ws.send_json({
                    "type": "hello",
                    "transport": "websocket",
                    "audio_params": {"format": "opus", "sample_rate": 16000, "channels": 1, "frame_duration": 60}
                })
            elif tipo == "listen" and data.get("state") == "stop":
                if audio_chunks:
                    # Guardar frames recibidos y convertirlos a WAV para Groq Whisper
                    await procesar_turno(ws, audio_chunks, historial)
                    audio_chunks.clear()

        elif msg.type == web.WSMsgType.BINARY:
            audio_chunks.append(msg.data)

    return ws

async def procesar_turno(ws, opus_frames, historial):
    # Empaquetar frames Opus en WAV mediante ffmpeg
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f_wav:
        wav_path = f_wav.name

    # Reconstruir stream Ogg/Opus simple o decodificar vía raw opus
    ogg_temp = wav_path.replace(".wav", ".ogg")
    construir_ogg(opus_frames, ogg_temp)
    subprocess.run(["ffmpeg", "-y", "-i", ogg_temp, "-ar", "16000", "-ac", "1", wav_path],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    try:
        with open(wav_path, "rb") as audio_file:
            trans = await client.audio.transcriptions.create(
                model="whisper-large-v3-turbo", file=audio_file
            )
        texto_usuario = trans.text.strip()
        if len(texto_usuario) < 2:
            return

        # Mostrar lo que dijo el usuario en la pantalla OLED del ESP32
        await ws.send_json({"type": "stt", "text": texto_usuario})

        historial.append({"role": "user", "content": texto_usuario})
        if len(historial) > 7:
            historial = [historial[0]] + historial[-6:]

        resp = await client.chat.completions.create(
            model="llama-3.3-70b-versatile", messages=historial, max_tokens=85
        )
        respuesta_ia = resp.choices[0].message.content.strip()
        historial.append({"role": "assistant", "content": respuesta_ia})

        # Enviar subtítulo y audio de caricatura al ESP32
        await ws.send_json({"type": "tts", "state": "start"})
        await ws.send_json({"type": "tts", "state": "sentence_start", "text": respuesta_ia})

        ogg_bytes = await generar_audio_opus(respuesta_ia)
        paquetes = extraer_paquetes_opus(ogg_bytes)
        for pkt in paquetes:
            await ws.send_bytes(pkt)
            await asyncio.sleep(0.055)

        await ws.send_json({"type": "tts", "state": "stop"})
    except Exception as e:
        print("Error en turno:", e)
    finally:
        for p in (wav_path, ogg_temp):
            if os.path.exists(p):
                os.remove(p)

def construir_ogg(frames, out_path):
    # Crea un archivo Ogg Opus válido a partir de los paquetes del ESP32
    import struct, zlib
    def crc_ogg(data):
        crc = 0
        for b in data:
            crc ^= b << 24
            for _ in range(8):
                crc = ((crc << 1) ^ 0x04C11DB7) if (crc & 0x80000000) else (crc << 1)
                crc &= 0xFFFFFFFF
        return crc

    def make_page(granule, seq, header_type, packets):
        seg_table = bytearray()
        body = bytearray()
        for p in packets:
            rem = len(p)
            while rem >= 255:
                seg_table.append(255)
                rem -= 255
            seg_table.append(rem)
            body.extend(p)
        hdr = struct.pack("<4sBBqIIIB", b"OggS", 0, header_type, granule, 1, seq, 0, len(seg_table)) + seg_table
        full = bytearray(hdr + body)
        struct.pack_into("<I", full, 22, crc_ogg(full))
        return bytes(full)

    opus_head = struct.pack("<8sBBHIhB", b"OpusHead", 1, 1, 312, 16000, 0, 0)
    opus_tags = b"OpusTags" + struct.pack("<I", 5) + b"Tilin" + struct.pack("<I", 0)
    with open(out_path, "wb") as f:
        f.write(make_page(0, 0, 2, [opus_head]))
        f.write(make_page(0, 1, 0, [opus_tags]))
        gran = 0
        for i, fr in enumerate(frames):
            gran += 960
            f.write(make_page(gran, i + 2, 4 if i == len(frames) - 1 else 0, [fr]))

app = web.Application()
app.router.add_get("/xiaozhi/ota/", handle_ota)
app.router.add_post("/xiaozhi/ota/", handle_ota)
app.router.add_get("/xiaozhi/v1/", handle_ws)

if __name__ == "__main__":
    web.run_app(app, host="0.0.0.0", port=PORT)
