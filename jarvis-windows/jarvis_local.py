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
    from livekit.plugins import google
    if not ctx.job.room.name.startswith("vc-jarvis-"):
        return
    await ctx.connect()
    person = await ctx.wait_for_participant()
    if person.identity != "jarvis":
        return
    session = AgentSession(llm=google.realtime.RealtimeModel(
        model=os.environ["GEMINI_MODEL"], voice="Puck"))
    await session.start(
        room=ctx.room,
        record=False,
        agent=Agent(instructions=(
            "Eres Jarvis, el asistente de Luis. Habla en español con respuestas breves. "
            "Si no recibes video, dilo. No inventes detalles visuales. "
            "Solo conversas, no tienes acceso a otras aplicaciones.")),
        room_input_options=RoomInputOptions(video_enabled=True))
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
        # Check the Google plugin before registering a worker or prompting for secrets.
        try:
            from livekit.plugins import google
        except ImportError as exc:
            raise SystemExit(f"No se pudo cargar Gemini ({exc.name}). Revisa requirements.txt y ejecuta Iniciar.cmd.")
        path = Path(os.environ["LOCALAPPDATA"]) / "VisionClawJarvis" / "config.dpapi"
        code = configure(path, sys.argv[1] if len(sys.argv) > 1 else "")
        try:
            asyncio.run(serve(code))
        except KeyboardInterrupt:
            pass
