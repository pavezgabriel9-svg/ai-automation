-- =====================================================================
-- Pre-entrega 2 · Orquestación multi-agente · Gabriel Pavez
-- Esquema de Supabase (PostgreSQL) para el proyecto "Lía · NovaTech"
--
-- Cómo usarlo: Supabase → SQL Editor → New query → pegar todo → Run.
-- Es idempotente: se puede ejecutar más de una vez sin romper nada.
--
-- Tablas:
--   1. leads               → el "CRM": un registro por persona (correo único).
--                             Lo escribe el Worker 1 (Registro de Lead).
--   2. trazas              → log de trazabilidad: una fila por cada vez que
--                             el Manager invoca un Worker (qué Worker, qué
--                             parámetros recibió y qué respondió).
--   3. n8n_chat_histories  → memoria persistente de la conversación
--                             (la usa el nodo "Postgres Chat Memory").
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1. LEADS
-- ---------------------------------------------------------------------
create table if not exists public.leads (
  id            uuid primary key default gen_random_uuid(),
  session_id    text,
  nombre        text not null,
  correo        text not null,
  empresa       text not null default 'No informado',
  rubro         text not null default 'No informado',
  necesidad     text not null default 'No informado',
  presupuesto   text not null default 'No informado',
  plazo         text not null default 'No informado',
  clasificacion text not null,
  resumen       text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),

  -- Guardrails a nivel de base de datos: aunque el LLM se equivoque,
  -- la base no acepta datos fuera del contrato.
  constraint leads_correo_unico        unique (correo),
  constraint leads_correo_minusculas   check (correo = lower(correo)),
  constraint leads_correo_formato      check (correo ~* '^[^\s@]+@[^\s@]+\.[^\s@]+$'),
  constraint leads_clasificacion_valida
    check (clasificacion in ('CALIENTE', 'TIBIO', 'FRÍO', 'ESCALAR'))
);

comment on table public.leads is
  'CRM de NovaTech: un lead por correo. Escrito por worker1_modulo2 (Registro de Lead).';


-- updated_at automático en cada UPDATE
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_leads_updated_at on public.leads;
create trigger trg_leads_updated_at
  before update on public.leads
  for each row execute function public.set_updated_at();


-- ---------------------------------------------------------------------
-- 2. TRAZAS (log de trazabilidad Manager → Worker)
-- ---------------------------------------------------------------------
create table if not exists public.trazas (
  id          bigint generated always as identity primary key,
  created_at  timestamptz not null default now(),
  session_id  text,
  worker      text not null,          -- p. ej. 'worker1_registro_lead'
  intencion   text,                   -- intención que decidió el router
  status      text not null check (status in ('success', 'error')),
  parametros  jsonb,                  -- lo que el Manager le envió (contrato de entrada)
  respuesta   jsonb                   -- lo que el Worker devolvió (contrato de salida)
);

create index if not exists trazas_session_idx on public.trazas (session_id);
create index if not exists trazas_status_idx  on public.trazas (status, created_at desc);

comment on table public.trazas is
  'Una fila por invocación de Worker: qué Worker, qué recibió y qué respondió.';


-- ---------------------------------------------------------------------
-- 3. MEMORIA DE CONVERSACIÓN (Postgres Chat Memory de n8n)
--    n8n la crea sola si no existe; la creamos nosotros para poder
--    activarle RLS desde el principio.
-- ---------------------------------------------------------------------
create table if not exists public.n8n_chat_histories (
  id         serial primary key,
  session_id varchar(255) not null,
  message    jsonb not null
);

create index if not exists n8n_chat_histories_session_idx
  on public.n8n_chat_histories (session_id);


-- ---------------------------------------------------------------------
-- 4. SEGURIDAD: Row Level Security
--    Supabase expone cada tabla de "public" en una API REST. Con RLS
--    activado y SIN políticas, nadie con la clave pública (anon /
--    publishable) puede leer ni escribir. n8n usa la clave secreta
--    (service_role / secret) o el usuario postgres, que saltan RLS.
--    Regla de oro: la clave secreta vive solo en n8n, nunca en un front.
-- ---------------------------------------------------------------------
alter table public.leads              enable row level security;
alter table public.trazas             enable row level security;
alter table public.n8n_chat_histories enable row level security;


-- ---------------------------------------------------------------------
-- 5. VISTAS DE APOYO (para revisar en el Table Editor / SQL Editor)
-- ---------------------------------------------------------------------
create or replace view public.v_leads_por_clasificacion
with (security_invoker = true) as
select clasificacion, count(*) as total, max(updated_at) as ultimo_movimiento
from public.leads
group by clasificacion
order by total desc;

create or replace view public.v_errores_workers
with (security_invoker = true) as
select created_at, session_id, worker, intencion,
       respuesta ->> 'code'    as codigo_error,
       respuesta ->> 'message' as mensaje
from public.trazas
where status = 'error'
order by created_at desc;


-- ---------------------------------------------------------------------
-- 6. CONSULTAS ÚTILES PARA PROBAR (ejecutar a mano, de a una)
-- ---------------------------------------------------------------------
-- select * from public.leads order by updated_at desc;
-- select created_at, worker, status, parametros, respuesta from public.trazas order by id desc limit 20;
-- select * from public.v_errores_workers;
-- select session_id, message ->> 'type' as rol, message -> 'data' ->> 'content' as texto
--   from public.n8n_chat_histories order by id desc limit 20;
