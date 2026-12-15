"""Servidor local de prueba para el cliente iOS de VisionClaw. Python 3.12."""
import asyncio
from datetime import timedelta
import getpass
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys

from aiohttp import web

# Each Python process must register LiveKit plugins on its main thread,
# before the Windows worker dispatches jobs to background threads.
try:
    from livekit.plugins import google
except ImportError as exc:
    raise SystemExit(f"No se pudo cargar Gemini ({exc.name}). Revisa requirements.txt y ejecuta Iniciar.cmd.")

HOST = "127.0.0.1"
PORT = 8788


def make_app(code, issue):
    @web.middleware
    async def authorize(request, handler):
        if request.path != "/health":
            expected = ("Bearer " + code).encode()
            if not hmac.compare_digest(request.headers.get("Authorization", "").encode(), expected):
                raise web.HTTPUnauthorized()
        return await handler(request)

    app = web.Application(middlewares=[authorize], client_max_size=4096)

    async def health(request):
        return web.json_response({"ok": True})

    async def apps(request):
        return web.json_response({"apps": []})

    async def me(request):
        return web.json_response({"status": "approved", "userId": "jarvis"})

    async def ticket(request):
        try:
            data = await request.json()
        except (ValueError, TypeError):
            raise web.HTTPBadRequest()
        if not isinstance(data, dict):
            raise web.HTTPBadRequest()
        metadata = {"engine": "gemini"}
        if data.get("source") in ("phone", "glasses"):
            metadata["source"] = data["source"]
        room = "vc-jarvis-" + secrets.token_hex(12)
        return web.json_response(issue(room, metadata))

    app.router.add_get("/health", health)
    app.router.add_get("/apps", apps)
    app.router.add_get("/me", me)
    app.router.add_post("/livekit-token", ticket)
    return app


def issue_ticket(room, metadata):
    from livekit import api
    token = (api.AccessToken().with_identity("jarvis")
             .with_ttl(timedelta(minutes=15))
             .with_metadata(json.dumps(metadata))
             .with_grants(api.VideoGrants(room_join=True, room=room,
                                         can_publish=True, can_subscribe=True)))
    return {"url": os.environ["LIVEKIT_URL"], "room": room, "token": token.to_jwt()}


async def entrypoint(ctx):
    from livekit.agents import Agent, AgentSession, RoomInputOptions
    if not ctx.job.room.name.startswith("vc-jarvis-"):
        return
    def report(message):
        print(f"[JARVIS {ctx.job.room.name[-6:]}] {message}", flush=True)

    report("Solicitud recibida")
    probes = set()

    async def check_signal(track):
        from livekit import rtc
        stream = rtc.AudioStream(track, sample_rate=16000, num_channels=1)
        frames = 0
        audible = 0
        try:
            async with asyncio.timeout(20):
                async for event in stream:
                    frames += 1
                    if max(map(abs, event.frame.data), default=0) > 500:
                        audible += 1
                    if audible >= 5:
                        report("Se detectó señal de audio del iPhone")
                        return
        except TimeoutError:
            pass
        except Exception as exc:
            report("Prueba de audio: " + type(exc).__name__)
            return
        finally:
            await stream.aclose()
        report("Audio muy bajo o silencio" if frames else "Sin muestras de audio")

    @ctx.room.on("disconnected")
    def disconnected(*args):
        for task in list(probes):
            task.cancel()
        report("Sala desconectada")

    @ctx.room.on("track_subscribed")
    def subscribed(track, publication, participant):
        if participant.identity == "jarvis":
            report(f"Pista recibida: {type(track).__name__}")
            from livekit import rtc
            if isinstance(track, rtc.RemoteAudioTrack):
                task = asyncio.create_task(check_signal(track))
                probes.add(task)
                task.add_done_callback(probes.discard)

    await ctx.connect()
    report("Agente conectado, esperando al iPhone")
    try:
        await ctx.wait_for_participant(identity="jarvis")
    except RuntimeError as exc:
        if "room disconnected" not in str(exc).lower():
            raise
        report("Sala cerrada antes de detectar al iPhone")
        return
    report("iPhone conectado, iniciando Gemini Live v1beta")
    session = AgentSession(llm=google.realtime.RealtimeModel(
        model=os.environ["GEMINI_MODEL"], voice="Puck", api_version="v1beta"))
    @session.on("agent_state_changed")
    def agent_state(event):
        report(f"Agente: {event.new_state}")

    @session.on("user_state_changed")
    def user_state(event):
        report(f"Usuario: {event.new_state}")

    @session.on("error")
    def session_error(event):
        error = getattr(event.error, "error", event.error)
        status = getattr(error, "status_code", None)
        report(f"Error de sesión: {type(error).__name__} " + (str(status) if isinstance(status, int) else ""))

    await session.start(
        room=ctx.room,
        record=False,
        agent=Agent(instructions=(
            "Eres Jarvis, el asistente de Luis. Habla en español con respuestas breves. "
            "Si no recibes video, dilo. No inventes detalles visuales. "
            "Solo conversas, no tienes acceso a otras aplicaciones.")),
        room_input_options=RoomInputOptions(video_enabled=True))
    report("Saludo solicitado")
    session.generate_reply(instructions="Saluda a Luis en español y pregunta qué desea probar.")


def credentials():
    if not sys.stdin.isatty():
        raise SystemExit("Usa una terminal interactiva.")
    url = input("Project URL de LiveKit (wss://...livekit.cloud): ").strip().rstrip("/")
    if not re.fullmatch(r"wss://[A-Za-z0-9-]+[.]livekit[.]cloud", url):
        raise SystemExit("Revisa la URL del proyecto. No uses el Project ID.")
    os.environ["LIVEKIT_URL"] = url
    for name in ("LIVEKIT_API_KEY", "LIVEKIT_API_SECRET", "GOOGLE_API_KEY"):
        value = getpass.getpass(name + " (oculto): ").strip()
        if not value or any(c.isspace() for c in value):
            raise SystemExit("Falta un dato o contiene espacios.")
        os.environ[name] = value
    os.environ.setdefault("GEMINI_MODEL", "gemini-3.1-flash-live-preview")


FIELDS = ("LIVEKIT_URL", "LIVEKIT_API_KEY", "LIVEKIT_API_SECRET", "GOOGLE_API_KEY")


def protect(data, decrypt=False):
    """Windows DPAPI, current user only. Never fall back to plaintext."""
    import ctypes as c
    from ctypes import wintypes as w

    class Blob(c.Structure):
        _fields_ = [("size", w.DWORD), ("data", c.c_void_p)]

    dll = c.WinDLL("crypt32", use_last_error=True)
    fn = dll.CryptUnprotectData if decrypt else dll.CryptProtectData
    fn.argtypes = [c.POINTER(Blob), c.c_void_p, c.c_void_p, c.c_void_p,
                   c.c_void_p, w.DWORD, c.POINTER(Blob)]
    fn.restype = w.BOOL
    free = c.WinDLL("kernel32").LocalFree
    free.argtypes = [c.c_void_p]
    free.restype = c.c_void_p
    buf = c.create_string_buffer(data)
    original = Blob(len(data), c.addressof(buf))
    output = Blob()
    if not fn(c.byref(original), None, None, None, None, 1, c.byref(output)):
        raise c.WinError(c.get_last_error())
    try:
        return c.string_at(output.data, output.size)
    finally:
        free(output.data)


def save_config(path, code):
    import tempfile
    values = {key: os.environ[key] for key in FIELDS}
    values["code"] = code
    encrypted = protect(json.dumps(values).encode())
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        f.write(encrypted)
    try:
        tmp.replace(path)
    finally:
        tmp.unlink(missing_ok=True)


def load_config(path):
    values = json.loads(protect(path.read_bytes(), decrypt=True))
    if not re.fullmatch("[0-9a-f]{32}", values["code"]):
        raise ValueError("Invalid access code")
    os.environ.update({k: values[k] for k in FIELDS})
    return values["code"]


def configure(path, action):
    os.environ.setdefault("GEMINI_MODEL", "gemini-3.1-flash-live-preview")
    if path.exists() and action != "cambiar":
        try:
            code = load_config(path)
        except (OSError, KeyError, ValueError):
            raise SystemExit("No se pudo leer la configuración. Usa CambiarClaves.cmd.")
        if action == "mostrar":
            print("Código privado para VisionClaw (no compartir):", code)
            raise SystemExit(0)
        print("Datos recuperados de Windows.")
        return code
    if action == "mostrar":
        raise SystemExit("Abre Iniciar.cmd y guarda la configuración primero.")
    credentials()
    code = secrets.token_hex(16)
    if action == "cambiar" or input("¿Guardar cifrado en tu usuario de Windows? [S/N] ").strip().lower() == "s":
        save_config(path, code)
        print("Guardado. Abre VerCodigo.cmd para consultar el código privado.")
    else:
        print("Código temporal de VisionClaw (privado):", code)
    return code


async def serve(code):
    runner = web.AppRunner(make_app(code, issue_ticket), access_log=None)
    await runner.setup()
    await web.TCPSite(runner, HOST, PORT).start()
    worker = None
    try:
        worker = subprocess.Popen([sys.executable, str(Path(__file__).resolve()), "worker"])
        print("Gateway local http://127.0.0.1:8788. El iPhone requiere una ruta HTTPS privada.")
        print("Espera el registro del agente en LiveKit. Ctrl+C para detener.")
        while worker.poll() is None:
            await asyncio.sleep(1)
        raise SystemExit("El agente se detuvo. Revisa el mensaje anterior.")
    finally:
        if worker and worker.poll() is None:
            worker.terminate()
            worker.wait(timeout=10)
        await runner.cleanup()


if __name__ == "__main__":
    if sys.argv[1:] == ["worker"]:
        from livekit.agents import WorkerOptions, cli
        sys.argv[1:] = ["start"]
        cli.run_app(WorkerOptions(entrypoint_fnc=entrypoint, host=HOST, num_idle_processes=1))
    else:
        path = Path(os.environ["LOCALAPPDATA"]) / "VisionClawJarvis" / "config.dpapi"
        code = configure(path, sys.argv[1] if len(sys.argv) > 1 else "")
        try:
            asyncio.run(serve(code))
        except KeyboardInterrupt:
            pass
