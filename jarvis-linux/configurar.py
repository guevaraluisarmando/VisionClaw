import sys,os,getpass,secrets,re,json,subprocess
if os.geteuid() or not sys.stdin.isatty():
    raise SystemExit("Ejecuta como usuario normal en tu terminal.")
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


credentials()
key = getpass.getpass("Clave de API de OpenAI opcional, de pago. Enter para omitir: ").strip()
if key and not re.fullmatch("sk-[a-zA-Z0-9_-]{15,}",key):
    raise SystemExit("Clave de OpenAI incorrecta.")
data = {k: os.environ[k] for k in FIELDS}
data.update(code=secrets.token_hex(16),OPENAI_API_KEY=key)
subprocess.run(["sudo","systemd-creds","encrypt","--name=jarvis","--with-key=host","-","/etc/jarvis.cred"],input=json.dumps(data).encode(),check=True)
print("Código privado del iPhone, guárdalo:",data["code"])
