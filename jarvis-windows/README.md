# JARVIS Dual

Actualiza primero el servidor. Gemini es la opción inicial. OpenAI usa gpt-realtime-2.1-mini y se factura por uso aparte de ChatGPT Plus. Auto inicia Gemini y puede transferir el contexto a OpenAI ante errores no recuperables. El límite de búsquedas no cubre voz ni imágenes. No hay tope monetario configurado. Usa el selector antes de llamar o en la llamada para reiniciar con otro motor. Las frases de cambio dependen de la transcripción y se habilitan por separado con la app visible. Evita conversaciones sensibles y desactiva los cambios por voz si hay otras personas cerca.
ConfigurarOpenAI.cmd guarda la clave para voz y búsquedas. Si ya está guardada puedes usarla.

# JARVIS Enlaces para Windows 11

Extrae todo el paquete antes de usarlo. Necesitas Python 3.12 y el servidor privado de JARVIS.
Detén la versión anterior con Ctrl+C. Usa el mismo usuario de Windows.
Abre ConfigurarOpenAI.cmd para guardar tu propia clave de API de OpenAI, cifrada con DPAPI.
La API se factura por separado. Para desactivar, vuelve a abrirlo y escribe BORRAR.
Iniciar.cmd recupera las credenciales anteriores de LiveKit y Gemini. No ejecutes dos servidores.
Mantén Tailscale Serve privado en el puerto local 8788. No abras este puerto a internet.
VerCodigo.cmd permite consultar tu código privado si la app lo pide.

En el iPhone abre Enlaces para buscar sin cámara. Activa las búsquedas por voz antes de empezar
una llamada si deseas que el asistente pueda solicitar búsquedas. Otras voces podrían activarlas.
La consulta se envía a OpenAI. Las búsquedas por voz y sus resúmenes también pasan por Gemini
y LiveKit. Evita incluir datos sensibles. Las fuentes se guardan localmente en el iPhone.
La app puede eliminar entradas antiguas sin favorito a partir de 100 entradas.
Comprueba el dominio de cada enlace externo antes de abrirlo.
Nunca compartas claves ni códigos privados.

Límite local compartido de 10 intentos por 24 horas, separados por 5 segundos.
Cada intento puede generar hasta dos llamadas de búsqueda más tokens. No es un tope de gasto.
Si se interrumpe la llamada antes de recibir los enlaces, no se recuperan automáticamente.
