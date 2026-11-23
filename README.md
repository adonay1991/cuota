# Cuota

Muestra en la barra de menús de macOS el uso del plan de Claude y lo que costaría a
precio de API. Es la versión para Mac del módulo de waybar `claude-usage.py` de
linux-dev y sustituye a CodexBar.

```
◔ 68%               ← semana (naranja ≥ 80 %, rojo ≥ 95 % o si la API lo marca)
```

El menú muestra:

- **Una tarjeta por límite** (semana y semana por modelo): barra de uso con una
  marca donde estaría el consumo a ritmo constante, reserva o exceso frente a
  ese ritmo, previsión («llega al reinicio» o «se agotaría el sáb 14:00») y tiempo hasta
  el reinicio. Debajo, los créditos extra. Claude ya no tiene ventana de 5 h: si la API
  manda un límite `session`, se descarta.
- **Coste a precio de API** de hoy, de la semana del plan y de 30 días, con un gráfico
  diario, desglosado en submenús **por proyecto**, **por modelo**, **por tipo de token**
  (entrada, salida, escritura y lectura de caché), **por agente** (principal y cada tipo de
  subagente), **por skill** y **por sesión**. Es una estimación hecha con los logs locales
  de Claude Code; el plan no se cobra así.
- **Estado de Claude** (status.claude.com) con sus incidencias abiertas.
- **Avisos** al cruzar el 80 % y el 95 % de la semana y de la semana de cada modelo (Fable),
  una vez por ventana (se desactivan desde el menú).

## Por qué no se desconecta

CodexBar lee el token de Claude Code con Security.framework. La entrada
`Claude Code-credentials` del llavero solo autoriza a `/usr/bin/security`
(partición `apple-tool:`), así que CodexBar necesita un permiso propio, y Claude Code lo
revoca cada vez que rota el token. Por eso CodexBar «se desconecta» cada pocas horas.

Cuota lee la entrada a través de `/usr/bin/security`, la herramienta que la ACL ya
autoriza, así que no hay avisos ni permisos que caduquen. **Nunca renueva el token**: si
lo hiciera rotaría el refresh token y cerraría la sesión de Claude Code. Si el token ha
caducado, Cuota espera a que Claude Code lo renueve y mientras tanto muestra el último
dato con un ⚠︎.

## Fuentes

| Dato | Fuente | Frecuencia |
|---|---|---|
| Límites y créditos | `GET api.anthropic.com/api/oauth/usage` (`anthropic-beta: oauth-2025-04-20`), **no documentado** | 5 min; backoff hasta 30 min tras un 429 |
| Coste y tokens | `~/.claude/projects/**/*.jsonl`, lectura incremental | con cada consulta |
| Euros | tipo de referencia diario del BCE | cada 12 h; sin él, el coste sale en dólares |
| Estado | `status.claude.com/api/v2/summary.json` | con cada consulta |
| Correo y plan | `~/.claude.json` y las credenciales | con cada consulta |

Además se consulta 15 s después de despertar el Mac y al abrir el menú si el dato tiene
más de un minuto.

**Coste.** Cada mensaje del asistente se cuenta una vez (Claude Code escribe una línea
por bloque, todas con el mismo uso; se deduplica por `message.id` + `requestId`) con la
tarifa de su modelo: entrada, salida, escritura en caché a ×1,25 (5 min) o ×2 (1 h) y
lectura de caché según el modelo; el modo rápido cuesta el doble y Haiku 5.5, cinco veces
más si el prompt pasa de 100 000 tokens. Las tarifas están en
`Sources/CuotaCore/Tarifas.swift`; un modelo sin tarifa cuenta en tokens, no en coste, y
el menú lo indica. Cada sesión cuenta para el proyecto donde arrancó, y los worktrees
(`orvian-wt/…`) para su repo. El agente, la skill y la sesión salen de los campos
`attributionAgent`, `attributionSkill` y `sessionId` de cada línea; lo que no lleva skill
va a «Sin skill». Los desgloses por tipo de token, agente y skill, y el tramo de Haiku,
vienen de mirar [session-lens](https://github.com/neokn/session-lens) (MIT), sin copiar
código.

**Estado en disco** (`~/Library/Caches/cuota/`): `ultimo.json` es la última respuesta de
la API (sirve para pintar nada más arrancar, y la puede leer un statusline);
`registro-v3.plist` guarda hasta dónde se leyó cada log, los mensajes de los últimos
35 días y los títulos de las sesiones.

## Uso

```sh
scripts/test.sh                                   # tests (swift-testing)
scripts/install.sh                                # compila, instala ~/Applications/Cuota.app y la arranca al iniciar sesión
scripts/install.sh --remove                       # la desinstala
~/Applications/Cuota.app/Contents/MacOS/Cuota --resumen   # coste por terminal, para depurar
```

`scripts/test.sh` existe porque, con solo las Command Line Tools, SwiftPM no siempre
carga el plugin de macros de swift-testing; el script le pasa la ruta.

## Estructura

- `Sources/CuotaCore`: lógica pura, cubierta por los tests (modelo de la respuesta,
  credenciales, cliente, tarifas, registro de logs, resumen, formato y proyección,
  divisa, estado y avisos).
- `Sources/Cuota`: la app AppKit (`NSStatusItem`, sin icono en el Dock), con las
  tarjetas y el gráfico en SwiftUI y Swift Charts dentro del menú nativo.
