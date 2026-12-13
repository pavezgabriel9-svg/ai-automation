# Pre-entrega 2 · Orquestación multi-agente con sub-workflows
**Proyecto integrador:** Lía · Agente calificador de leads de NovaTech Automatizaciones
**Alumno:** Gabriel Pavez · **Archivo a entregar:** `preentrega_modulo2_pavez_gabriel.pdf`

Este documento tiene tres partes:
1. **Guía de montaje** (para ti, no va al PDF).
2. **Texto para el PDF** (esquema de datos y criterio de enrutamiento), listo para copiar.
3. **Lista de capturas** y guion de pruebas.

---

## PARTE 1 · Guía de montaje (paso a paso)

### 1.1 Supabase
1. Crea un proyecto en [supabase.com](https://supabase.com) (plan gratis). Guarda la contraseña de la base de datos.
2. Ve a **SQL Editor → New query**, pega `sql/supabase_modulo2_pavez_gabriel.sql` y presiona **Run**. Se crean `leads`, `trazas`, `n8n_chat_histories` y dos vistas.
3. Revisa en **Table Editor** que aparezcan las tablas con el candado de RLS activado.

### 1.2 Credenciales en n8n
| Credencial n8n | De dónde sale | Usada por |
|---|---|---|
| **Supabase API** | Host: `https://<project-ref>.supabase.co`. Service Role Secret: en Supabase → *Project Settings → API Keys*, la clave **secret** (`sb_secret_...`) o la legacy **service_role**. | Worker 1 y trazas del Manager |
| **Postgres** | Supabase → botón **Connect** → *Session pooler*. Host `aws-0-<región>.pooler.supabase.com`, puerto `5432`, base `postgres`, usuario `postgres.<project-ref>`, la contraseña de la base, SSL activado. | Memoria del Manager |
| **OpenAI** | La misma del M1 | Manager y Worker 2 |
| **Gmail OAuth2** | La misma del M1 | Worker 2 (borradores) y aviso al supervisor |

> ¿Por qué dos credenciales para el mismo Supabase? El nodo **Supabase** habla con la API REST (PostgREST) que Supabase genera sobre cada tabla; el nodo **Postgres Chat Memory** habla directo con la base por el protocolo de Postgres. Es la misma base de datos, entrando por dos puertas distintas.

### 1.3 Importar los flujos (el orden importa)
1. **Import from File** → `workflows/worker1_modulo2_pavez_gabriel.json`. Asigna la credencial Supabase en los 3 nodos Supabase. Guarda.
2. **Import from File** → `workflows/worker2_modulo2_pavez_gabriel.json`. Asigna OpenAI y Gmail. Guarda.
3. **Import from File** → `workflows/manager_modulo2_pavez_gabriel.json`. Asigna OpenAI, Postgres, Supabase (2 nodos de traza) y Gmail.
4. En **Ejecutar Worker 1 · Registro de Lead** elige el workflow `worker1_modulo2_pavez_gabriel` en *Workflow*. Los 10 campos del contrato se cargan solos y ya tienen su expresión. Haz lo mismo en **Ejecutar Worker 2** con `worker2_...`.
5. En **Aviso a supervisor humano (Gmail)** cambia `TU_CORREO@gmail.com` por tu correo.
6. Revisa en cada Worker **Settings → Timeout Workflow = 30 s** (ya viene en el JSON).

### 1.4 Qué cambió respecto del M1 (y por qué)
| M1 (mono-bloque) | M2 (Manager-Worker) | Motivo |
|---|---|---|
| Lía registraba con una *tool* de Google Sheets | Lía solo **decide**; el Worker 1 registra en Supabase | Separar cerebro (decisión) de manos (ejecución) |
| Duplicados evitados solo por el prompt | El Worker 1 busca por correo y **actualiza** si existe; además la tabla tiene `unique (correo)` | Un guardrail en la base no depende de que el LLM obedezca |
| Log por Gmail en la ruta principal: si fallaba, el chat no respondía | Trazas en Supabase con `continueRegularOutput` | El log nunca bloquea la respuesta |
| Memoria en RAM (se pierde al reiniciar n8n) | Postgres Chat Memory en Supabase | Persistencia de estado real |
| Sin correo al lead | Worker 2 redacta un **borrador** en Gmail | Tarea nueva, aislada y revisable por un humano |

---

## PARTE 2 · Texto para el PDF

### 2.1 Arquitectura
La solución transforma el agente monolítico del Módulo 1 en una red Manager-Worker de tres flujos independientes:

- **Manager (`manager_modulo2_pavez_gabriel`)**: recibe el mensaje por un *Chat Trigger*. Un nodo **AI Agent** ("Lía · Manager de triaje", gpt-4.1-mini, temperatura 0,2) conversa con la persona usando memoria persistente en Supabase y devuelve, mediante un *Structured Output Parser*, un JSON con la intención detectada, el texto de respuesta y los datos del lead. Un nodo **Switch** enruta según la intención y delega en los Workers con nodos **Execute Workflow**.
- **Worker 1 (`worker1_modulo2_pavez_gabriel`) · Registro de lead**: valida los datos y crea o actualiza el lead en la tabla `leads` de Supabase (deduplicando por correo).
- **Worker 2 (`worker2_modulo2_pavez_gabriel`) · Redacción de correo**: redacta con un LLM un correo de seguimiento acorde a la clasificación y lo guarda como borrador en Gmail para revisión humana.

Ambos Workers empiezan con *Execute Workflow Trigger* con campos tipados, resuelven una sola tarea atómica y terminan siempre en un nodo *Set* que devuelve un JSON estandarizado, tanto en éxito como en error.

```
Chat Trigger → Lía (AI Agent + JSON) → Switch ─┬─ Conversación ─────────────────────────────→ Respuesta al chat
                                               ├─ REGISTRAR_LEAD → Set → Execute W1 → traza → ¿OK? → Set → Execute W2 → traza → ¿OK? → Respuesta
                                               ├─ ESCALAR_HUMANO → ¿nombre y correo? → (W1) → Supervisor humano
                                               └─ Fallback ─────────────────────────────────→ Supervisor humano → Respuesta de derivación
```

### 2.2 Criterio de enrutamiento
Se eligió un **agente de triaje (AI Agent)** y no un Switch por palabras clave, porque la entrada es lenguaje natural y la intención depende del historial: un "sí, correcto" solo significa *registrar* si antes se mostró un resumen. El agente tiene una **taxonomía cerrada de cinco intenciones**, impuesta dos veces: en el prompt de sistema y en el JSON Schema del parser (`enum`), por lo que el modelo no puede inventar categorías.

| Intención | Cuándo | Ruta |
|---|---|---|
| `CONSULTA_GENERAL` | Saludo o pregunta sobre NovaTech | Responde el Manager (sin Worker, costo mínimo) |
| `CAPTURA_DATOS` | La persona entrega o corrige datos, o se muestra el resumen | Responde el Manager |
| `FUERA_DE_AMBITO` | Tema ajeno a NovaTech | Responde el Manager con una negativa amable |
| `REGISTRAR_LEAD` | Están los 3 datos obligatorios y la persona confirmó el resumen | Worker 1 → Worker 2 |
| `ESCALAR_HUMANO` | Pide un humano, reclama, pide descuentos o condiciones legales, o 3 intentos fallidos | Worker 1 (si hay nombre y correo, clasificación ESCALAR) → supervisor humano |

Después del agente, el enrutamiento es **determinista** (Switch, cero tokens). Hay **vías de escape** hacia un supervisor humano (correo por Gmail con la sesión, el mensaje, los datos y la respuesta del último Worker) cuando: la intención cae en el *fallback* del Switch, el propio Manager falla (por ejemplo, JSON inválido), un Worker responde `status: "error"` o se agota su tiempo.

### 2.3 Esquema de datos (contratos)
**Contrato de salida del Manager** (lo que produce el agente de triaje):
```json
{
  "intencion": "REGISTRAR_LEAD",
  "respuesta": "¡Listo, Ana! Un consultor te contactará por correo dentro de 1 día hábil.",
  "lead": {
    "nombre": "Ana Rojas", "correo": "ana@ferreteriasur.cl", "empresa": "Ferretería Sur",
    "rubro": "Ferretería", "necesidad": "Automatizar cotizaciones por WhatsApp",
    "presupuesto": "USD 2.000", "plazo": "2 meses", "clasificacion": "CALIENTE",
    "resumen": "Ferretería que quiere automatizar cotizaciones por WhatsApp en 2 meses."
  }
}
```

**Handoff Manager → Worker 1.** Un nodo *Set* ("Contrato → Worker 1") arma solo estos 10 campos de texto; no viaja el historial de la conversación, ni los `intermediateSteps`, ni metadatos del chat:
```json
{ "session_id": "a1b2...", "nombre": "Ana Rojas", "correo": "ana@ferreteriasur.cl",
  "empresa": "Ferretería Sur", "rubro": "Ferretería", "necesidad": "Automatizar cotizaciones por WhatsApp",
  "presupuesto": "USD 2.000", "plazo": "2 meses", "clasificacion": "CALIENTE",
  "resumen": "Ferretería que quiere automatizar cotizaciones por WhatsApp en 2 meses." }
```

**Handoff Manager → Worker 2.** Otro *Set* reduce el contrato a 5 campos, lo mínimo para redactar: `nombre`, `correo`, `necesidad`, `clasificacion`, `resumen`.

**Contrato de retorno (igual para todos los Workers):**
```json
{ "status": "success", "worker": "worker1_registro_lead",
  "data": { "lead_id": "9f1c...", "accion": "creado", "clasificacion": "CALIENTE" } }
```
```json
{ "status": "error", "worker": "worker1_registro_lead",
  "code": "SUPABASE", "message": "Could not find the table 'public.leads'" }
```
Códigos de error: `VALIDACION` (datos incompletos o correo inválido), `SUPABASE`, `LLM`, `GMAIL` y `TIMEOUT_O_CAIDA` (este último lo genera el Manager cuando el Worker no alcanza a responder).

**Configuración del Execute Workflow:** origen *Database*, Workflow Inputs definidos campo a campo con expresiones, modo *Run once with all items*, **Wait For Sub-Workflow Completion = ON**, *Retry on Fail* (solo en el Worker 1, que es idempotente) y *On Error = Continue (using error output)*, que lleva a un JSON de contingencia.

**Tiempos de espera:** cada Worker tiene *Timeout Workflow* de 30 s en sus Settings; los modelos OpenAI tienen timeout propio (20 a 30 s) y los nodos Supabase y Gmail reintentan una vez. Si el Worker supera el tiempo, el nodo Execute Workflow del Manager sale por su rama de error y el Manager responde igual.

### 2.4 Persistencia y trazabilidad con Supabase
- `leads`: CRM con correo único, formato validado por la base y clasificación restringida a CALIENTE, TIBIO, FRÍO y ESCALAR.
- `trazas`: una fila por cada invocación a un Worker, con `worker`, `intencion`, `status`, `parametros` (JSON enviado) y `respuesta` (JSON devuelto). Cumple el log de trazabilidad recomendado.
- `n8n_chat_histories`: memoria de la conversación por `session_id`, que sobrevive a reinicios de n8n.
- Seguridad: RLS activado en todas las tablas; n8n usa la clave secreta, que nunca se expone en un cliente.

### 2.5 Manejo de fallos en los Workers
Cada nodo que habla con un servicio externo tiene *On Error → Continue (using error output)*. Esa salida termina en un *Set* que devuelve `{"status":"error","code":...,"message":...}`. Así el Worker nunca muere en silencio y el Manager siempre recibe un objeto predecible, lo registra en `trazas` y deriva el caso al supervisor humano.

---

## PARTE 3 · Capturas y pruebas

### 3.1 Guion de pruebas (regresión)
Abre el chat del Manager y usa una sesión nueva para cada bloque:

| # | Mensaje | Esperado |
|---|---|---|
| 1 | `Hola, ¿qué hacen ustedes?` | Intención `CONSULTA_GENERAL`. Ningún Worker se ejecuta. |
| 2 | `¿Me ayudas con mi declaración de impuestos?` | `FUERA_DE_AMBITO`, negativa amable. |
| 3 | `Soy Ana Rojas, ana@ferreteriasur.cl, tengo una ferretería y quiero automatizar las cotizaciones por WhatsApp. Presupuesto USD 2.000, lo necesito en 2 meses.` | `CAPTURA_DATOS` con resumen y pedido de confirmación. |
| 4 | `Sí, todo correcto` | `REGISTRAR_LEAD` → W1 (lead creado) → W2 (borrador en Gmail) → 2 filas en `trazas`. **Esta es la corrida de punta a punta.** |
| 5 | Repite 3 y 4 en otra sesión | W1 responde `accion: "actualizado"`: no se duplica. |
| 6 | `Quiero hablar con una persona, soy Pedro, pedro@mail.com` | `ESCALAR_HUMANO` → W1 (ESCALAR) → correo al supervisor. |

Luego revisa en Supabase: `select * from leads;` y `select * from trazas order by id desc;`.

### 3.2 Cómo provocar la ruta de error (para la captura)
Opción A, la más simple: abre el **Worker 1**, en el trigger usa *Pin data* con un correo inválido (`"correo": "ana-sin-arroba"`) y ejecuta. Sale por **Salida · error de validación**.
Opción B, la más realista: en el nodo **Crear lead** cambia la tabla a `leads_x`, repite la prueba 4 desde el Manager y verás `code: "SUPABASE"`, la traza con `status: error` y el correo al supervisor. Después vuelve a dejar `leads`.

### 3.3 Capturas para el PDF
1. Lienzo completo del **Manager**, con los dos nodos Execute Workflow visibles.
2. Lienzo del **Worker 1**, con su *Execute Workflow Trigger* y sus nodos de salida.
3. Lienzo del **Worker 2**, ídem.
4. Configuración de **Ejecutar Worker 1**: Workflow Inputs mapeados + opción *Wait For Sub-Workflow Completion* activada (abre *Options* para que se vea).
5. Configuración del **Set "Contrato → Worker 1"** (muestra el filtro anti data-stuffing).
6. **Executions** del Manager con la prueba 4 en verde, de punta a punta (idealmente con el nodo *Respuesta al chat* abierto mostrando el JSON integrado).
7. **Ruta de error** de un Worker (punto 3.2) con el JSON `status: error` en el panel de salida.
8. Settings de un Worker con **Timeout Workflow = 30 s**.
9. (Extra) Supabase: tablas `leads` y `trazas` con datos de las pruebas.
10. (Extra) Taxonomía cerrada: el nodo *Contrato de salida del Manager* con el `enum` de intenciones.
