# Agente de IA en producción — Proyecto integrador

Proyecto evolutivo del curso: un solo workflow de n8n que crece módulo a módulo.

| Hito | Estado | Archivo |
|---|---|---|
| M1 · Agente base | ✅ | `workflows/checkpoint1_gabriel_pavez.json` |
| M2 · Multi-agente (Manager-Worker + Supabase) | ✅ | `workflows/manager_modulo2_pavez_gabriel.json` + `worker1_...` + `worker2_...` |
| M3 · Memoria (Airtable por Session_ID) | ⏳ | — |
| M4 · Integraciones (CRM / Calendario) | ⏳ | — |
| M5 · RAG | ⏳ | — |
| M6 · Voz | ⏳ | — |

## Checkpoint 1 — Agente Calificador de Leads

**Caso de negocio:** "Lía", asistente de NovaTech Automatizaciones (consultora ficticia de automatización e IA para pymes), conversa con prospectos, reúne sus datos, los clasifica (CALIENTE / TIBIO / FRÍO / ESCALAR) y los registra en Google Sheets para el equipo comercial.

```
[Chat Trigger] → [AI Agent · Tools Agent] → [Log Gmail] → [Respuesta al chat]
                     ├─ Chat Model (OpenAI gpt-4.1-mini, temp 0.2)
                     ├─ Memoria simple (temporal, se reemplaza en M3)
                     └─ Tool: Google Sheets · append "Registrar Lead"
```

### Cómo cumple la rúbrica

| Criterio | Implementación |
|---|---|
| System Prompt claro | Estructura modular: Rol → Ámbito → Objetivo → Uso de herramientas → Reglas → Escalamiento → Prohibiciones. Ver [`prompts/system_prompt.md`](prompts/system_prompt.md). |
| Usa la tool solo cuando corresponde | Tool conectada lateralmente al agente con descripción semántica extensa (cuándo usarla, cuándo no, caso especial de escalamiento). Campos completados por el modelo con `$fromAI()`. |
| Límite de iteraciones | `Max Iterations = 6` en las opciones del nodo AI Agent. |
| Registro de lo que hizo | Nodo Gmail con mensaje del usuario, respuesta, herramientas usadas y `intermediateSteps` (Execution Log). |

### Cómo ejecutarlo

1. Crear una planilla de Google Sheets con esta fila 1:
   `Fecha | Session_ID | Nombre | Correo | Empresa | Rubro | Necesidad | Presupuesto | Plazo | Clasificación | Resumen`
2. En n8n: **Import from File** → `workflows/checkpoint1_gabriel_pavez.json`.
3. Asignar credenciales en: Modelo OpenAI, Google Sheets (elegir planilla y hoja) y Gmail (cambiar `TU_CORREO@gmail.com`).
4. Abrir el chat y probar los mensajes de ejemplo.

### Prompts de prueba

- `Hola, ¿qué hacen ustedes?` → responde sin usar la herramienta.
- `Soy Ana Rojas, ana@ferreteriasur.cl, tengo una ferretería y quiero automatizar las cotizaciones por WhatsApp. Presupuesto USD 2.000, lo necesito en 2 meses.` → resume y pide confirmación.
- `Sí, todo correcto` → usa la herramienta, registra el lead como CALIENTE y envía el log.

## Checkpoint 2 — Orquestación multi-agente (Manager-Worker)

```
Manager: [Chat Trigger] → [Lía · AI Agent de triaje (JSON)] → [Switch por intención]
            ├─ Conversación → respuesta directa
            ├─ REGISTRAR_LEAD → [Set contrato] → [Execute W1] → traza → [Set contrato] → [Execute W2] → traza → respuesta
            ├─ ESCALAR_HUMANO → (W1 si hay datos) → supervisor humano (Gmail)
            └─ Fallback / errores → supervisor humano
Worker 1: Registro de lead en Supabase (valida, deduplica por correo, crea o actualiza)
Worker 2: Redacción de correo de seguimiento (LLM → borrador en Gmail)
```

- Esquema de Supabase: [`sql/supabase_modulo2_pavez_gabriel.sql`](sql/supabase_modulo2_pavez_gabriel.sql) (`leads`, `trazas`, `n8n_chat_histories`).
- Prompt del Manager: [`prompts/system_prompt_manager_m2.md`](prompts/system_prompt_manager_m2.md).
- Guía de montaje, texto del PDF y capturas: [`docs/preentrega_modulo2_pavez_gabriel.md`](docs/preentrega_modulo2_pavez_gabriel.md).
