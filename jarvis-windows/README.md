# Jarvis en Windows 11

Prueba personal de audio y vídeo del cliente VisionClaw con Gemini Live. El agente se ejecuta en Windows. No hay que desplegar otro agente en LiveKit. Usa un proyecto propio sin otros agentes. La voz y las imágenes pasan por LiveKit y Google. Pueden aplicar tarifas según tu plan.

1. Instala Python 3.12 con el lanzador py. Descomprime el ZIP de la rama y abre Iniciar.cmd en esta carpeta. Crea un entorno local e instala dependencias desde PyPI.
2. En LiveKit Cloud busca la URL del proyecto (wss://...), la API Key y el API Secret. Introduce esos tres datos en ese orden en la ventana local y luego la clave de Google AI Studio. La terminal oculta las claves. No las envíes por chat ni las guardes en el repositorio.
3. Espera a que se registre el agente. El código temporal que aparece es privado y cambia en cada inicio. Comprueba http://127.0.0.1:8788/health desde Windows. Solo indica que el servidor HTTP está activo.
4. Antes de conectar el iPhone necesitas una ruta HTTPS privada al puerto local 8788, por ejemplo Tailscale Serve en una red personal con Windows y el iPhone autorizados. Evita publicar el puerto en internet. La dirección 127.0.0.1 del iPhone apunta al propio teléfono.
5. En VisionClaw, abre Have an access code or your own gateway? y Using your own gateway? e indica la URL HTTPS privada y el código temporal. Selecciona Gemini. Prueba primero con la cámara del iPhone y después con Glasses. Verifica los permisos de Meta AI, la imagen de un objeto sin datos personales y el audio Bluetooth. Detén la sesión y pulsa Ctrl+C en el PC al terminar.

El modelo se puede elegir con GEMINI_MODEL antes del arranque. Se requiere un modelo Gemini Live con acceso a audio y vídeo. Las acciones, historial, cuentas de terceros y OpenClaw quedan fuera de esta prueba. El servidor escucha solo en la interfaz local. El registro del agente y la sesión real requieren credenciales válidas y comprobación en los dispositivos.
