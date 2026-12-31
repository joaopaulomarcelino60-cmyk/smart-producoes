-- Smart Produções — schema completo
-- Onde colar: Supabase Dashboard > projeto Smart Produções > SQL Editor > New query > colar tudo > Run.
-- Pode rodar de novo sem apagar dados (idempotente onde possível).
-- IMPORTANTE também: Authentication > Providers > Email > desligar "Confirm email"
-- (senão a pessoa não entra logo após criar a conta para completar o cadastro).
-- Nenhuma chave secreta aqui. A chave publishable vai no site; service_role NUNCA no site.

create extension if not exists pgcrypto;

-- ---------- Tabelas ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  full_name text not null check (char_length(trim(full_name)) >= 5 and position(' ' in trim(full_name)) > 0),
  photo_data text not null check (photo_data like 'data:image/%' and char_length(photo_data) <= 400000),
  status text not null default 'pending' check (status in ('pending','approved','blocked','rejected')),
  category text check (category in ('gerente','costureiro','auxiliar')),
  created_at timestamptz not null default now()
);

create table if not exists public.private_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  piece_value numeric(10,2) not null default 0.40 check (piece_value >= 0 and piece_value <= 100),
  pay_type text not null default 'peca' check (pay_type in ('peca','diaria','semana')),
  daily_value numeric(10,2) not null default 0 check (daily_value >= 0),
  weekly_value numeric(10,2) not null default 0 check (weekly_value >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.weeks (
  id uuid primary key default gen_random_uuid(),
  year int not null check (year between 2024 and 2100),
  month int not null check (month between 1 and 12),
  week_no int not null check (week_no between 1 and 4),
  goal int check (goal is null or goal > 0),
  closed boolean not null default false,
  locked boolean not null default false,
  close_choice text check (close_choice in ('sexta','sabado')),
  close_decided_by uuid references public.profiles(id),
  close_decided_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now(),
  unique (year, month, week_no)
);

create table if not exists public.cuts (
  id uuid primary key default gen_random_uuid(),
  week_id uuid not null references public.weeks(id) on delete cascade,
  title text not null check (char_length(trim(title)) between 1 and 120),
  photo_data text check (photo_data is null or (photo_data like 'data:image/%' and char_length(photo_data) <= 900000)),
  target_qty int check (target_qty is null or target_qty > 0),
  size_min int check (size_min is null or (size_min between 34 and 48 and size_min % 2 = 0)),
  size_max int check (size_max is null or (size_max between 34 and 48 and size_max % 2 = 0)),
  status text not null default 'andamento' check (status in ('andamento','proximo','finalizado')),
  ordem double precision check (ordem is null or ordem > 0),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

-- Status do corte (Em andamento / Próximo da fila / Finalizado) em banco que
-- já existe: idempotente, pode rodar de novo sem apagar dados. Só dono/gerente
-- muda, porque a policy cuts_write já barra escrita de quem não é gerente.
alter table public.cuts
  add column if not exists status text not null default 'andamento'
  check (status in ('andamento','proximo','finalizado'));

-- Ordem da fila dos cortes em banco que já existe: idempotente, pode rodar de
-- novo sem apagar dados. Dono/gerente sobe e desce o corte; a ordem fica salva
-- e igual para todos. Cortes antigos entram na ordem em que foram lançados.
alter table public.cuts
  add column if not exists ordem double precision
  check (ordem is null or ordem > 0);
update public.cuts c set ordem = x.pos * 1000
from (select id, row_number() over (partition by week_id order by created_at, id) as pos
      from public.cuts) x
where x.id = c.id and c.ordem is null;

-- Bônus separado: auxiliar não enxerga esta tabela (RLS por coluna não existe; por tabela, sim).
create table if not exists public.cut_bonus (
  cut_id uuid primary key references public.cuts(id) on delete cascade,
  bonus_per_piece numeric(10,2) not null default 0 check (bonus_per_piece >= 0 and bonus_per_piece <= 100),
  people int not null default 6 check (people between 1 and 10),
  updated_at timestamptz not null default now()
);

create table if not exists public.packages (
  id uuid primary key default gen_random_uuid(),
  cut_id uuid not null references public.cuts(id) on delete cascade,
  size int not null check (size between 34 and 48 and size % 2 = 0),
  qty int not null check (qty > 0 and qty <= 100000),
  selected boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.suggestions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (char_length(trim(name)) between 2 and 120),
  text text not null check (char_length(trim(text)) between 2 and 2000),
  created_at timestamptz not null default now()
);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  text text not null check (char_length(trim(text)) between 2 and 500),
  -- null = para todo mundo aprovado; lista = só essas pessoas (+ remetente).
  recipient_ids uuid[] check (recipient_ids is null or cardinality(recipient_ids) > 0),
  created_at timestamptz not null default now()
);

-- Recado selecionado em banco que já existe: idempotente, não apaga dados.
-- Recado antigo fica com recipient_ids null = para todo mundo, como era.
alter table public.messages
  add column if not exists recipient_ids uuid[]
  check (recipient_ids is null or cardinality(recipient_ids) > 0);
create index if not exists idx_messages_recipients
  on public.messages using gin (recipient_ids);

create table if not exists public.user_week_state (
  user_id uuid not null references public.profiles(id) on delete cascade,
  week_id uuid not null references public.weeks(id) on delete cascade,
  close_choice text check (close_choice in ('sexta','sabado')),
  primary key (user_id, week_id)
);

-- ---------- Funções de papel (servidor/banco) ----------
create or replace function public.is_owner() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(lower(auth.jwt() ->> 'email') = 'joaopaulomarcelino60@gmail.com', false)
$$;

create or replace function public.my_status() returns text
language sql stable security definer set search_path = public as $$
  select status from public.profiles where id = auth.uid()
$$;

create or replace function public.my_category() returns text
language sql stable security definer set search_path = public as $$
  select category from public.profiles where id = auth.uid()
$$;

create or replace function public.is_approved() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_owner() or coalesce(public.my_status() = 'approved', false)
$$;

create or replace function public.is_manager() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_owner() or (public.my_status() = 'approved' and public.my_category() = 'gerente')
$$;

create or replace function public.can_see_bonus() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_owner() or (public.my_status() = 'approved' and public.my_category() in ('gerente','costureiro'))
$$;

-- Dono entra aprovado automaticamente; ninguém se aprova sozinho.
create or replace function public.profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if lower(new.email) = 'joaopaulomarcelino60@gmail.com' then
    new.status := 'approved';
    if new.category is null then new.category := 'gerente'; end if;
  elsif tg_op = 'INSERT' then
    new.status := 'pending';
    new.category := null;
  end if;
  return new;
end $$;

drop trigger if exists profiles_guard_trg on public.profiles;
create trigger profiles_guard_trg before insert or update on public.profiles
  for each row execute function public.profiles_guard();

-- Correção cadastro/login (2026-12-30): dono que já tinha perfil pendente
-- entra direto aprovado. Idempotente, não apaga dados. Conta no Auth sem
-- perfil não precisa de SQL: o aplicativo completa o perfil ao entrar.
update public.profiles
  set status = 'approved', category = coalesce(category, 'gerente')
  where lower(email) = 'joaopaulomarcelino60@gmail.com';

-- ---------- Permissões de acesso (GRANT) ----------
-- Sem GRANT, o PostgREST responde "permission denied for table ..." mesmo com
-- RLS certo. Quem entra logado (authenticated) recebe acesso às tabelas e as
-- policies RLS abaixo decidem linha a linha o que cada pessoa pode ver/mudar:
-- pessoa lê/cria o próprio perfil, dono gerencia todos, gerente não vê lista
-- de usuários nem sugestões. Sem login (anon) não acessa tabela nenhuma.
grant usage on schema public to authenticated;
revoke all on all tables in schema public from anon;
grant select, insert, update, delete on
  public.profiles, public.private_settings, public.weeks, public.cuts,
  public.cut_bonus, public.packages, public.suggestions, public.messages,
  public.user_week_state
  to authenticated;
grant execute on function public.is_owner(), public.my_status(),
  public.my_category(), public.is_approved(), public.is_manager(),
  public.can_see_bonus()
  to authenticated;

-- ---------- RLS ----------
alter table public.profiles enable row level security;
alter table public.private_settings enable row level security;
alter table public.weeks enable row level security;
alter table public.cuts enable row level security;
alter table public.cut_bonus enable row level security;
alter table public.packages enable row level security;
alter table public.suggestions enable row level security;
alter table public.messages enable row level security;
alter table public.user_week_state enable row level security;

-- profiles: dono vê todos; aprovado vê aprovados; cada um vê o próprio. Só dono muda status/categoria.
drop policy if exists profiles_select on public.profiles;
create policy profiles_select on public.profiles for select using (
  public.is_owner() or id = auth.uid() or (public.is_approved() and status = 'approved')
);
drop policy if exists profiles_insert on public.profiles;
create policy profiles_insert on public.profiles for insert with check (
  id = auth.uid() and lower(email) = lower(auth.jwt() ->> 'email')
);
drop policy if exists profiles_update_owner on public.profiles;
create policy profiles_update_owner on public.profiles for update using (public.is_owner()) with check (public.is_owner());
drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles for update using (id = auth.uid())
  with check (id = auth.uid() and status = public.my_status() and category is not distinct from public.my_category());

-- private_settings: só a própria pessoa, nem o dono.
drop policy if exists private_all on public.private_settings;
create policy private_all on public.private_settings for all
  using (user_id = auth.uid() and public.is_approved())
  with check (user_id = auth.uid() and public.is_approved());

-- weeks: aprovado lê e cria a semana atual; gerente/dono edita meta, trava e fecha.
drop policy if exists weeks_select on public.weeks;
create policy weeks_select on public.weeks for select using (public.is_approved());
drop policy if exists weeks_insert on public.weeks;
create policy weeks_insert on public.weeks for insert with check (public.is_approved());
drop policy if exists weeks_update on public.weeks;
create policy weeks_update on public.weeks for update using (public.is_manager()) with check (public.is_manager());

-- cuts/packages: aprovado lê; só gerente/dono escreve; semana travada não aceita escrita de gerente comum.
drop policy if exists cuts_select on public.cuts;
create policy cuts_select on public.cuts for select using (public.is_approved());
drop policy if exists cuts_write on public.cuts;
create policy cuts_write on public.cuts for all
  using (public.is_manager() and (public.is_owner() or not exists (select 1 from public.weeks w where w.id = week_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists (select 1 from public.weeks w where w.id = week_id and w.locked)));

drop policy if exists packages_select on public.packages;
create policy packages_select on public.packages for select using (public.is_approved());
drop policy if exists packages_write on public.packages;
create policy packages_write on public.packages for all
  using (public.is_manager() and (public.is_owner() or not exists (select 1 from public.cuts c join public.weeks w on w.id = c.week_id where c.id = cut_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists (select 1 from public.cuts c join public.weeks w on w.id = c.week_id where c.id = cut_id and w.locked)));

-- cut_bonus: costureiro/gerente/dono leem; só gerente/dono escreve. Auxiliar não lê.
drop policy if exists bonus_select on public.cut_bonus;
create policy bonus_select on public.cut_bonus for select using (public.can_see_bonus());
drop policy if exists bonus_write on public.cut_bonus;
create policy bonus_write on public.cut_bonus for all using (public.is_manager()) with check (public.is_manager());

-- suggestions: aprovado envia; só dono lê.
drop policy if exists sugg_insert on public.suggestions;
create policy sugg_insert on public.suggestions for insert with check (public.is_approved() and user_id = auth.uid());
drop policy if exists sugg_select on public.suggestions;
create policy sugg_select on public.suggestions for select using (public.is_owner());
drop policy if exists sugg_delete on public.suggestions;
create policy sugg_delete on public.suggestions for delete using (public.is_owner());

-- messages (recado): gerente/dono escreve o próprio recado para todos
-- (recipient_ids null) ou só para aprovados marcados (outros gerentes de
-- produção, costureiros e auxiliares; nunca o próprio remetente)
-- (recipient_ids com os ids, vários, inclusive todos menos um). Leitura só
-- de quem é destinatário, do remetente, ou de todo aprovado quando é para
-- todos. Quem não foi marcado não lê no banco, não recebe realtime e não
-- ouve o plim. Gerente continua sem gestão de usuários e sem sugestões:
-- para selecionar, ele só lê nome/foto/categoria de aprovado (profiles_select).
drop policy if exists msg_select on public.messages;
create policy msg_select on public.messages for select using (
  public.is_approved() and (
    recipient_ids is null
    or author_id = auth.uid()
    or auth.uid() = any (recipient_ids)
  )
);
drop policy if exists msg_write on public.messages;
drop policy if exists msg_insert on public.messages;
create policy msg_insert on public.messages for insert
  with check (
    public.is_manager() and author_id = auth.uid() and (
      recipient_ids is null or (
        cardinality(recipient_ids) > 0
        and not exists (
          select 1 from unnest(recipient_ids) as rid
          left join public.profiles p on p.id = rid
          where p.id is null or p.status <> 'approved'
             or p.category not in ('gerente','costureiro','auxiliar')
             or rid = auth.uid()
        )
      )
    )
  );
drop policy if exists msg_delete on public.messages;
create policy msg_delete on public.messages for delete using (
  public.is_manager() and (
    public.is_owner() or author_id = auth.uid()
    or recipient_ids is null or auth.uid() = any (recipient_ids)
  )
);

-- user_week_state: só a própria pessoa.
drop policy if exists uws_all on public.user_week_state;
create policy uws_all on public.user_week_state for all
  using (user_id = auth.uid() and public.is_approved())
  with check (user_id = auth.uid() and public.is_approved());

-- ---------- Realtime (corte novo aparece para todos) ----------
do $$
declare t text;
begin
  foreach t in array array['cuts','packages','cut_bonus','messages','weeks','profiles'] loop
    if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- Zerar contas antigas deixando só o dono: SQL de UMA VEZ no README.md
-- (seção "Zerar contas antigas"). Não fica aqui de propósito, para rodar
-- este schema de novo nunca apagar contas novas.

-- ---------- Completação igual ao aplicativo daqui (2026-12-30) ----------
-- Idempotente, não apaga dados: várias fotos da notinha (1 a 6), data da
-- notinha, bônus padrão (valor + divisão) e valor por peça por corte privado.
alter table public.cuts add column if not exists photos_data text
  check (photos_data is null or char_length(photos_data) <= 1500000);
alter table public.cuts add column if not exists cut_date date;
alter table public.private_settings add column if not exists piece_values jsonb not null default '{}'::jsonb;

create table if not exists public.app_settings (
  id int primary key check (id = 1),
  bonus_per_piece numeric(10,2) not null default 0 check (bonus_per_piece >= 0 and bonus_per_piece <= 100),
  people int not null default 6 check (people between 1 and 10),
  updated_at timestamptz not null default now()
);
insert into public.app_settings (id) values (1) on conflict (id) do nothing;
grant select, insert, update, delete on public.app_settings to authenticated;
revoke all on public.app_settings from anon;
alter table public.app_settings enable row level security;
-- Bônus padrão: costureiro/gerente/dono leem; só gerente/dono muda. Auxiliar não lê.
drop policy if exists app_settings_select on public.app_settings;
create policy app_settings_select on public.app_settings for select using (public.can_see_bonus());
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for all
  using (public.is_manager()) with check (public.is_manager());
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='app_settings') then
    execute 'alter publication supabase_realtime add table public.app_settings';
  end if;
end $$;

-- ---------- Índices das consultas reais (teste de carga, 2026-12-30) ----------
-- Idempotente, não apaga dados. Cobre: cortes da semana por ordem/data,
-- pacotes por corte, recados recentes, sugestões recentes, perfis por
-- status/data e semanas recentes. PK/unique já cobrem id, email,
-- (year,month,week_no), cut_bonus.cut_id e private_settings.user_id.
create index if not exists idx_cuts_week_ordem on public.cuts (week_id, ordem, created_at);
create index if not exists idx_cuts_week_created on public.cuts (week_id, created_at);
create index if not exists idx_cuts_created_by on public.cuts (created_by);
create index if not exists idx_packages_cut_size on public.packages (cut_id, size);
create index if not exists idx_packages_selected_cut on public.packages (selected, cut_id) where selected;
create index if not exists idx_messages_created on public.messages (created_at desc);
create index if not exists idx_messages_author on public.messages (author_id);
create index if not exists idx_suggestions_created on public.suggestions (created_at desc);
create index if not exists idx_suggestions_user on public.suggestions (user_id);
create index if not exists idx_profiles_status_created on public.profiles (status, created_at);
create index if not exists idx_profiles_created on public.profiles (created_at);
create index if not exists idx_weeks_recent on public.weeks (year desc, month desc, week_no desc);
create index if not exists idx_user_week_week on public.user_week_state (week_id);
analyze public.cuts; analyze public.packages; analyze public.messages;
analyze public.suggestions; analyze public.profiles; analyze public.weeks;

-- ---------- Revisão BLINDAR: privacidade/LGPD (2026-12-30) ----------
-- Idempotente, não apaga dados. Rodar no SQL Editor do Supabase.
-- 1) Registro do aceite do aviso de privacidade no cadastro.
alter table public.profiles add column if not exists consent_version text;
alter table public.profiles add column if not exists consent_at timestamptz;
-- 2) Email fora da leitura comum: aprovado lê nome/foto/categoria/status de
--    aprovado (recado/quadro), mas NÃO lê email de outra pessoa pela API.
--    Lista com email só do dono, pela função owner_profiles() abaixo.
--    O aplicativo já pede colunas explícitas e usa o email da própria conta.
revoke select on public.profiles from authenticated;
grant select (id, full_name, photo_data, status, category, created_at, consent_version, consent_at)
  on public.profiles to authenticated;
create or replace function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category, p.created_at
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;
-- 3) A própria pessoa lê e apaga as próprias sugestões (baixar meus dados);
--    sugestão dos outros continua só do dono.
drop policy if exists sugg_select on public.suggestions;
create policy sugg_select on public.suggestions for select using (
  public.is_owner() or user_id = auth.uid()
);
drop policy if exists sugg_delete on public.suggestions;
create policy sugg_delete on public.suggestions for delete using (
  public.is_owner() or user_id = auth.uid()
);

-- ---------- Correções de segurança aprovadas (2026-12-30) ----------
-- Idempotente, não apaga dados. Rodar tudo no SQL Editor do Supabase.
-- Permissão decidida no banco: tela escondendo botão não é a proteção.

-- 1) Perfil: ninguém troca id/email/status/categoria/consentimento já gravado,
--    nem vira dono/gerente editando a própria linha. Só dono muda
--    status/categoria dos outros; consentimento só entra uma vez (null -> valor).
alter table public.profiles add column if not exists consent_version text;
alter table public.profiles add column if not exists consent_at timestamptz;
create or replace function public.profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.email := lower(trim(new.email));
    if new.email = 'joaopaulomarcelino60@gmail.com' then
      new.status := 'approved';
      if new.category is null then new.category := 'gerente'; end if;
    else
      new.status := 'pending';
      new.category := null;
    end if;
    return new;
  end if;
  new.id := old.id;
  new.email := old.email;
  new.created_at := old.created_at;
  if old.consent_version is not null then
    new.consent_version := old.consent_version;
    new.consent_at := old.consent_at;
  end if;
  if lower(old.email) = 'joaopaulomarcelino60@gmail.com' then
    new.status := 'approved';
    if new.category is null then new.category := 'gerente'; end if;
  elsif not public.is_owner() then
    new.status := old.status;
    new.category := old.category;
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_trg on public.profiles;
create trigger profiles_guard_trg before insert or update on public.profiles
  for each row execute function public.profiles_guard();
revoke insert, update, delete on public.profiles from authenticated;
grant insert (id, email, full_name, photo_data, consent_version, consent_at)
  on public.profiles to authenticated;
grant update (full_name, photo_data, status, category, consent_version, consent_at)
  on public.profiles to authenticated;
drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles for update
  using (id = auth.uid())
  with check (id = auth.uid() and status = public.my_status()
              and category is not distinct from public.my_category());

-- 2) Semana: gerente/dono cria qualquer semana válida; aprovado comum só cria
--    a semana atual (America/Sao_Paulo), aberta/destravada e meta padrão.
--    Ninguém cria semana futura/passada, fechada ou travada pela API.
create or replace function public.semana_atual()
returns table (year int, month int, week_no int)
language sql stable set search_path = public as $$
  select extract(year from d)::int, extract(month from d)::int,
         least(4, ceil(extract(day from d) / 7.0))::int
  from (select (now() at time zone 'America/Sao_Paulo')::date as d) x
$$;
revoke all on function public.semana_atual() from public, anon;
grant execute on function public.semana_atual() to authenticated;
revoke insert, update, delete on public.weeks from authenticated;
grant insert (year, month, week_no, goal) on public.weeks to authenticated;
grant update (goal, closed, locked, close_choice, close_decided_by, close_decided_at, closed_at) on public.weeks to authenticated;
drop policy if exists weeks_insert on public.weeks;
create policy weeks_insert on public.weeks for insert with check (
  (public.is_manager() and closed = false and locked = false)
  or (public.is_approved() and closed = false and locked = false
      and (goal is null or goal = 2000)
      and exists (select 1 from public.semana_atual() s
                  where s.year = weeks.year and s.month = weeks.month
                    and s.week_no = weeks.week_no))
);

-- 3) Corte: created_by é sempre quem está logado (trigger sobrescreve o que
--    a tela mandar) e não muda depois. Escrita continua só gerente/dono.
create or replace function public.cuts_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null then new.created_by := auth.uid(); end if;
  else
    new.id := old.id;
    new.created_by := old.created_by;
    new.created_at := old.created_at;
  end if;
  return new;
end $$;
drop trigger if exists cuts_guard_trg on public.cuts;
create trigger cuts_guard_trg before insert or update on public.cuts
  for each row execute function public.cuts_guard();
drop policy if exists cuts_write on public.cuts;
drop policy if exists cuts_insert on public.cuts;
create policy cuts_insert on public.cuts for insert with check (
  public.is_manager() and created_by = auth.uid()
  and (public.is_owner() or not exists
       (select 1 from public.weeks w where w.id = week_id and w.locked))
);
drop policy if exists cuts_update on public.cuts;
create policy cuts_update on public.cuts for update
  using (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)));
drop policy if exists cuts_delete on public.cuts;
create policy cuts_delete on public.cuts for delete
  using (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)));

-- 4) Sugestão: nome vem do perfil no servidor; tela não falsifica remetente.
create or replace function public.suggestions_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare nome text;
begin
  if auth.uid() is not null then new.user_id := auth.uid(); end if;
  select full_name into nome from public.profiles where id = new.user_id;
  if nome is null then raise exception 'perfil não encontrado'; end if;
  new.name := nome;
  return new;
end $$;
drop trigger if exists suggestions_guard_trg on public.suggestions;
create trigger suggestions_guard_trg before insert on public.suggestions
  for each row execute function public.suggestions_guard();
drop policy if exists sugg_insert on public.suggestions;
create policy sugg_insert on public.suggestions for insert
  with check (public.is_approved() and user_id = auth.uid());

-- 5) Limite durável da IA por usuário + IP (hash) + teto global.
--    Tabela sem leitura para usuário; só a função security definer grava.
--    Tetos: usuário 12/min e 150/dia; IP 30/min e 300/dia; global 60/min
--    e 1000/dia. IP chega hasheado do servidor da Vercel (nunca IP puro).
create table if not exists public.ai_rate_events (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  ip_hash text not null check (char_length(ip_hash) between 16 and 128),
  created_at timestamptz not null default now()
);
create index if not exists idx_ai_rate_user_time on public.ai_rate_events (user_id, created_at desc);
create index if not exists idx_ai_rate_ip_time on public.ai_rate_events (ip_hash, created_at desc);
create index if not exists idx_ai_rate_time on public.ai_rate_events (created_at desc);
alter table public.ai_rate_events enable row level security;
revoke all on public.ai_rate_events from public, anon, authenticated;
create or replace function public.consume_ai_quota(p_ip_hash text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  agora timestamptz := now();
  inicio_dia timestamptz := date_trunc('day', agora at time zone 'America/Sao_Paulo')
                            at time zone 'America/Sao_Paulo';
begin
  if uid is null or p_ip_hash is null or char_length(p_ip_hash) < 16 then
    return false;
  end if;
  if not (public.is_owner() or exists
          (select 1 from public.profiles p where p.id = uid and p.status = 'approved')) then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtext('ai_global'));
  perform pg_advisory_xact_lock(hashtext('ai_user_' || uid::text));
  perform pg_advisory_xact_lock(hashtext('ai_ip_' || p_ip_hash));
  delete from public.ai_rate_events where created_at < agora - interval '2 days';
  if (select count(*) from public.ai_rate_events
      where user_id = uid and created_at > agora - interval '1 minute') >= 12
     or (select count(*) from public.ai_rate_events
      where user_id = uid and created_at >= inicio_dia) >= 150
     or (select count(*) from public.ai_rate_events
      where ip_hash = p_ip_hash and created_at > agora - interval '1 minute') >= 30
     or (select count(*) from public.ai_rate_events
      where ip_hash = p_ip_hash and created_at >= inicio_dia) >= 300
     or (select count(*) from public.ai_rate_events
      where created_at > agora - interval '1 minute') >= 60
     or (select count(*) from public.ai_rate_events
      where created_at >= inicio_dia) >= 1000 then
    return false;
  end if;
  insert into public.ai_rate_events (user_id, ip_hash) values (uid, p_ip_hash);
  return true;
end $$;
revoke all on function public.consume_ai_quota(text) from public, anon;
grant execute on function public.consume_ai_quota(text) to authenticated;


-- ---------- Histórico semana/mês e fechamento sexta/sábado (2026-12-31) ----------
-- Idempotente, não apaga dados. A escolha fica na semana, para toda a equipe;
-- weeks_update já permite escrever só gerente/dono.
alter table public.weeks add column if not exists close_choice text
  check (close_choice in ('sexta','sabado'));
alter table public.weeks add column if not exists close_decided_by uuid
  references public.profiles(id);
alter table public.weeks add column if not exists close_decided_at timestamptz;
alter table public.weeks add column if not exists closed_at timestamptz;
revoke update on public.weeks from authenticated;
grant update (goal, closed, locked, close_choice, close_decided_by, close_decided_at, closed_at)
  on public.weeks to authenticated;
drop policy if exists weeks_update on public.weeks;
create policy weeks_update on public.weeks for update
  using (public.is_manager()) with check (public.is_manager());

-- ---------- Resposta rápida do recado (2026-12-31) ----------
-- OK / Entendi / Já estou a caminho / Já terminei. Idempotente, não apaga
-- dados. Só destinatário responde (recado para todos ou marcado na lista);
-- remetente não responde ao próprio recado. Quem enviou e o dono veem quem
-- respondeu; outro gerente que só recebeu não vê a lista de respostas.
create table if not exists public.message_replies (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  response text not null check (response in ('ok','entendi','a_caminho','terminei')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (message_id, user_id)
);
create index if not exists idx_message_replies_message
  on public.message_replies (message_id, updated_at);
alter table public.message_replies enable row level security;
revoke all on public.message_replies from public, anon;
grant select, insert, update, delete on public.message_replies to authenticated;
drop policy if exists msg_reply_select on public.message_replies;
create policy msg_reply_select on public.message_replies for select using (
  public.is_approved() and (
    user_id = auth.uid()
    or public.is_owner()
    or exists (
      select 1 from public.messages m
      where m.id = message_id and m.author_id = auth.uid()
    )
  )
);
drop policy if exists msg_reply_insert on public.message_replies;
create policy msg_reply_insert on public.message_replies for insert with check (
  public.is_approved() and user_id = auth.uid() and exists (
    select 1 from public.messages m
    where m.id = message_id
      and m.author_id <> auth.uid()
      and (m.recipient_ids is null or auth.uid() = any (m.recipient_ids))
  )
);
drop policy if exists msg_reply_update on public.message_replies;
create policy msg_reply_update on public.message_replies for update
  using (public.is_approved() and user_id = auth.uid())
  with check (
    public.is_approved() and user_id = auth.uid() and exists (
      select 1 from public.messages m
      where m.id = message_id
        and m.author_id <> auth.uid()
        and (m.recipient_ids is null or auth.uid() = any (m.recipient_ids))
    )
  );
drop policy if exists msg_reply_delete on public.message_replies;
create policy msg_reply_delete on public.message_replies for delete using (
  user_id = auth.uid() or public.is_owner()
);
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname='supabase_realtime' and schemaname='public'
                   and tablename='message_replies') then
    execute 'alter publication supabase_realtime add table public.message_replies';
  end if;
end $$;

-- ---------- Check de termos aceitos na lista do dono ----------
-- Só um sim/não (sem data nem dado extra); aceite continua uma vez.
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at, (p.consent_version = '2026-12-30')
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;

-- ---------- Sininho de notificações (2026-12-31) ----------
-- Histórico persistente por pessoa + número de não lidas. Corte novo,
-- recado, resposta, sugestão, conta e semana nascem por gatilho no banco,
-- para já estarem lá quando a pessoa entrar. Meta/faltam 200/semana
-- encerrando são conferidos por função segura. Sem ganho de outra pessoa.
-- Idempotente: dedupe_key impede repetir realtime/polling/reabertura.
create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('corte_novo','recado','resposta_recado',
    'meta_batida','meta_200','semana_encerrando','semana_encerrada','sugestao','conta')),
  title text not null check (char_length(title) between 1 and 160),
  body text not null check (char_length(body) between 1 and 700),
  target_tab text not null default 'quadro'
    check (target_tab in ('quadro','notinha','recado','costureiro','sugestao','usuarios')),
  target_id uuid,
  dedupe_key text not null check (char_length(dedupe_key) between 1 and 240),
  read_at timestamptz,
  created_at timestamptz not null default now(),
  unique (user_id, dedupe_key)
);
create index if not exists idx_notifications_user_time
  on public.notifications (user_id, created_at desc);
create index if not exists idx_notifications_user_unread
  on public.notifications (user_id, created_at desc) where read_at is null;
alter table public.notifications enable row level security;
revoke all on public.notifications from public, anon, authenticated;
grant select, delete on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
drop policy if exists notifications_select on public.notifications;
create policy notifications_select on public.notifications for select using (
  user_id = auth.uid() and public.is_approved()
);
drop policy if exists notifications_update on public.notifications;
create policy notifications_update on public.notifications for update
  using (user_id = auth.uid() and public.is_approved())
  with check (user_id = auth.uid() and public.is_approved());
drop policy if exists notifications_delete on public.notifications;
create policy notifications_delete on public.notifications for delete using (
  user_id = auth.uid() and public.is_approved()
);
-- Sem insert direto pela tela: só gatilhos/funções security definer criam.

create or replace function public.notify_insert(
  p_user uuid, p_kind text, p_title text, p_body text,
  p_tab text, p_target uuid, p_dedupe text)
returns void language sql security definer set search_path = public as $$
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p_user,p_kind,left(p_title,160),left(p_body,700),p_tab,p_target,left(p_dedupe,240)
  where p_user is not null
  on conflict (user_id,dedupe_key) do nothing
$$;
revoke all on function public.notify_insert(uuid,text,text,text,text,uuid,text)
  from public, anon, authenticated;

create or replace function public.notify_approved(
  p_except uuid, p_kind text, p_title text, p_body text,
  p_tab text, p_target uuid, p_dedupe text)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,p_kind,left(p_title,160),left(p_body,700),p_tab,p_target,left(p_dedupe,240)
  from public.profiles p
  where (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and (p_except is null or p.id<>p_except)
  on conflict (user_id,dedupe_key) do nothing;
end $$;
revoke all on function public.notify_approved(uuid,text,text,text,text,uuid,text)
  from public, anon, authenticated;

-- Corte novo: toda a equipe aprovada, menos quem lançou. Sem bônus/ganho.
create or replace function public.notify_cut_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.notify_approved(new.created_by,'corte_novo',
    'Corte novo: '||new.title,
    'Foi lançado um corte novo ('||
      case new.status when 'proximo' then 'Próximo da fila'
                      when 'finalizado' then 'Finalizado'
                      else 'Em andamento' end||
      '). Toque para ver os pacotes e o resto.',
    'notinha',new.id,'corte:'||new.id::text);
  return new;
end $$;
drop trigger if exists notifications_cut_insert on public.cuts;
create trigger notifications_cut_insert after insert on public.cuts
  for each row execute function public.notify_cut_insert();

-- Recado: null = todos aprovados; lista = só marcados. Menos quem mandou.
create or replace function public.notify_message_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare autor text;
begin
  select full_name into autor from public.profiles where id=new.author_id;
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'recado','Recado de '||coalesce(autor,'equipe'),new.text,
         'recado',new.id,'recado:'||new.id::text
  from public.profiles p
  where (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and p.id<>new.author_id
    and (new.recipient_ids is null or p.id=any(new.recipient_ids))
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_message_insert on public.messages;
create trigger notifications_message_insert after insert on public.messages
  for each row execute function public.notify_message_insert();

-- Resposta rápida: quem mandou o recado e o dono (sem repetir), menos quem
-- respondeu. Trocar a resposta gera aviso novo; repetir a mesma, não.
create or replace function public.message_replies_touch() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.response is distinct from old.response then new.updated_at:=now(); end if;
  return new;
end $$;
drop trigger if exists message_replies_touch_trg on public.message_replies;
create trigger message_replies_touch_trg before update on public.message_replies
  for each row execute function public.message_replies_touch();

create or replace function public.notify_reply_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare quem text; rotulo text; autor uuid; dono uuid;
begin
  if tg_op='UPDATE' and new.response is not distinct from old.response then
    return new;
  end if;
  select full_name into quem from public.profiles where id=new.user_id;
  select author_id into autor from public.messages where id=new.message_id;
  select id into dono from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  rotulo:=case new.response when 'ok' then 'OK'
                            when 'entendi' then 'Entendi'
                            when 'a_caminho' then 'Já estou a caminho'
                            else 'Já terminei' end;
  perform public.notify_insert(autor,'resposta_recado','Resposta no recado',
    coalesce(quem,'Alguém')||' respondeu: '||rotulo,'recado',new.message_id,
    'resposta:'||new.message_id::text||':'||new.user_id::text||':'||new.response||':'||
      extract(epoch from new.updated_at)::bigint::text);
  if dono is not null and dono is distinct from autor and dono<>new.user_id then
    perform public.notify_insert(dono,'resposta_recado','Resposta no recado',
      coalesce(quem,'Alguém')||' respondeu: '||rotulo,'recado',new.message_id,
      'resposta:'||new.message_id::text||':'||new.user_id::text||':'||new.response||':'||
        extract(epoch from new.updated_at)::bigint::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_reply_change on public.message_replies;
create trigger notifications_reply_change after insert or update on public.message_replies
  for each row execute function public.notify_reply_change();

-- Sugestão: só o dono. Cadastro novo aguardando: só o dono.
create or replace function public.notify_suggestion_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare dono uuid;
begin
  select id into dono from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  if dono is not null and dono<>new.user_id then
    perform public.notify_insert(dono,'sugestao','Sugestão nova',
      new.name||' enviou uma sugestão. Toque para ler.','sugestao',new.id,
      'sugestao:'||new.id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_suggestion_insert on public.suggestions;
create trigger notifications_suggestion_insert after insert on public.suggestions
  for each row execute function public.notify_suggestion_insert();

create or replace function public.notify_profile_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare dono uuid;
begin
  select id into dono from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  if tg_op='INSERT' then
    if new.status='pending' and dono is not null and dono<>new.id then
      perform public.notify_insert(dono,'conta','Cadastro aguardando aprovação',
        new.full_name||' criou conta e aguarda aprovação e categoria.',
        'usuarios',new.id,'cadastro:'||new.id::text);
    end if;
    return new;
  end if;
  if old.status is distinct from new.status and new.status='approved' then
    perform public.notify_insert(new.id,'conta','Conta aprovada',
      'Sua conta foi aprovada. Você já pode usar o Smart Produções.',
      'quadro',new.id,'aprovado:'||new.id::text||':'||
        extract(epoch from now())::bigint::text);
  elsif old.category is distinct from new.category and new.category is not null
        and new.status='approved' then
    perform public.notify_insert(new.id,'conta','Categoria definida',
      'Sua categoria agora é '||
        case new.category when 'gerente' then 'gerente de produção'
                          when 'costureiro' then 'costureiro'
                          else 'auxiliar' end||'.',
      'quadro',new.id,'categoria:'||new.id::text||':'||new.category||':'||
        extract(epoch from now())::bigint::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_profile_change on public.profiles;
create trigger notifications_profile_change after insert or update on public.profiles
  for each row execute function public.notify_profile_change();

-- Semana encerrando/encerrada: escolha "vai até sábado" avisa que está
-- encerrando; fechar avisa toda a equipe aprovada, com peças/meta (sem ganho).
create or replace function public.notify_week_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare rotulo text; total_meta bigint; total_sel bigint;
begin
  rotulo:='Semana '||new.week_no||' de '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[new.month]
    ||' '||new.year;
  if new.closed and not coalesce(old.closed,false) then
    select coalesce(sum(p.qty) filter (where c.status in ('andamento','finalizado')),0),
           coalesce(sum(p.qty),0)
      into total_meta,total_sel
      from public.cuts c join public.packages p on p.cut_id=c.id and p.selected
     where c.week_id=new.id;
    perform public.notify_approved(null,'semana_encerrada','Semana encerrada',
      rotulo||' foi encerrada e registrada no histórico. '||
      total_meta::text||' peças contando para a meta'||
      case when new.goal is not null then ' de meta '||new.goal::text else '' end||
      ' · '||total_sel::text||' peças selecionadas no total.',
      'quadro',new.id,'semana-encerrada:'||new.id::text||':'||
        coalesce(extract(epoch from new.closed_at)::bigint::text,
                 extract(epoch from now())::bigint::text));
  elsif new.close_choice='sabado'
        and old.close_choice is distinct from new.close_choice
        and not new.closed then
    perform public.notify_approved(null,'semana_encerrando','Semana encerrando',
      rotulo||' está encerrando: foi registrado que vai até sábado.',
      'quadro',new.id,'semana-encerrando:'||new.id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_week_change on public.weeks;
create trigger notifications_week_change after update on public.weeks
  for each row execute function public.notify_week_change();

-- Meta batida / faltam 200: o servidor recalcula (só em andamento ou
-- finalizado) e só cria para quem chamou. Uma vez por semana/meta.
create or replace function public.notify_my_goal(p_week_id uuid, p_kind text)
returns boolean language plpgsql security definer set search_path = public as $$
declare uid uuid:=auth.uid(); meta int; total bigint; falta bigint;
begin
  if uid is null or not public.is_approved()
     or p_kind not in ('meta_batida','meta_200') then return false; end if;
  select goal into meta from public.weeks where id=p_week_id;
  if meta is null or meta<=0 then return false; end if;
  select coalesce(sum(p.qty),0) into total
    from public.cuts c join public.packages p on p.cut_id=c.id and p.selected
   where c.week_id=p_week_id and c.status in ('andamento','finalizado');
  falta:=meta-total;
  if p_kind='meta_batida' and total>=meta then
    perform public.notify_insert(uid,'meta_batida','Meta batida 🎉',
      'Bateu a meta da semana com '||total::text||
      ' peças contando para a meta (corte em andamento ou finalizado).',
      'quadro',p_week_id,'meta-batida:'||p_week_id::text||':'||meta::text);
    return true;
  end if;
  if p_kind='meta_200' and total>0 and falta>0 and falta<=200 then
    perform public.notify_insert(uid,'meta_200','Quase lá 🎯',
      'Faltam '||falta::text||' peças para a meta de '||meta::text||
      '. Só conta corte em andamento ou finalizado; próximo da fila ainda não conta.',
      'quadro',p_week_id,'meta-200:'||p_week_id::text||':'||meta::text);
    return true;
  end if;
  return false;
end $$;
revoke all on function public.notify_my_goal(uuid,text) from public, anon;
grant execute on function public.notify_my_goal(uuid,text) to authenticated;

-- Semana encerrando na sexta/sábado, mesmo antes da escolha do gerente.
-- O servidor confere a semana atual (America/Sao_Paulo) e o dia.
create or replace function public.notify_my_week_closing(p_week_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare uid uuid:=auth.uid(); agora timestamp:=now() at time zone 'America/Sao_Paulo';
        w record; rotulo text;
begin
  if uid is null or not public.is_approved() then return false; end if;
  if extract(dow from agora) not in (5,6) then return false; end if;
  select * into w from public.weeks where id=p_week_id;
  if w.id is null or w.closed then return false; end if;
  if w.year<>extract(year from agora)::int
     or w.month<>extract(month from agora)::int
     or w.week_no<>least(4,ceil(extract(day from agora)/7.0)::int) then
    return false;
  end if;
  rotulo:='Semana '||w.week_no||' de '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[w.month]
    ||' '||w.year;
  perform public.notify_insert(uid,'semana_encerrando','Semana encerrando',
    rotulo||' está encerrando ('||
      case when extract(dow from agora)=5
           then 'sexta: encerra hoje ou vai até sábado, conforme o gerente registrar'
           else 'sábado: confira o fechamento no quadro' end||').',
    'quadro',p_week_id,'semana-encerrando:'||p_week_id::text);
  return true;
end $$;
revoke all on function public.notify_my_week_closing(uuid) from public, anon;
grant execute on function public.notify_my_week_closing(uuid) to authenticated;

-- Avisos recentes que já existiam antes do sininho (14 dias; semana
-- encerrada 30 dias), respeitando destinatário e sem avisar quem fez.
insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select p.id,'corte_novo','Corte novo: '||c.title,
       'Foi lançado um corte novo. Toque para ver os pacotes e o resto.',
       'notinha',c.id,'corte:'||c.id::text,c.created_at
from public.cuts c cross join public.profiles p
where c.created_at>=now()-interval '14 days'
  and (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
  and (c.created_by is null or p.id<>c.created_by)
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select p.id,'recado','Recado de '||coalesce(a.full_name,'equipe'),m.text,
       'recado',m.id,'recado:'||m.id::text,m.created_at
from public.messages m
left join public.profiles a on a.id=m.author_id
cross join public.profiles p
where m.created_at>=now()-interval '14 days'
  and (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
  and p.id<>m.author_id
  and (m.recipient_ids is null or p.id=any(m.recipient_ids))
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select p.id,'semana_encerrada','Semana encerrada',
       'Semana '||w.week_no||' foi encerrada e registrada no histórico.',
       'quadro',w.id,
       'semana-encerrada:'||w.id::text||':'||
         coalesce(extract(epoch from w.closed_at)::bigint::text,'antiga'),
       coalesce(w.closed_at,w.created_at)
from public.weeks w cross join public.profiles p
where w.closed and coalesce(w.closed_at,w.created_at)>=now()-interval '30 days'
  and (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
on conflict (user_id,dedupe_key) do nothing;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname='supabase_realtime' and schemaname='public'
                   and tablename='notifications') then
    execute 'alter publication supabase_realtime add table public.notifications';
  end if;
end $$;

-- ---------- Corte pronto com foto + próximo automático (2026-12-31) ----------
-- Foto salva no corte/histórico para a equipe ver. A IA só opina na tela;
-- quem conclui é a pessoa confirmando. Ao finalizar, o aplicativo passa o
-- próximo da fila para Em andamento; os dois avisos vão para o sininho.
alter table public.cuts add column if not exists finished_photo_data text
  check (finished_photo_data is null or
         (finished_photo_data like 'data:image/%' and char_length(finished_photo_data) <= 900000));
alter table public.cuts add column if not exists finished_photo_at timestamptz;
alter table public.cuts add column if not exists finished_by uuid
  references public.profiles(id);
alter table public.cuts add column if not exists finished_ai_summary text
  check (finished_ai_summary is null or char_length(finished_ai_summary) <= 1000);

-- Novos tipos no sininho (banco que já rodou a seção anterior).
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('corte_novo','corte_concluido','corte_andamento','recado',
    'resposta_recado','meta_batida','meta_200','semana_encerrando',
    'semana_encerrada','sugestao','conta'));

-- Quem confirmou e quando vêm do servidor, não da tela.
create or replace function public.cuts_finished_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.finished_photo_data is distinct from old.finished_photo_data
     and new.finished_photo_data is not null then
    new.finished_by := auth.uid();
    new.finished_photo_at := now();
  end if;
  return new;
end $$;
drop trigger if exists cuts_finished_guard_trg on public.cuts;
create trigger cuts_finished_guard_trg before update on public.cuts
  for each row execute function public.cuts_finished_guard();

-- Corte concluído e próximo em andamento avisam a equipe no sininho
-- (menos quem fez a ação). Vale também para finalizar/passar na mão.
create or replace function public.notify_cut_status_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare quem text;
begin
  if old.status is not distinct from new.status then return new; end if;
  select full_name into quem from public.profiles where id=auth.uid();
  if new.status='finalizado' then
    perform public.notify_approved(auth.uid(),'corte_concluido',
      'Corte concluído: '||new.title,
      coalesce(quem,'A equipe')||' confirmou este corte como concluído'||
        case when new.finished_photo_data is not null
             then ', com foto do corte pronto salva no histórico.'
             else '.' end,
      'notinha',new.id,'corte-concluido:'||new.id::text||':'||
        extract(epoch from now())::bigint::text);
  elsif old.status='proximo' and new.status='andamento' then
    perform public.notify_approved(auth.uid(),'corte_andamento',
      'Próximo corte em andamento: '||new.title,
      'Este corte saiu do Próximo da fila e agora está Em andamento.',
      'notinha',new.id,'corte-andamento:'||new.id::text||':'||
        extract(epoch from now())::bigint::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_cut_status_change on public.cuts;
create trigger notifications_cut_status_change after update of status on public.cuts
  for each row execute function public.notify_cut_status_change();

-- ---------- Versão 53: Patrões, semana destino, editar corte, passkey e auditoria (2026-12-31) ----------
-- RODAR ESTA SEÇÃO INTEIRA, do marcador acima até o fim do arquivo, no
-- SQL Editor do Supabase, ANTES de publicar o index.html versão 53.
-- Idempotente: pode rodar de novo sem apagar dados.
-- Passkey NÃO tem SQL: habilitar em Authentication > Passkeys no Dashboard
-- (passo a passo no README). Email/senha continua como reserva.

-- 1) Nova categoria exatamente "Patrões" na tela (valor interno: patroes).
alter table public.profiles drop constraint if exists profiles_category_check;
alter table public.profiles add constraint profiles_category_check
  check (category is null or category in ('gerente','costureiro','auxiliar','patroes'));

create or replace function public.is_patroes() returns boolean
language sql stable security definer set search_path = public as $$
  select public.my_status() = 'approved' and public.my_category() = 'patroes'
$$;
create or replace function public.can_send_message() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_manager() or public.is_patroes()
$$;
create or replace function public.can_change_goal() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_manager() or public.is_patroes()
$$;
revoke all on function public.is_patroes(), public.can_send_message(),
  public.can_change_goal() from public, anon;
grant execute on function public.is_patroes(), public.can_send_message(),
  public.can_change_goal() to authenticated;
-- is_manager() continua SÓ dono/gerente: é isso que barra Patrões em
-- cortes, pacotes, bônus, trava/fechamento e usuários no servidor.
-- can_see_bonus() continua SÓ dono/gerente/costureiro: Patrões e auxiliar
-- não leem cut_bonus nem app_settings.

-- 2) Perfil: só João muda status/categoria; consentimento só a própria
--    pessoa grava (inclusive versão nova das regras depois de uma antiga).
create or replace function public.profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.email := lower(trim(new.email));
    if new.email = 'joaopaulomarcelino60@gmail.com' then
      new.status := 'approved';
      if new.category is null then new.category := 'gerente'; end if;
    else
      new.status := 'pending';
      new.category := null;
    end if;
    return new;
  end if;
  new.id := old.id;
  new.email := old.email;
  new.created_at := old.created_at;
  -- Ninguém grava aceite por outra pessoa, nem o dono.
  if auth.uid() is distinct from old.id then
    new.consent_version := old.consent_version;
    new.consent_at := old.consent_at;
  end if;
  if lower(old.email) = 'joaopaulomarcelino60@gmail.com' then
    new.status := 'approved';
    if new.category is null then new.category := 'gerente'; end if;
  elsif not public.is_owner() then
    new.status := old.status;
    new.category := old.category;
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_trg on public.profiles;
create trigger profiles_guard_trg before insert or update on public.profiles
  for each row execute function public.profiles_guard();

-- 3) Termos aceitos: check só do dono em Usuários e da própria pessoa.
--    A equipe não lê mais as colunas de consentimento pela API comum.
revoke select on public.profiles from authenticated;
grant select (id, full_name, photo_data, status, category, created_at)
  on public.profiles to authenticated;
create or replace function public.my_consent_status()
returns table (consent_version text, consent_at timestamptz, termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.consent_version, p.consent_at, (p.consent_version = '2026-12-30')
  from public.profiles p
  where p.id = auth.uid()
$$;
revoke all on function public.my_consent_status() from public, anon;
grant execute on function public.my_consent_status() to authenticated;
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at, (p.consent_version = '2026-12-30')
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;

-- 4) Recado dos Patrões + botão rápido "O corte já está a caminho".
alter table public.messages add column if not exists kind text not null default 'recado';
alter table public.messages drop constraint if exists messages_kind_check;
alter table public.messages add constraint messages_kind_check
  check (kind in ('recado','corte_caminho'));
drop policy if exists msg_insert on public.messages;
create policy msg_insert on public.messages for insert
  with check (
    public.can_send_message() and author_id = auth.uid() and (
      -- Alerta rápido: só Patrões, para toda a equipe, texto exato.
      (kind = 'corte_caminho' and public.is_patroes()
       and recipient_ids is null and text = 'O corte já está a caminho')
      or
      (kind = 'recado' and (
        recipient_ids is null or (
          cardinality(recipient_ids) > 0
          and not exists (
            select 1 from unnest(recipient_ids) as rid
            left join public.profiles p on p.id = rid
            where p.id is null or p.status <> 'approved'
               or p.category not in ('gerente','costureiro','auxiliar','patroes')
               or rid = auth.uid()
          )
        )
      ))
    )
  );
drop policy if exists msg_delete on public.messages;
create policy msg_delete on public.messages for delete using (
  (public.is_manager() and (
    public.is_owner() or author_id = auth.uid()
    or recipient_ids is null or auth.uid() = any (recipient_ids)
  ))
  or (public.is_patroes() and author_id = auth.uid())
);
-- Leitura continua igual: selecionado só marcado/remetente; todos só aprovado.

-- Sininho ganha os tipos novos.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('corte_novo','corte_concluido','corte_andamento','recado',
    'corte_caminho','sugestao_pacotes','resposta_recado','meta_batida',
    'meta_200','semana_encerrando','semana_encerrada','sugestao','conta'));

create or replace function public.notify_message_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare autor text;
begin
  select full_name into autor from public.profiles where id=new.author_id;
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,
         case when new.kind='corte_caminho' then 'corte_caminho' else 'recado' end,
         case when new.kind='corte_caminho'
              then '🚚 O corte já está a caminho'
              else 'Recado de '||coalesce(autor,'equipe') end,
         new.text,'recado',new.id,'recado:'||new.id::text
  from public.profiles p
  where (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and p.id<>new.author_id
    and (new.recipient_ids is null or p.id=any(new.recipient_ids))
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_message_insert on public.messages;
create trigger notifications_message_insert after insert on public.messages
  for each row execute function public.notify_message_insert();

-- Categoria nova também no aviso de categoria definida.
create or replace function public.notify_profile_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare dono uuid;
begin
  select id into dono from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  if tg_op='INSERT' then
    if new.status='pending' and dono is not null and dono<>new.id then
      perform public.notify_insert(dono,'conta','Cadastro aguardando aprovação',
        new.full_name||' criou conta e aguarda aprovação e categoria.',
        'usuarios',new.id,'cadastro:'||new.id::text);
    end if;
    return new;
  end if;
  if old.status is distinct from new.status and new.status='approved' then
    perform public.notify_insert(new.id,'conta','Conta aprovada',
      'Sua conta foi aprovada. Você já pode usar o Smart Produções.',
      'quadro',new.id,'aprovado:'||new.id::text||':'||
        extract(epoch from now())::bigint::text);
  elsif old.category is distinct from new.category and new.category is not null
        and new.status='approved' then
    perform public.notify_insert(new.id,'conta','Categoria definida',
      'Sua categoria agora é '||
        case new.category when 'gerente' then 'gerente de produção'
                          when 'costureiro' then 'costureiro'
                          when 'patroes' then 'Patrões'
                          else 'auxiliar' end||'.',
      'quadro',new.id,'categoria:'||new.id::text||':'||new.category||':'||
        extract(epoch from now())::bigint::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_profile_change on public.profiles;
create trigger notifications_profile_change after insert or update on public.profiles
  for each row execute function public.notify_profile_change();

-- 5) Meta: Patrões mudam SÓ a meta, por função segura. Sem UPDATE geral em
--    weeks, eles não travam, não fecham e não mudam outra coisa da semana.
create or replace function public.set_week_goal(p_week_id uuid, p_goal int)
returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not public.can_change_goal() then
    raise exception 'sem permissão para mudar a meta';
  end if;
  if p_goal is null or p_goal <= 0 or p_goal > 1000000 then
    raise exception 'meta inválida';
  end if;
  update public.weeks set goal = p_goal where id = p_week_id;
  if not found then raise exception 'semana não encontrada'; end if;
  return true;
end $$;
revoke all on function public.set_week_goal(uuid,int) from public, anon;
grant execute on function public.set_week_goal(uuid,int) to authenticated;

-- Reafirma no servidor: cortes/pacotes/bônus/semana só gerente/dono escrevem.
drop policy if exists weeks_update on public.weeks;
create policy weeks_update on public.weeks for update
  using (public.is_manager()) with check (public.is_manager());
drop policy if exists cuts_insert on public.cuts;
create policy cuts_insert on public.cuts for insert with check (
  public.is_manager() and created_by = auth.uid()
  and (public.is_owner() or not exists
       (select 1 from public.weeks w where w.id = week_id and w.locked))
);
drop policy if exists cuts_update on public.cuts;
create policy cuts_update on public.cuts for update
  using (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)));
drop policy if exists cuts_delete on public.cuts;
create policy cuts_delete on public.cuts for delete
  using (public.is_manager() and (public.is_owner() or not exists
         (select 1 from public.weeks w where w.id = week_id and w.locked)));
drop policy if exists packages_write on public.packages;
create policy packages_write on public.packages for all
  using (public.is_manager() and (public.is_owner() or not exists
    (select 1 from public.cuts c join public.weeks w on w.id = c.week_id
      where c.id = cut_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists
    (select 1 from public.cuts c join public.weeks w on w.id = c.week_id
      where c.id = cut_id and w.locked)));
drop policy if exists bonus_select on public.cut_bonus;
create policy bonus_select on public.cut_bonus for select
  using (public.can_see_bonus());
drop policy if exists bonus_write on public.cut_bonus;
create policy bonus_write on public.cut_bonus for all
  using (public.is_manager()) with check (public.is_manager());
drop policy if exists app_settings_select on public.app_settings;
create policy app_settings_select on public.app_settings for select
  using (public.can_see_bonus());
drop policy if exists app_settings_write on public.app_settings;
create policy app_settings_write on public.app_settings for all
  using (public.is_manager()) with check (public.is_manager());

-- 6) Editar corte transacional: nome/código + pacotes (tamanho par 34-48,
--    quantidade, marcar/desmarcar, adicionar/remover). Ou salva tudo, ou
--    não salva nada. Semana travada: só o dono.
create or replace function public.update_cut_with_packages(
  p_cut_id uuid, p_title text, p_packages jsonb)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_week uuid; v_locked boolean; item jsonb; v_id uuid;
  v_size int; v_qty int; v_selected boolean; v_ids uuid[] := '{}';
begin
  if not public.is_manager() then
    raise exception 'só o administrador e o gerente de produção editam corte';
  end if;
  if p_title is null or char_length(trim(p_title)) not between 1 and 120 then
    raise exception 'nome do corte inválido';
  end if;
  if p_packages is null or jsonb_typeof(p_packages) <> 'array'
     or jsonb_array_length(p_packages) not between 1 and 100 then
    raise exception 'deixe pelo menos um pacote';
  end if;
  select c.week_id, w.locked into v_week, v_locked
    from public.cuts c join public.weeks w on w.id = c.week_id
   where c.id = p_cut_id
   for update of c;
  if v_week is null then raise exception 'corte não encontrado'; end if;
  if v_locked and not public.is_owner() then
    raise exception 'semana travada: só o João (administrador) edita corte nela';
  end if;
  for item in select * from jsonb_array_elements(p_packages) loop
    v_size := (item->>'size')::int;
    v_qty := (item->>'qty')::int;
    v_selected := coalesce((item->>'selected')::boolean, true);
    if v_size is null or v_size not in (34,36,38,40,42,44,46,48) then
      raise exception 'tamanho precisa ser par, de 34 a 48';
    end if;
    if v_qty is null or v_qty not between 1 and 100000 then
      raise exception 'quantidade de cada pacote precisa ser de 1 a 100000';
    end if;
    if item->>'id' is not null and item->>'id' <> '' then
      v_id := (item->>'id')::uuid;
      if v_id = any (v_ids) then raise exception 'pacote repetido na edição'; end if;
      if not exists (select 1 from public.packages
                      where id = v_id and cut_id = p_cut_id) then
        raise exception 'pacote não pertence a este corte';
      end if;
      v_ids := v_ids || v_id;
    end if;
  end loop;
  update public.cuts set title = trim(p_title) where id = p_cut_id;
  delete from public.packages
   where cut_id = p_cut_id and not (id = any (v_ids));
  for item in select * from jsonb_array_elements(p_packages) loop
    v_size := (item->>'size')::int;
    v_qty := (item->>'qty')::int;
    v_selected := coalesce((item->>'selected')::boolean, true);
    if item->>'id' is not null and item->>'id' <> '' then
      update public.packages
         set size = v_size, qty = v_qty, selected = v_selected
       where id = (item->>'id')::uuid and cut_id = p_cut_id;
    else
      insert into public.packages (cut_id, size, qty, selected)
      values (p_cut_id, v_size, v_qty, v_selected);
    end if;
  end loop;
  return true;
end $$;
revoke all on function public.update_cut_with_packages(uuid,text,jsonb)
  from public, anon;
grant execute on function public.update_cut_with_packages(uuid,text,jsonb)
  to authenticated;

-- 7) Sugestão de pacotes dos Patrões: inteiro, metade (arredonda para
--    baixo; resto maior) ou quantidade escolhida. NÃO muda a seleção real.
--    Gerente/dono aceita (aplica e preserva o resto) ou recusa (não muda).
create table if not exists public.package_suggestions (
  id uuid primary key default gen_random_uuid(),
  cut_id uuid not null references public.cuts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  author_name text not null default '',
  cut_title text not null default '',
  status text not null default 'pending'
    check (status in ('pending','accepted','rejected')),
  items jsonb not null default '[]'::jsonb,
  decided_by uuid references public.profiles(id),
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists idx_package_suggestions_status_time
  on public.package_suggestions (status, created_at desc);
create index if not exists idx_package_suggestions_author_time
  on public.package_suggestions (author_id, created_at desc);
alter table public.package_suggestions enable row level security;
revoke all on public.package_suggestions from public, anon, authenticated;
grant select, insert on public.package_suggestions to authenticated;
drop policy if exists package_suggestions_select on public.package_suggestions;
create policy package_suggestions_select on public.package_suggestions
  for select using (
    public.is_manager()
    or (public.is_patroes() and author_id = auth.uid())
  );
drop policy if exists package_suggestions_insert on public.package_suggestions;
create policy package_suggestions_insert on public.package_suggestions
  for insert with check (
    public.is_patroes() and author_id = auth.uid() and status = 'pending'
  );
-- Sem UPDATE/DELETE direto: decidir só pela função segura abaixo.

create or replace function public.package_suggestions_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_status text; v_title text; item jsonb; v_pkg record;
  v_mode text; v_suggested int; v_normalized jsonb := '[]'::jsonb;
  v_seen uuid[] := '{}';
begin
  if not public.is_patroes() then
    raise exception 'só quem está na categoria Patrões sugere pacotes';
  end if;
  new.author_id := auth.uid();
  new.status := 'pending';
  new.decided_by := null;
  new.decided_at := null;
  select c.status, c.title into v_status, v_title
    from public.cuts c where c.id = new.cut_id;
  if v_title is null then raise exception 'corte não encontrado'; end if;
  if v_status not in ('andamento','proximo') then
    raise exception 'só dá para sugerir pacote de corte em andamento ou próximo da fila';
  end if;
  select full_name into new.author_name
    from public.profiles where id = new.author_id;
  new.cut_title := v_title;
  if new.items is null or jsonb_typeof(new.items) <> 'array'
     or jsonb_array_length(new.items) not between 1 and 50 then
    raise exception 'marque pelo menos um pacote';
  end if;
  for item in select * from jsonb_array_elements(new.items) loop
    select p.id, p.size, p.qty into v_pkg
      from public.packages p
     where p.id = (item->>'package_id')::uuid and p.cut_id = new.cut_id;
    if v_pkg.id is null then
      raise exception 'pacote não pertence a este corte';
    end if;
    if v_pkg.id = any (v_seen) then
      raise exception 'pacote repetido na sugestão';
    end if;
    v_seen := v_seen || v_pkg.id;
    v_mode := item->>'mode';
    if v_mode = 'inteiro' then
      v_suggested := v_pkg.qty;
    elsif v_mode = 'metade' then
      if v_pkg.qty < 2 then
        raise exception 'pacote de 1 peça não tem metade';
      end if;
      v_suggested := floor(v_pkg.qty / 2.0)::int;
    elsif v_mode = 'quantidade' then
      v_suggested := (item->>'suggested_qty')::int;
      if v_suggested is null or v_suggested not between 1 and v_pkg.qty then
        raise exception 'quantidade sugerida fora do pacote';
      end if;
    else
      raise exception 'escolha inteiro, metade ou outra quantidade';
    end if;
    v_normalized := v_normalized || jsonb_build_array(jsonb_build_object(
      'package_id', v_pkg.id,
      'size', v_pkg.size,
      'mode', v_mode,
      'original_qty', v_pkg.qty,
      'suggested_qty', v_suggested,
      'remainder_qty', v_pkg.qty - v_suggested
    ));
  end loop;
  new.items := v_normalized;
  return new;
end $$;
drop trigger if exists package_suggestions_guard_trg on public.package_suggestions;
create trigger package_suggestions_guard_trg
  before insert on public.package_suggestions
  for each row execute function public.package_suggestions_guard();

create or replace function public.notify_package_suggestion_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'sugestao_pacotes','Sugestão de pacotes dos Patrões',
         coalesce(new.author_name,'Patrões')||' sugeriu pacotes em "'||
         new.cut_title||'". Toque para aceitar ou recusar.',
         'recado',new.id,'sugestao-pacotes:'||new.id::text
  from public.profiles p
  where (lower(p.email)='joaopaulomarcelino60@gmail.com'
         or (p.status='approved' and p.category='gerente'))
    and p.id<>new.author_id
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_package_suggestion_insert
  on public.package_suggestions;
create trigger notifications_package_suggestion_insert
  after insert on public.package_suggestions
  for each row execute function public.notify_package_suggestion_insert();

create or replace function public.decide_package_suggestion(
  p_suggestion_id uuid, p_accept boolean)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  sug record; item jsonb; v_pkg record; v_locked boolean;
  v_suggested int;
begin
  if not public.is_manager() then
    raise exception 'só o administrador e o gerente de produção decidem sugestão de pacotes';
  end if;
  select * into sug from public.package_suggestions
   where id = p_suggestion_id for update;
  if sug.id is null then raise exception 'sugestão não encontrada'; end if;
  if sug.status <> 'pending' then
    raise exception 'essa sugestão já foi decidida';
  end if;
  select w.locked into v_locked
    from public.cuts c join public.weeks w on w.id = c.week_id
   where c.id = sug.cut_id;
  if v_locked and not public.is_owner() then
    raise exception 'semana travada: só o João (administrador) decide nela';
  end if;
  if p_accept then
    for item in select * from jsonb_array_elements(sug.items) loop
      select p.id, p.size, p.qty into v_pkg
        from public.packages p
       where p.id = (item->>'package_id')::uuid and p.cut_id = sug.cut_id
       for update;
      if v_pkg.id is null then
        raise exception 'pacote da sugestão não existe mais; recuse e peça nova sugestão';
      end if;
      v_suggested := (item->>'suggested_qty')::int;
      if v_pkg.qty <> (item->>'original_qty')::int
         or v_suggested is null or v_suggested not between 1 and v_pkg.qty then
        raise exception 'o pacote mudou depois da sugestão; recuse e peça nova sugestão';
      end if;
      if v_suggested = v_pkg.qty then
        update public.packages set selected = true where id = v_pkg.id;
      else
        update public.packages
           set qty = v_suggested, selected = true
         where id = v_pkg.id;
        insert into public.packages (cut_id, size, qty, selected)
        values (sug.cut_id, v_pkg.size, v_pkg.qty - v_suggested, false);
      end if;
    end loop;
  end if;
  update public.package_suggestions
     set status = case when p_accept then 'accepted' else 'rejected' end,
         decided_by = auth.uid(), decided_at = now()
   where id = p_suggestion_id;
  perform public.notify_insert(sug.author_id,'sugestao_pacotes',
    case when p_accept then 'Sugestão de pacotes aceita ✓'
         else 'Sugestão de pacotes recusada' end,
    case when p_accept
         then 'Sua sugestão em "'||sug.cut_title||'" foi aceita e aplicada. O resto ficou preservado.'
         else 'Sua sugestão em "'||sug.cut_title||'" foi recusada. A seleção real não mudou.' end,
    'recado',sug.id,'sugestao-pacotes-decidida:'||sug.id::text);
  return true;
end $$;
revoke all on function public.decide_package_suggestion(uuid,boolean)
  from public, anon;
grant execute on function public.decide_package_suggestion(uuid,boolean)
  to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname='supabase_realtime' and schemaname='public'
                   and tablename='package_suggestions') then
    execute 'alter publication supabase_realtime add table public.package_suggestions';
  end if;
end $$;

-- 8) Histórico/auditoria por perfil: SÓ o João vê, em Usuários.
--    Quem alterou o quê/quando, antes/depois: meta, corte nome/status/semana,
--    pacote marcar/desmarcar/quantidade/adicionar/remover, bônus pessoas/valor,
--    recado, sugestão de pacotes/aceite, perfil/categoria/bloqueio/aprovação
--    e aceite dos termos. Ganho privado/valor por peça NÃO entra (sem gatilho
--    em private_settings). Usuário não insere, não edita e não apaga:
--    só gatilhos do servidor gravam. Retenção: 180 dias.
create table if not exists public.audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid,
  actor_name text not null default 'Sistema',
  target_user_id uuid,
  action text not null,
  entity_type text not null,
  entity_id text,
  summary text not null,
  before_data jsonb not null default '{}'::jsonb,
  after_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_audit_created
  on public.audit_log (created_at desc);
create index if not exists idx_audit_actor_time
  on public.audit_log (actor_id, created_at desc);
create index if not exists idx_audit_target_time
  on public.audit_log (target_user_id, created_at desc);
alter table public.audit_log enable row level security;
revoke all on public.audit_log from public, anon, authenticated;
grant select on public.audit_log to authenticated;
drop policy if exists audit_log_select on public.audit_log;
create policy audit_log_select on public.audit_log for select
  using (public.is_owner());
-- Sem policy de insert/update/delete: imutável para usuários.

create or replace function public.prune_audit_log() returns int
language plpgsql security definer set search_path = public as $$
declare apagados int;
begin
  if not public.is_owner() then return 0; end if;
  delete from public.audit_log
   where created_at < now() - interval '180 days';
  get diagnostics apagados = row_count;
  return apagados;
end $$;
revoke all on function public.prune_audit_log() from public, anon;
grant execute on function public.prune_audit_log() to authenticated;

create or replace function public.audit_category_label(p_category text)
returns text language sql immutable set search_path = public as $$
  select case p_category
    when 'gerente' then 'Gerente de produção'
    when 'costureiro' then 'Costureiro'
    when 'auxiliar' then 'Auxiliar'
    when 'patroes' then 'Patrões'
    else coalesce(p_category,'sem categoria') end
$$;
revoke all on function public.audit_category_label(text)
  from public, anon, authenticated;

create or replace function public.audit_week_label(p_week_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'Semana '||w.week_no||' '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[w.month]
    ||' '||w.year
  from public.weeks w where w.id = p_week_id
$$;
revoke all on function public.audit_week_label(uuid)
  from public, anon, authenticated;

create or replace function public.audit_event(
  p_actor uuid, p_target uuid, p_action text, p_entity text,
  p_entity_id text, p_summary text, p_before jsonb, p_after jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  select full_name into v_name from public.profiles where id = p_actor;
  insert into public.audit_log
    (actor_id,actor_name,target_user_id,action,entity_type,entity_id,
     summary,before_data,after_data)
  values (p_actor,coalesce(v_name,'Sistema'),p_target,p_action,p_entity,
          p_entity_id,left(p_summary,500),
          coalesce(p_before,'{}'::jsonb),coalesce(p_after,'{}'::jsonb));
  -- Retenção de 180 dias também anda sozinha, de vez em quando.
  if random() < 0.02 then
    delete from public.audit_log
     where created_at < now() - interval '180 days';
  end if;
end $$;
revoke all on function public.audit_event(uuid,uuid,text,text,text,text,jsonb,jsonb)
  from public, anon, authenticated;

-- Perfil / categoria / bloqueio / aprovação / aceite dos termos.
create or replace function public.audit_profiles() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_actor uuid := coalesce(auth.uid(), new.id); v_summary text;
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(v_actor,new.id,'perfil_criado','perfil',
      new.id::text,'Criou conta: '||new.full_name,
      '{}'::jsonb,
      jsonb_build_object('nome',new.full_name,'status',new.status,
        'categoria',public.audit_category_label(new.category),
        'termos_aceitos',new.consent_version='2026-12-30'));
    return new;
  end if;
  if old.full_name is not distinct from new.full_name
     and old.status is not distinct from new.status
     and old.category is not distinct from new.category
     and old.consent_version is not distinct from new.consent_version
     and old.photo_data is not distinct from new.photo_data then
    return new;
  end if;
  v_summary := case
    when old.consent_version is distinct from new.consent_version
         and new.consent_version='2026-12-30'
      then 'Aceitou privacidade e regras de uso: '||new.full_name
    when old.status is distinct from new.status and new.status='approved'
      then 'Aprovou/desbloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='blocked'
      then 'Bloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='rejected'
      then 'Recusou cadastro: '||new.full_name
    when old.category is distinct from new.category
      then 'Mudou categoria de '||new.full_name||' para '||
           public.audit_category_label(new.category)
    when old.full_name is distinct from new.full_name
      then 'Mudou nome do perfil: '||new.full_name
    else 'Alterou perfil: '||new.full_name end;
  perform public.audit_event(v_actor,new.id,'perfil_alterado','perfil',
    new.id::text,v_summary,
    jsonb_build_object('nome',old.full_name,'status',old.status,
      'categoria',public.audit_category_label(old.category),
      'termos_aceitos',old.consent_version='2026-12-30'),
    jsonb_build_object('nome',new.full_name,'status',new.status,
      'categoria',public.audit_category_label(new.category),
      'termos_aceitos',new.consent_version='2026-12-30'));
  return new;
end $$;
drop trigger if exists audit_profiles_trg on public.profiles;
create trigger audit_profiles_trg after insert or update on public.profiles
  for each row execute function public.audit_profiles();

-- Semana / meta / trava / fechamento.
create or replace function public.audit_weeks() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_label text;
begin
  v_label := 'Semana '||new.week_no||' '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[new.month]
    ||' '||new.year;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'semana_criada','semana',
      new.id::text,'Criou '||v_label,'{}'::jsonb,
      jsonb_build_object('semana',v_label,'meta',new.goal));
    return new;
  end if;
  if old.goal is not distinct from new.goal
     and old.locked is not distinct from new.locked
     and old.closed is not distinct from new.closed
     and old.close_choice is not distinct from new.close_choice then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,
    case when old.goal is distinct from new.goal then 'meta_alterada'
         else 'semana_alterada' end,
    'semana',new.id::text,
    case when old.goal is distinct from new.goal
         then 'Alterou a meta de '||v_label||' para '||new.goal::text||' peças'
         else 'Alterou '||v_label end,
    jsonb_build_object('semana',v_label,'meta',old.goal,
      'travada',old.locked,'fechada',old.closed,
      'escolha_fechamento',old.close_choice),
    jsonb_build_object('semana',v_label,'meta',new.goal,
      'travada',new.locked,'fechada',new.closed,
      'escolha_fechamento',new.close_choice));
  return new;
end $$;
drop trigger if exists audit_weeks_trg on public.weeks;
create trigger audit_weeks_trg after insert or update on public.weeks
  for each row execute function public.audit_weeks();

-- Corte: lançar, nome, status, semana, ordem, concluir, remover.
create or replace function public.audit_cuts() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(coalesce(auth.uid(),new.created_by),null,
      'corte_lancado','corte',new.id::text,
      'Lançou corte "'||new.title||'" em '||
        coalesce(public.audit_week_label(new.week_id),'semana'),
      '{}'::jsonb,
      jsonb_build_object('corte',new.title,'status',new.status,
        'semana',public.audit_week_label(new.week_id)));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'corte_removido','corte',
      old.id::text,'Removeu corte "'||old.title||'"',
      jsonb_build_object('corte',old.title,'status',old.status,
        'semana',public.audit_week_label(old.week_id)),
      '{}'::jsonb);
    return old;
  end if;
  if old.title is not distinct from new.title
     and old.status is not distinct from new.status
     and old.week_id is not distinct from new.week_id
     and old.ordem is not distinct from new.ordem
     and old.finished_photo_at is not distinct from new.finished_photo_at then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'corte_alterado','corte',
    new.id::text,
    case when old.week_id is distinct from new.week_id
         then 'Moveu corte "'||new.title||'" para '||
              coalesce(public.audit_week_label(new.week_id),'outra semana')
         when old.status is distinct from new.status
         then 'Mudou status de "'||new.title||'" para '||new.status
         when old.title is distinct from new.title
         then 'Renomeou corte para "'||new.title||'"'
         else 'Alterou corte "'||new.title||'"' end,
    jsonb_build_object('corte',old.title,'status',old.status,
      'semana',public.audit_week_label(old.week_id),'ordem',old.ordem),
    jsonb_build_object('corte',new.title,'status',new.status,
      'semana',public.audit_week_label(new.week_id),'ordem',new.ordem));
  return new;
end $$;
drop trigger if exists audit_cuts_trg on public.cuts;
create trigger audit_cuts_trg after insert or update or delete on public.cuts
  for each row execute function public.audit_cuts();

-- Pacote: adicionar, marcar/desmarcar, quantidade, tamanho, remover.
create or replace function public.audit_packages() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_title text; v_cut uuid;
begin
  v_cut := case when tg_op='DELETE' then old.cut_id else new.cut_id end;
  select title into v_title from public.cuts where id = v_cut;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'pacote_adicionado','pacote',
      new.id::text,
      'Adicionou pacote tam. '||new.size||' com '||new.qty||
        ' peças em "'||coalesce(v_title,'corte')||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',v_title,'tamanho',new.size,
        'quantidade',new.qty,'selecionado',new.selected));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'pacote_removido','pacote',
      old.id::text,
      'Removeu pacote tam. '||old.size||' com '||old.qty||
        ' peças de "'||coalesce(v_title,'corte')||'"',
      jsonb_build_object('corte',v_title,'tamanho',old.size,
        'quantidade',old.qty,'selecionado',old.selected),
      '{}'::jsonb);
    return old;
  end if;
  if old.size is not distinct from new.size
     and old.qty is not distinct from new.qty
     and old.selected is not distinct from new.selected then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'pacote_alterado','pacote',
    new.id::text,
    case when old.selected is distinct from new.selected and new.selected
         then 'Marcou pacote tam. '||new.size||' ('||new.qty||
              ' peças) em "'||coalesce(v_title,'corte')||'"'
         when old.selected is distinct from new.selected
         then 'Desmarcou pacote tam. '||new.size||' ('||new.qty||
              ' peças) em "'||coalesce(v_title,'corte')||'"'
         when old.qty is distinct from new.qty
         then 'Mudou quantidade do pacote tam. '||new.size||' para '||
              new.qty||' peças em "'||coalesce(v_title,'corte')||'"'
         else 'Alterou pacote em "'||coalesce(v_title,'corte')||'"' end,
    jsonb_build_object('corte',v_title,'tamanho',old.size,
      'quantidade',old.qty,'selecionado',old.selected),
    jsonb_build_object('corte',v_title,'tamanho',new.size,
      'quantidade',new.qty,'selecionado',new.selected));
  return new;
end $$;
drop trigger if exists audit_packages_trg on public.packages;
create trigger audit_packages_trg
  after insert or update or delete on public.packages
  for each row execute function public.audit_packages();

-- Bônus do corte e bônus padrão: valor/pessoas, sem ganho privado.
create or replace function public.audit_cut_bonus() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_title text; v_cut uuid;
begin
  v_cut := case when tg_op='DELETE' then old.cut_id else new.cut_id end;
  select title into v_title from public.cuts where id = v_cut;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'bonus_definido','bonus',
      new.cut_id::text,
      'Definiu bônus de "'||coalesce(v_title,'corte')||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',v_title,
        'bonus_por_peca',new.bonus_per_piece,'pessoas',new.people));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'bonus_removido','bonus',
      old.cut_id::text,
      'Removeu bônus de "'||coalesce(v_title,'corte')||'"',
      jsonb_build_object('corte',v_title,
        'bonus_por_peca',old.bonus_per_piece,'pessoas',old.people),
      '{}'::jsonb);
    return old;
  end if;
  if old.bonus_per_piece is not distinct from new.bonus_per_piece
     and old.people is not distinct from new.people then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'bonus_alterado','bonus',
    new.cut_id::text,
    'Alterou bônus de "'||coalesce(v_title,'corte')||'"',
    jsonb_build_object('corte',v_title,
      'bonus_por_peca',old.bonus_per_piece,'pessoas',old.people),
    jsonb_build_object('corte',v_title,
      'bonus_por_peca',new.bonus_per_piece,'pessoas',new.people));
  return new;
end $$;
drop trigger if exists audit_cut_bonus_trg on public.cut_bonus;
create trigger audit_cut_bonus_trg
  after insert or update or delete on public.cut_bonus
  for each row execute function public.audit_cut_bonus();

create or replace function public.audit_app_settings() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.bonus_per_piece is not distinct from new.bonus_per_piece
     and old.people is not distinct from new.people then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'bonus_padrao_alterado','bonus',
    'padrao','Alterou o bônus padrão',
    jsonb_build_object('bonus_por_peca',old.bonus_per_piece,
      'pessoas',old.people),
    jsonb_build_object('bonus_por_peca',new.bonus_per_piece,
      'pessoas',new.people));
  return new;
end $$;
drop trigger if exists audit_app_settings_trg on public.app_settings;
create trigger audit_app_settings_trg after update on public.app_settings
  for each row execute function public.audit_app_settings();

-- Recado (inclusive alerta dos Patrões) e sugestão do aplicativo.
create or replace function public.audit_messages() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(new.author_id,null,'recado_enviado','recado',
      new.id::text,
      case when new.kind='corte_caminho'
           then 'Enviou alerta: O corte já está a caminho'
           else 'Enviou recado para a equipe' end,
      '{}'::jsonb,
      jsonb_build_object('tipo',new.kind,'texto',left(new.text,500),
        'destinatarios',case when new.recipient_ids is null
                             then 'todos'
                             else cardinality(new.recipient_ids)::text||
                                  ' pessoa(s)' end));
    return new;
  end if;
  perform public.audit_event(auth.uid(),old.author_id,'recado_apagado','recado',
    old.id::text,'Apagou recado',
    jsonb_build_object('tipo',old.kind,'texto',left(old.text,500)),
    '{}'::jsonb);
  return old;
end $$;
drop trigger if exists audit_messages_trg on public.messages;
create trigger audit_messages_trg after insert or delete on public.messages
  for each row execute function public.audit_messages();

create or replace function public.audit_suggestions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.audit_event(new.user_id,null,'sugestao_enviada','sugestao',
    new.id::text,'Enviou sugestão pelo aplicativo',
    '{}'::jsonb,jsonb_build_object('texto',left(new.text,300)));
  return new;
end $$;
drop trigger if exists audit_suggestions_trg on public.suggestions;
create trigger audit_suggestions_trg after insert on public.suggestions
  for each row execute function public.audit_suggestions();

-- Sugestão de pacotes: envio e decisão (aceitar/recusar).
create or replace function public.audit_package_suggestions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(new.author_id,new.author_id,
      'sugestao_pacotes_enviada','sugestao_pacotes',new.id::text,
      'Sugeriu pacotes em "'||new.cut_title||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',new.cut_title,'status',new.status,
        'itens',new.items));
    return new;
  end if;
  if old.status is not distinct from new.status then return new; end if;
  perform public.audit_event(auth.uid(),new.author_id,
    case when new.status='accepted'
         then 'sugestao_pacotes_aceita' else 'sugestao_pacotes_recusada' end,
    'sugestao_pacotes',new.id::text,
    case when new.status='accepted'
         then 'Aceitou sugestão de pacotes em "'||new.cut_title||'"'
         else 'Recusou sugestão de pacotes em "'||new.cut_title||'"' end,
    jsonb_build_object('corte',new.cut_title,'status',old.status,
      'itens',old.items),
    jsonb_build_object('corte',new.cut_title,'status',new.status,
      'itens',new.items));
  return new;
end $$;
drop trigger if exists audit_package_suggestions_trg
  on public.package_suggestions;
create trigger audit_package_suggestions_trg
  after insert or update on public.package_suggestions
  for each row execute function public.audit_package_suggestions();
-- Fim da seção da versão 53.

-- ---------- Versão 60: sininho do dono (2026-12-31) ----------
-- RODAR ESTA SEÇÃO INTEIRA, do marcador acima até o fim do arquivo, no
-- SQL Editor do Supabase, ANTES de publicar o index.html versão 60.
-- Causa do dono sem avisos: os gatilhos excluíam quem fez a ação. Como o
-- João lança corte/manda recado/muda status, a equipe recebia e ele não.
-- Agora o dono recebe cópia dos avisos gerais mesmo sendo o autor.
-- Privacidade preservada: recado selecionado sem marcar o dono continua
-- sem chegar ao dono; sugestão/cadastro do próprio dono não gera autoaviso.
create or replace function public.owner_profile_id() returns uuid
language sql stable security definer set search_path = public as $$
  select id from public.profiles
  where lower(email)='joaopaulomarcelino60@gmail.com' limit 1
$$;
revoke all on function public.owner_profile_id() from public, anon, authenticated;

create or replace function public.notify_approved(
  p_except uuid, p_kind text, p_title text, p_body text,
  p_tab text, p_target uuid, p_dedupe text)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,p_kind,left(p_title,160),left(p_body,700),p_tab,p_target,left(p_dedupe,240)
  from public.profiles p
  where (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and (p_except is null or p.id<>p_except
         or lower(p.email)='joaopaulomarcelino60@gmail.com')
  on conflict (user_id,dedupe_key) do nothing;
end $$;
revoke all on function public.notify_approved(uuid,text,text,text,text,uuid,text)
  from public, anon, authenticated;

create or replace function public.notify_message_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare autor text;
begin
  select full_name into autor from public.profiles where id=new.author_id;
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,
         case when new.kind='corte_caminho' then 'corte_caminho' else 'recado' end,
         case when new.kind='corte_caminho'
              then '🚚 O corte já está a caminho'
              else 'Recado de '||coalesce(autor,'equipe') end,
         new.text,'recado',new.id,'recado:'||new.id::text
  from public.profiles p
  where (p.status='approved' or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and (new.recipient_ids is null or p.id=any(new.recipient_ids))
    and (p.id<>new.author_id
         or (new.recipient_ids is null
             and lower(p.email)='joaopaulomarcelino60@gmail.com'))
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_message_insert on public.messages;
create trigger notifications_message_insert after insert on public.messages
  for each row execute function public.notify_message_insert();

-- Resposta rápida também chega ao dono mesmo se ele respondeu/é o autor.
create or replace function public.notify_reply_change() returns trigger
language plpgsql security definer set search_path = public as $$
declare quem text; rotulo text; autor uuid; dono uuid;
begin
  if tg_op='UPDATE' and new.response is not distinct from old.response then
    return new;
  end if;
  select full_name into quem from public.profiles where id=new.user_id;
  select author_id into autor from public.messages where id=new.message_id;
  dono:=public.owner_profile_id();
  rotulo:=case new.response when 'ok' then 'OK'
                            when 'entendi' then 'Entendi'
                            when 'a_caminho' then 'Já estou a caminho'
                            else 'Já terminei' end;
  perform public.notify_insert(autor,'resposta_recado','Resposta no recado',
    coalesce(quem,'Alguém')||' respondeu: '||rotulo,'recado',new.message_id,
    'resposta:'||new.message_id::text||':'||new.user_id::text||':'||new.response||':'||
      extract(epoch from new.updated_at)::bigint::text);
  if dono is not null and dono is distinct from autor then
    perform public.notify_insert(dono,'resposta_recado','Resposta no recado',
      coalesce(quem,'Alguém')||' respondeu: '||rotulo,'recado',new.message_id,
      'resposta:'||new.message_id::text||':'||new.user_id::text||':'||new.response||':'||
        extract(epoch from new.updated_at)::bigint::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_reply_change on public.message_replies;
create trigger notifications_reply_change after insert or update on public.message_replies
  for each row execute function public.notify_reply_change();

-- Recuperação única dos avisos recentes do dono que faltaram (inclusive
-- cadastros aguardando e sugestões, que o backfill antigo não cobria).
-- O marcador impede ressuscitar aviso apagado se a seção rodar de novo.
create table if not exists public.notification_backfill_runs (
  id text primary key, created_at timestamptz not null default now());
alter table public.notification_backfill_runs enable row level security;
revoke all on public.notification_backfill_runs from public, anon, authenticated;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select dono.id,'corte_novo','Corte novo: '||c.title,
       'Foi lançado um corte novo. Toque para ver os pacotes e o resto.',
       'notinha',c.id,'corte:'||c.id::text,c.created_at
from public.cuts c
cross join public.profiles dono
where lower(dono.email)='joaopaulomarcelino60@gmail.com'
  and c.created_at>=now()-interval '14 days'
  and not exists (select 1 from public.notification_backfill_runs b where b.id='v60-owner')
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select dono.id,
       case when m.kind='corte_caminho' then 'corte_caminho' else 'recado' end,
       case when m.kind='corte_caminho' then '🚚 O corte já está a caminho'
            else 'Recado de '||coalesce(a.full_name,'equipe') end,
       m.text,'recado',m.id,'recado:'||m.id::text,m.created_at
from public.messages m
left join public.profiles a on a.id=m.author_id
cross join public.profiles dono
where lower(dono.email)='joaopaulomarcelino60@gmail.com'
  and m.created_at>=now()-interval '14 days'
  and (m.recipient_ids is null or dono.id=any(m.recipient_ids))
  and not exists (select 1 from public.notification_backfill_runs b where b.id='v60-owner')
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select dono.id,'conta','Cadastro aguardando aprovação',
       p.full_name||' criou conta e aguarda aprovação e categoria.',
       'usuarios',p.id,'cadastro:'||p.id::text,p.created_at
from public.profiles p
cross join public.profiles dono
where lower(dono.email)='joaopaulomarcelino60@gmail.com'
  and p.status='pending' and p.id<>dono.id
  and not exists (select 1 from public.notification_backfill_runs b where b.id='v60-owner')
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select dono.id,'sugestao','Sugestão nova',
       s.name||' enviou uma sugestão. Toque para ler.',
       'sugestao',s.id,'sugestao:'||s.id::text,s.created_at
from public.suggestions s
cross join public.profiles dono
where lower(dono.email)='joaopaulomarcelino@gmail.com'
  and s.user_id<>dono.id and s.created_at>=now()-interval '30 days'
  and not exists (select 1 from public.notification_backfill_runs b where b.id='v60-owner')
on conflict (user_id,dedupe_key) do nothing;

insert into public.notifications
  (user_id,kind,title,body,target_tab,target_id,dedupe_key,created_at)
select dono.id,'sugestao_pacotes','Sugestão de pacotes dos Patrões',
       coalesce(ps.author_name,'Patrões')||' sugeriu pacotes em "'||
       ps.cut_title||'". Toque para aceitar ou recusar.',
       'recado',ps.id,'sugestao-pacotes:'||ps.id::text,ps.created_at
from public.package_suggestions ps
cross join public.profiles dono
where lower(dono.email)='joaopaulomarcelino60@gmail.com'
  and ps.status='pending' and ps.author_id<>dono.id
  and not exists (select 1 from public.notification_backfill_runs b where b.id='v60-owner')
on conflict (user_id,dedupe_key) do nothing;

insert into public.notification_backfill_runs(id) values ('v60-owner')
on conflict (id) do nothing;
-- Fim da seção da versão 60.


-- ---------- Versão 69: Faltou costureiro + padrão R$ 0,40 (2026-12-31) ----------
-- RODAR ESTA SEÇÃO INTEIRA, do marcador acima até o fim do arquivo, no
-- SQL Editor do Supabase, ANTES de publicar o index.html versão 69.
-- Conta nova/sem valor salvo começa em R$ 0,40; valor já salvo (ex. João
-- R$ 0,50) NÃO é sobrescrito. Só linhas sem valor útil (<= 0) viram 0,40.
alter table public.private_settings alter column piece_value set default 0.40;
update public.private_settings set piece_value=0.40, updated_at=now()
where piece_value is null or piece_value<=0;

-- Falta por corte. piece_value aqui é o valor informado pelo gerente para
-- dividir entre os participantes; não lê nem expõe private_settings.
create table if not exists public.cut_absences (
  cut_id uuid not null references public.cuts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  piece_value numeric(10,2) not null default 0.40
    check (piece_value >= 0 and piece_value <= 100),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (cut_id,user_id)
);
create index if not exists idx_cut_absences_user on public.cut_absences(user_id);
alter table public.cut_absences enable row level security;
revoke all on public.cut_absences from public, anon;
grant select, insert, update, delete on public.cut_absences to authenticated;

-- Detalhe (nome/valor de cada falta) só gerente/dono. Costureiro comum usa
-- o resumo abaixo, sem nome nem valor individual de outra pessoa.
drop policy if exists cut_absences_select_manager on public.cut_absences;
create policy cut_absences_select_manager on public.cut_absences for select
  using (public.is_manager());
drop policy if exists cut_absences_write_manager on public.cut_absences;
create policy cut_absences_write_manager on public.cut_absences for all
  using (public.is_manager() and (public.is_owner() or not exists (
    select 1 from public.cuts c join public.weeks w on w.id=c.week_id
    where c.id=cut_id and w.locked)))
  with check (public.is_manager() and (public.is_owner() or not exists (
    select 1 from public.cuts c join public.weeks w on w.id=c.week_id
    where c.id=cut_id and w.locked)
    and exists (select 1 from public.profiles p where p.id=user_id
      and p.status='approved' and p.category in ('gerente','costureiro'))));

create or replace function public.cut_absences_guard() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if tg_op='INSERT' then new.created_by:=auth.uid(); end if;
  new.updated_at:=now();
  return new;
end $$;
revoke all on function public.cut_absences_guard() from public, anon, authenticated;
drop trigger if exists cut_absences_guard_trg on public.cut_absences;
create trigger cut_absences_guard_trg before insert or update on public.cut_absences
  for each row execute function public.cut_absences_guard();

-- Resumo seguro para costureiro/gerente/dono calcularem o próprio ganho:
-- quantidade de faltas, soma dos valores informados e se EU faltei.
-- Auxiliar/Patrões não recebem nada.
create or replace function public.cut_absence_summary()
returns table(cut_id uuid, absent_count int,
              absent_piece_value_total numeric, eu_faltei boolean)
language sql stable security definer set search_path=public as $$
  select a.cut_id, count(*)::int, coalesce(sum(a.piece_value),0),
         bool_or(a.user_id=auth.uid())
  from public.cut_absences a
  where public.can_see_bonus()
  group by a.cut_id
$$;
revoke all on function public.cut_absence_summary() from public, anon;
grant execute on function public.cut_absence_summary() to authenticated;

-- Auditoria (só dono lê audit_log): registrar/remover/alterar falta.
create or replace function public.audit_cut_absences() returns trigger
language plpgsql security definer set search_path=public as $$
declare v_cut text; v_name text; v_user uuid;
begin
  v_user:=case when tg_op='DELETE' then old.user_id else new.user_id end;
  select title into v_cut from public.cuts
   where id=case when tg_op='DELETE' then old.cut_id else new.cut_id end;
  select full_name into v_name from public.profiles where id=v_user;
  if tg_op='INSERT' then
    perform public.audit_event(auth.uid(),new.user_id,'falta_corte_registrada',
      'falta_corte',new.cut_id::text,
      'Registrou falta de '||coalesce(v_name,'costureiro')||' em "'||coalesce(v_cut,'corte')||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',v_cut,'quem_faltou',v_name,
        'valor_por_peca_informado',new.piece_value));
    return new;
  elsif tg_op='DELETE' then
    perform public.audit_event(auth.uid(),old.user_id,'falta_corte_removida',
      'falta_corte',old.cut_id::text,
      'Removeu falta de '||coalesce(v_name,'costureiro')||' em "'||coalesce(v_cut,'corte')||'"',
      jsonb_build_object('corte',v_cut,'quem_faltou',v_name,
        'valor_por_peca_informado',old.piece_value),
      '{}'::jsonb);
    return old;
  end if;
  if old.piece_value is distinct from new.piece_value then
    perform public.audit_event(auth.uid(),new.user_id,'falta_corte_alterada',
      'falta_corte',new.cut_id::text,
      'Alterou valor da falta de '||coalesce(v_name,'costureiro')||' em "'||coalesce(v_cut,'corte')||'"',
      jsonb_build_object('corte',v_cut,'quem_faltou',v_name,
        'valor_por_peca_informado',old.piece_value),
      jsonb_build_object('corte',v_cut,'quem_faltou',v_name,
        'valor_por_peca_informado',new.piece_value));
  end if;
  return new;
end $$;
revoke all on function public.audit_cut_absences() from public, anon, authenticated;
drop trigger if exists audit_cut_absences_trg on public.cut_absences;
create trigger audit_cut_absences_trg after insert or update or delete
  on public.cut_absences for each row execute function public.audit_cut_absences();
-- Fim da seção da versão 69.


-- ---------- Versão 72: pagamento por corte + salários dos Patrões/dono + histórico claro (2026-12-31) ----------
-- RODAR ESTA SEÇÃO INTEIRA, do marcador acima até o fim do arquivo, no
-- SQL Editor do Supabase, ANTES de publicar o index.html versão 72.
-- Idempotente: pode rodar de novo sem apagar dados nem duplicar histórico.
-- Regra do João: o DONO tem todas as funções liberadas, qualquer cargo:
-- gerente, costureiro, auxiliar e Patrões (pagamento, salários e edição).
-- Patrões veem salários de costureiro/auxiliar/gerente e editam valores;
-- os outros continuam sem ver salário alheio. Auxiliar continua sem bônus.

-- 1) Permissões no servidor: dono também é Patrões para as funções, e
--    Patrões leem bônus (precisam para pagar/editar). Escrita de bônus e
--    salário continua só por função segura abaixo, com aviso e histórico.
create or replace function public.is_patroes() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_owner()
      or (public.my_status() = 'approved' and public.my_category() = 'patroes')
$$;
create or replace function public.can_see_bonus() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_owner()
      or (public.my_status() = 'approved'
          and public.my_category() in ('gerente','costureiro','patroes'))
$$;
revoke all on function public.is_patroes(), public.can_see_bonus()
  from public, anon;
grant execute on function public.is_patroes(), public.can_see_bonus()
  to authenticated;
-- is_manager() continua dono/gerente. Patrões comuns não lançam/editam
-- corte, pacote, semana nem usuários; só pagamento, salário e bônus pelas
-- funções seguras desta seção. private_settings continua só da própria
-- pessoa na tabela: salário alheio só sai pela função dos Patrões/dono.

-- Padrão R$ 0,40 preservado; quem já salvou outro valor não é sobrescrito.
alter table public.private_settings alter column piece_value set default 0.40;
update public.private_settings set piece_value = 0.40, updated_at = now()
where piece_value is null or piece_value <= 0;

-- 2) Regras novas (salário visível/editável pelos Patrões e dono): aceite
--    uma vez nesta versão. Quem já aceitou a versão anterior vê o texto novo.
create or replace function public.my_consent_status()
returns table (consent_version text, consent_at timestamptz, termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.consent_version, p.consent_at,
         (p.consent_version = '2026-12-31-v72')
  from public.profiles p
  where p.id = auth.uid()
$$;
revoke all on function public.my_consent_status() from public, anon;
grant execute on function public.my_consent_status() to authenticated;
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at, (p.consent_version = '2026-12-31-v72')
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;

-- 3) Sininho: pagamento de corte e valor editado pelos Patrões.
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('corte_novo','corte_concluido','corte_andamento','recado',
    'corte_caminho','sugestao_pacotes','resposta_recado','meta_batida',
    'meta_200','semana_encerrando','semana_encerrada','sugestao','conta',
    'pagamento_corte','valor_editado'));

create or replace function public.brl(p_valor numeric) returns text
language sql immutable set search_path = public as $$
  select 'R$ ' || replace(to_char(coalesce(p_valor,0), 'FM999999990.00'), '.', ',')
$$;
revoke all on function public.brl(numeric) from public, anon, authenticated;

-- 4) Pagamento por corte: um, dois, vários ou todos. Equipe aprovada vê
--    Pago/A receber, data e quem confirmou. Ninguém escreve direto na
--    tabela: só a função segura, com histórico e aviso no sininho.
create table if not exists public.cut_payments (
  cut_id uuid primary key references public.cuts(id) on delete cascade,
  paid boolean not null default false,
  paid_at timestamptz,
  paid_by uuid references public.profiles(id),
  updated_by uuid references public.profiles(id),
  updated_at timestamptz not null default now()
);
create index if not exists idx_cut_payments_paid
  on public.cut_payments (paid, paid_at desc);
alter table public.cut_payments enable row level security;
revoke all on public.cut_payments from public, anon, authenticated;
grant select on public.cut_payments to authenticated;
drop policy if exists cut_payments_select on public.cut_payments;
create policy cut_payments_select on public.cut_payments for select
  using (public.is_approved());
-- Sem insert/update/delete direto: set_cut_payments decide no servidor.

-- 5) Aviso de valor editado: fica no sininho E na aba Costureiro/tesoura,
--    no local do valor, com anterior/atual, quem editou e quando.
create table if not exists public.salary_edit_notices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid references public.profiles(id),
  actor_name text not null default 'Patrões',
  kind text not null check (kind in ('salario','bonus_corte','bonus_padrao')),
  cut_id uuid references public.cuts(id) on delete set null,
  summary text not null,
  before_data jsonb not null default '{}'::jsonb,
  after_data jsonb not null default '{}'::jsonb,
  seen_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists idx_salary_notices_user_time
  on public.salary_edit_notices (user_id, created_at desc);
alter table public.salary_edit_notices enable row level security;
revoke all on public.salary_edit_notices from public, anon, authenticated;
grant select on public.salary_edit_notices to authenticated;
grant update (seen_at) on public.salary_edit_notices to authenticated;
drop policy if exists salary_notices_select_own on public.salary_edit_notices;
create policy salary_notices_select_own on public.salary_edit_notices
  for select using (user_id = auth.uid() and public.is_approved());
drop policy if exists salary_notices_seen_own on public.salary_edit_notices;
create policy salary_notices_seen_own on public.salary_edit_notices
  for update using (user_id = auth.uid() and public.is_approved())
  with check (user_id = auth.uid() and public.is_approved());
-- Sem insert/delete direto: só as funções seguras criam o aviso.

-- 6) Histórico/auditoria do dono garantido nesta seção: tabela, funções e
--    registros de quem fez o quê. Reinstalar é idempotente. A tela traduz
--    tudo para português claro; aqui ficam só os dados do registro.
-- 8) Histórico/auditoria por perfil: SÓ o João vê, em Usuários.
--    Quem alterou o quê/quando, antes/depois: meta, corte nome/status/semana,
--    pacote marcar/desmarcar/quantidade/adicionar/remover, bônus pessoas/valor,
--    recado, sugestão de pacotes/aceite, perfil/categoria/bloqueio/aprovação
--    e aceite dos termos. Edição de salário/bônus pelos Patrões/dono entra
--    pela função segura, com antes/depois, só para o dono ver. Usuário não insere, não edita e não apaga:
--    só gatilhos do servidor gravam. Retenção: 180 dias.
create table if not exists public.audit_log (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid,
  actor_name text not null default 'Sistema',
  target_user_id uuid,
  action text not null,
  entity_type text not null,
  entity_id text,
  summary text not null,
  before_data jsonb not null default '{}'::jsonb,
  after_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists idx_audit_created
  on public.audit_log (created_at desc);
create index if not exists idx_audit_actor_time
  on public.audit_log (actor_id, created_at desc);
create index if not exists idx_audit_target_time
  on public.audit_log (target_user_id, created_at desc);
alter table public.audit_log enable row level security;
revoke all on public.audit_log from public, anon, authenticated;
grant select on public.audit_log to authenticated;
drop policy if exists audit_log_select on public.audit_log;
create policy audit_log_select on public.audit_log for select
  using (public.is_owner());
-- Sem policy de insert/update/delete: imutável para usuários.

create or replace function public.prune_audit_log() returns int
language plpgsql security definer set search_path = public as $$
declare apagados int;
begin
  if not public.is_owner() then return 0; end if;
  delete from public.audit_log
   where created_at < now() - interval '180 days';
  get diagnostics apagados = row_count;
  return apagados;
end $$;
revoke all on function public.prune_audit_log() from public, anon;
grant execute on function public.prune_audit_log() to authenticated;

create or replace function public.audit_category_label(p_category text)
returns text language sql immutable set search_path = public as $$
  select case p_category
    when 'gerente' then 'Gerente de produção'
    when 'costureiro' then 'Costureiro'
    when 'auxiliar' then 'Auxiliar'
    when 'patroes' then 'Patrões'
    else coalesce(p_category,'sem categoria') end
$$;
revoke all on function public.audit_category_label(text)
  from public, anon, authenticated;

create or replace function public.audit_week_label(p_week_id uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'Semana '||w.week_no||' '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[w.month]
    ||' '||w.year
  from public.weeks w where w.id = p_week_id
$$;
revoke all on function public.audit_week_label(uuid)
  from public, anon, authenticated;

create or replace function public.audit_event(
  p_actor uuid, p_target uuid, p_action text, p_entity text,
  p_entity_id text, p_summary text, p_before jsonb, p_after jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text;
begin
  select full_name into v_name from public.profiles where id = p_actor;
  insert into public.audit_log
    (actor_id,actor_name,target_user_id,action,entity_type,entity_id,
     summary,before_data,after_data)
  values (p_actor,coalesce(v_name,'Sistema'),p_target,p_action,p_entity,
          p_entity_id,left(p_summary,500),
          coalesce(p_before,'{}'::jsonb),coalesce(p_after,'{}'::jsonb));
  -- Retenção de 180 dias também anda sozinha, de vez em quando.
  if random() < 0.02 then
    delete from public.audit_log
     where created_at < now() - interval '180 days';
  end if;
end $$;
revoke all on function public.audit_event(uuid,uuid,text,text,text,text,jsonb,jsonb)
  from public, anon, authenticated;

-- Perfil / categoria / bloqueio / aprovação / aceite dos termos.
create or replace function public.audit_profiles() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_actor uuid := coalesce(auth.uid(), new.id); v_summary text;
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(v_actor,new.id,'perfil_criado','perfil',
      new.id::text,'Criou conta: '||new.full_name,
      '{}'::jsonb,
      jsonb_build_object('nome',new.full_name,'status',new.status,
        'categoria',public.audit_category_label(new.category),
        'termos_aceitos',new.consent_version='2026-12-31-v72'));
    return new;
  end if;
  if old.full_name is not distinct from new.full_name
     and old.status is not distinct from new.status
     and old.category is not distinct from new.category
     and old.consent_version is not distinct from new.consent_version
     and old.photo_data is not distinct from new.photo_data then
    return new;
  end if;
  v_summary := case
    when old.consent_version is distinct from new.consent_version
         and new.consent_version='2026-12-31-v72'
      then 'Aceitou privacidade e regras de uso: '||new.full_name
    when old.status is distinct from new.status and new.status='approved'
      then 'Aprovou/desbloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='blocked'
      then 'Bloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='rejected'
      then 'Recusou cadastro: '||new.full_name
    when old.category is distinct from new.category
      then 'Mudou categoria de '||new.full_name||' para '||
           public.audit_category_label(new.category)
    when old.full_name is distinct from new.full_name
      then 'Mudou nome do perfil: '||new.full_name
    else 'Alterou perfil: '||new.full_name end;
  perform public.audit_event(v_actor,new.id,'perfil_alterado','perfil',
    new.id::text,v_summary,
    jsonb_build_object('nome',old.full_name,'status',old.status,
      'categoria',public.audit_category_label(old.category),
      'termos_aceitos',old.consent_version='2026-12-31-v72'),
    jsonb_build_object('nome',new.full_name,'status',new.status,
      'categoria',public.audit_category_label(new.category),
      'termos_aceitos',new.consent_version='2026-12-31-v72'));
  return new;
end $$;
drop trigger if exists audit_profiles_trg on public.profiles;
create trigger audit_profiles_trg after insert or update on public.profiles
  for each row execute function public.audit_profiles();

-- Semana / meta / trava / fechamento.
create or replace function public.audit_weeks() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_label text;
begin
  v_label := 'Semana '||new.week_no||' '||
    (array['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'])[new.month]
    ||' '||new.year;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'semana_criada','semana',
      new.id::text,'Criou '||v_label,'{}'::jsonb,
      jsonb_build_object('semana',v_label,'meta',new.goal));
    return new;
  end if;
  if old.goal is not distinct from new.goal
     and old.locked is not distinct from new.locked
     and old.closed is not distinct from new.closed
     and old.close_choice is not distinct from new.close_choice then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,
    case when old.goal is distinct from new.goal then 'meta_alterada'
         else 'semana_alterada' end,
    'semana',new.id::text,
    case when old.goal is distinct from new.goal
         then 'Alterou a meta de '||v_label||' para '||new.goal::text||' peças'
         else 'Alterou '||v_label end,
    jsonb_build_object('semana',v_label,'meta',old.goal,
      'travada',old.locked,'fechada',old.closed,
      'escolha_fechamento',old.close_choice),
    jsonb_build_object('semana',v_label,'meta',new.goal,
      'travada',new.locked,'fechada',new.closed,
      'escolha_fechamento',new.close_choice));
  return new;
end $$;
drop trigger if exists audit_weeks_trg on public.weeks;
create trigger audit_weeks_trg after insert or update on public.weeks
  for each row execute function public.audit_weeks();

-- Corte: lançar, nome, status, semana, ordem, concluir, remover.
create or replace function public.audit_cuts() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(coalesce(auth.uid(),new.created_by),null,
      'corte_lancado','corte',new.id::text,
      'Lançou corte "'||new.title||'" em '||
        coalesce(public.audit_week_label(new.week_id),'semana'),
      '{}'::jsonb,
      jsonb_build_object('corte',new.title,'status',new.status,
        'semana',public.audit_week_label(new.week_id)));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'corte_removido','corte',
      old.id::text,'Removeu corte "'||old.title||'"',
      jsonb_build_object('corte',old.title,'status',old.status,
        'semana',public.audit_week_label(old.week_id)),
      '{}'::jsonb);
    return old;
  end if;
  if old.title is not distinct from new.title
     and old.status is not distinct from new.status
     and old.week_id is not distinct from new.week_id
     and old.ordem is not distinct from new.ordem
     and old.finished_photo_at is not distinct from new.finished_photo_at then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'corte_alterado','corte',
    new.id::text,
    case when old.week_id is distinct from new.week_id
         then 'Moveu corte "'||new.title||'" para '||
              coalesce(public.audit_week_label(new.week_id),'outra semana')
         when old.status is distinct from new.status
         then 'Mudou status de "'||new.title||'" para '||new.status
         when old.title is distinct from new.title
         then 'Renomeou corte para "'||new.title||'"'
         else 'Alterou corte "'||new.title||'"' end,
    jsonb_build_object('corte',old.title,'status',old.status,
      'semana',public.audit_week_label(old.week_id),'ordem',old.ordem),
    jsonb_build_object('corte',new.title,'status',new.status,
      'semana',public.audit_week_label(new.week_id),'ordem',new.ordem));
  return new;
end $$;
drop trigger if exists audit_cuts_trg on public.cuts;
create trigger audit_cuts_trg after insert or update or delete on public.cuts
  for each row execute function public.audit_cuts();

-- Pacote: adicionar, marcar/desmarcar, quantidade, tamanho, remover.
create or replace function public.audit_packages() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_title text; v_cut uuid;
begin
  v_cut := case when tg_op='DELETE' then old.cut_id else new.cut_id end;
  select title into v_title from public.cuts where id = v_cut;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'pacote_adicionado','pacote',
      new.id::text,
      'Adicionou pacote tam. '||new.size||' com '||new.qty||
        ' peças em "'||coalesce(v_title,'corte')||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',v_title,'tamanho',new.size,
        'quantidade',new.qty,'selecionado',new.selected));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'pacote_removido','pacote',
      old.id::text,
      'Removeu pacote tam. '||old.size||' com '||old.qty||
        ' peças de "'||coalesce(v_title,'corte')||'"',
      jsonb_build_object('corte',v_title,'tamanho',old.size,
        'quantidade',old.qty,'selecionado',old.selected),
      '{}'::jsonb);
    return old;
  end if;
  if old.size is not distinct from new.size
     and old.qty is not distinct from new.qty
     and old.selected is not distinct from new.selected then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'pacote_alterado','pacote',
    new.id::text,
    case when old.selected is distinct from new.selected and new.selected
         then 'Marcou pacote tam. '||new.size||' ('||new.qty||
              ' peças) em "'||coalesce(v_title,'corte')||'"'
         when old.selected is distinct from new.selected
         then 'Desmarcou pacote tam. '||new.size||' ('||new.qty||
              ' peças) em "'||coalesce(v_title,'corte')||'"'
         when old.qty is distinct from new.qty
         then 'Mudou quantidade do pacote tam. '||new.size||' para '||
              new.qty||' peças em "'||coalesce(v_title,'corte')||'"'
         else 'Alterou pacote em "'||coalesce(v_title,'corte')||'"' end,
    jsonb_build_object('corte',v_title,'tamanho',old.size,
      'quantidade',old.qty,'selecionado',old.selected),
    jsonb_build_object('corte',v_title,'tamanho',new.size,
      'quantidade',new.qty,'selecionado',new.selected));
  return new;
end $$;
drop trigger if exists audit_packages_trg on public.packages;
create trigger audit_packages_trg
  after insert or update or delete on public.packages
  for each row execute function public.audit_packages();

-- Bônus do corte e bônus padrão: valor/pessoas, sem ganho privado.
create or replace function public.audit_cut_bonus() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_title text; v_cut uuid;
begin
  v_cut := case when tg_op='DELETE' then old.cut_id else new.cut_id end;
  select title into v_title from public.cuts where id = v_cut;
  if tg_op = 'INSERT' then
    perform public.audit_event(auth.uid(),null,'bonus_definido','bonus',
      new.cut_id::text,
      'Definiu bônus de "'||coalesce(v_title,'corte')||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',v_title,
        'bonus_por_peca',new.bonus_per_piece,'pessoas',new.people));
    return new;
  elsif tg_op = 'DELETE' then
    perform public.audit_event(auth.uid(),null,'bonus_removido','bonus',
      old.cut_id::text,
      'Removeu bônus de "'||coalesce(v_title,'corte')||'"',
      jsonb_build_object('corte',v_title,
        'bonus_por_peca',old.bonus_per_piece,'pessoas',old.people),
      '{}'::jsonb);
    return old;
  end if;
  if old.bonus_per_piece is not distinct from new.bonus_per_piece
     and old.people is not distinct from new.people then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'bonus_alterado','bonus',
    new.cut_id::text,
    'Alterou bônus de "'||coalesce(v_title,'corte')||'"',
    jsonb_build_object('corte',v_title,
      'bonus_por_peca',old.bonus_per_piece,'pessoas',old.people),
    jsonb_build_object('corte',v_title,
      'bonus_por_peca',new.bonus_per_piece,'pessoas',new.people));
  return new;
end $$;
drop trigger if exists audit_cut_bonus_trg on public.cut_bonus;
create trigger audit_cut_bonus_trg
  after insert or update or delete on public.cut_bonus
  for each row execute function public.audit_cut_bonus();

create or replace function public.audit_app_settings() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.bonus_per_piece is not distinct from new.bonus_per_piece
     and old.people is not distinct from new.people then
    return new;
  end if;
  perform public.audit_event(auth.uid(),null,'bonus_padrao_alterado','bonus',
    'padrao','Alterou o bônus padrão',
    jsonb_build_object('bonus_por_peca',old.bonus_per_piece,
      'pessoas',old.people),
    jsonb_build_object('bonus_por_peca',new.bonus_per_piece,
      'pessoas',new.people));
  return new;
end $$;
drop trigger if exists audit_app_settings_trg on public.app_settings;
create trigger audit_app_settings_trg after update on public.app_settings
  for each row execute function public.audit_app_settings();

-- Recado (inclusive alerta dos Patrões) e sugestão do aplicativo.
create or replace function public.audit_messages() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(new.author_id,null,'recado_enviado','recado',
      new.id::text,
      case when new.kind='corte_caminho'
           then 'Enviou alerta: O corte já está a caminho'
           else 'Enviou recado para a equipe' end,
      '{}'::jsonb,
      jsonb_build_object('tipo',new.kind,'texto',left(new.text,500),
        'destinatarios',case when new.recipient_ids is null
                             then 'todos'
                             else cardinality(new.recipient_ids)::text||
                                  ' pessoa(s)' end));
    return new;
  end if;
  perform public.audit_event(auth.uid(),old.author_id,'recado_apagado','recado',
    old.id::text,'Apagou recado',
    jsonb_build_object('tipo',old.kind,'texto',left(old.text,500)),
    '{}'::jsonb);
  return old;
end $$;
drop trigger if exists audit_messages_trg on public.messages;
create trigger audit_messages_trg after insert or delete on public.messages
  for each row execute function public.audit_messages();

create or replace function public.audit_suggestions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform public.audit_event(new.user_id,null,'sugestao_enviada','sugestao',
    new.id::text,'Enviou sugestão pelo aplicativo',
    '{}'::jsonb,jsonb_build_object('texto',left(new.text,300)));
  return new;
end $$;
drop trigger if exists audit_suggestions_trg on public.suggestions;
create trigger audit_suggestions_trg after insert on public.suggestions
  for each row execute function public.audit_suggestions();

-- Sugestão de pacotes: envio e decisão (aceitar/recusar).
create or replace function public.audit_package_suggestions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(new.author_id,new.author_id,
      'sugestao_pacotes_enviada','sugestao_pacotes',new.id::text,
      'Sugeriu pacotes em "'||new.cut_title||'"',
      '{}'::jsonb,
      jsonb_build_object('corte',new.cut_title,'status',new.status,
        'itens',new.items));
    return new;
  end if;
  if old.status is not distinct from new.status then return new; end if;
  perform public.audit_event(auth.uid(),new.author_id,
    case when new.status='accepted'
         then 'sugestao_pacotes_aceita' else 'sugestao_pacotes_recusada' end,
    'sugestao_pacotes',new.id::text,
    case when new.status='accepted'
         then 'Aceitou sugestão de pacotes em "'||new.cut_title||'"'
         else 'Recusou sugestão de pacotes em "'||new.cut_title||'"' end,
    jsonb_build_object('corte',new.cut_title,'status',old.status,
      'itens',old.items),
    jsonb_build_object('corte',new.cut_title,'status',new.status,
      'itens',new.items));
  return new;
end $$;
drop trigger if exists audit_package_suggestions_trg
  on public.package_suggestions;
create trigger audit_package_suggestions_trg
  after insert or update on public.package_suggestions
  for each row execute function public.audit_package_suggestions();


-- Leitura do histórico só do dono, com lista de pessoas para o filtro.
-- Não depende da lista de usuários já carregada na tela.
alter table public.audit_log add column if not exists dedupe_key text;
create unique index if not exists idx_audit_dedupe
  on public.audit_log (dedupe_key) where dedupe_key is not null;
create or replace function public.owner_audit_log(
  p_person uuid default null, p_days int default 0)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_entries jsonb; v_people jsonb;
begin
  if not public.is_owner() then
    raise exception 'só o administrador vê o histórico de alterações';
  end if;
  select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
    into v_entries
  from (
    select a.id, a.actor_id, a.actor_name, a.target_user_id, a.action,
           a.entity_type, a.entity_id, a.summary, a.before_data,
           a.after_data, a.created_at
    from public.audit_log a
    where (p_person is null or a.actor_id = p_person
           or a.target_user_id = p_person)
      and (coalesce(p_days,0) <= 0
           or a.created_at >= now() - make_interval(days => p_days))
    order by a.created_at desc
    limit 300
  ) x;
  select coalesce(jsonb_agg(to_jsonb(y) order by y.full_name), '[]'::jsonb)
    into v_people
  from (
    select p.id, p.full_name, p.category, p.status
    from public.profiles p
    order by p.full_name
  ) y;
  return jsonb_build_object('entries', v_entries, 'people', v_people);
end $$;
revoke all on function public.owner_audit_log(uuid,int) from public, anon;
grant execute on function public.owner_audit_log(uuid,int) to authenticated;

-- Recupera registros reais que já existem (conta criada, corte lançado,
-- recado, sugestão, sugestão de pacotes, semana, bônus e falta) caso o
-- histórico tenha começado depois. Não inventa autor: quando o registro
-- antigo não guarda quem fez, fica "Sistema". Dedupe impede repetir.
insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select p.id,p.full_name,p.id,'perfil_criado','perfil',p.id::text,
       'Criou conta: '||p.full_name,'{}'::jsonb,
       jsonb_build_object('nome',p.full_name,'status',p.status,
         'categoria',public.audit_category_label(p.category),
         'termos_aceitos',p.consent_version='2026-12-31-v72'),
       p.created_at,'recuperado:perfil:'||p.id::text
from public.profiles p
where not exists (select 1 from public.audit_log a
  where a.action='perfil_criado' and a.entity_id=p.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select c.created_by,coalesce(p.full_name,'Sistema'),null,'corte_lancado',
       'corte',c.id::text,
       'Lançou corte "'||c.title||'" em '||
         coalesce(public.audit_week_label(c.week_id),'semana'),
       '{}'::jsonb,
       jsonb_build_object('corte',c.title,'status',c.status,
         'semana',public.audit_week_label(c.week_id)),
       c.created_at,'recuperado:corte:'||c.id::text
from public.cuts c
left join public.profiles p on p.id=c.created_by
where not exists (select 1 from public.audit_log a
  where a.action='corte_lancado' and a.entity_id=c.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select m.author_id,coalesce(p.full_name,'Sistema'),null,'recado_enviado',
       'recado',m.id::text,
       case when m.kind='corte_caminho'
            then 'Enviou alerta: O corte já está a caminho'
            else 'Enviou recado para a equipe' end,
       '{}'::jsonb,
       jsonb_build_object('tipo',m.kind,'texto',left(m.text,500),
         'destinatarios',case when m.recipient_ids is null then 'todos'
                              else cardinality(m.recipient_ids)::text||
                                   ' pessoa(s)' end),
       m.created_at,'recuperado:recado:'||m.id::text
from public.messages m
left join public.profiles p on p.id=m.author_id
where not exists (select 1 from public.audit_log a
  where a.action='recado_enviado' and a.entity_id=m.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select s.user_id,coalesce(p.full_name,s.name),null,'sugestao_enviada',
       'sugestao',s.id::text,'Enviou sugestão pelo aplicativo',
       '{}'::jsonb,jsonb_build_object('texto',left(s.text,300)),
       s.created_at,'recuperado:sugestao:'||s.id::text
from public.suggestions s
left join public.profiles p on p.id=s.user_id
where not exists (select 1 from public.audit_log a
  where a.action='sugestao_enviada' and a.entity_id=s.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select ps.author_id,coalesce(p.full_name,ps.author_name,'Patrões'),
       ps.author_id,'sugestao_pacotes_enviada','sugestao_pacotes',
       ps.id::text,'Sugeriu pacotes em "'||ps.cut_title||'"',
       '{}'::jsonb,
       jsonb_build_object('corte',ps.cut_title,'status',ps.status,
         'itens',ps.items),
       ps.created_at,'recuperado:sugestao-pacotes:'||ps.id::text
from public.package_suggestions ps
left join public.profiles p on p.id=ps.author_id
where not exists (select 1 from public.audit_log a
  where a.action='sugestao_pacotes_enviada' and a.entity_id=ps.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select ps.decided_by,coalesce(p.full_name,'Sistema'),ps.author_id,
       case when ps.status='accepted' then 'sugestao_pacotes_aceita'
            else 'sugestao_pacotes_recusada' end,
       'sugestao_pacotes',ps.id::text,
       case when ps.status='accepted'
            then 'Aceitou sugestão de pacotes em "'||ps.cut_title||'"'
            else 'Recusou sugestão de pacotes em "'||ps.cut_title||'"' end,
       jsonb_build_object('corte',ps.cut_title,'status','pending',
         'itens',ps.items),
       jsonb_build_object('corte',ps.cut_title,'status',ps.status,
         'itens',ps.items),
       coalesce(ps.decided_at,ps.created_at),
       'recuperado:sugestao-pacotes-decidida:'||ps.id::text
from public.package_suggestions ps
left join public.profiles p on p.id=ps.decided_by
where ps.status in ('accepted','rejected')
  and not exists (select 1 from public.audit_log a
    where a.action in ('sugestao_pacotes_aceita','sugestao_pacotes_recusada')
      and a.entity_id=ps.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select null,'Sistema',null,'semana_criada','semana',w.id::text,
       'Criou '||public.audit_week_label(w.id),'{}'::jsonb,
       jsonb_build_object('semana',public.audit_week_label(w.id),
         'meta',w.goal),
       w.created_at,'recuperado:semana:'||w.id::text
from public.weeks w
where not exists (select 1 from public.audit_log a
  where a.action='semana_criada' and a.entity_id=w.id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select null,'Sistema',null,'bonus_definido','bonus',b.cut_id::text,
       'Bônus registrado em "'||coalesce(c.title,'corte')||'"',
       '{}'::jsonb,
       jsonb_build_object('corte',c.title,
         'bonus_por_peca',b.bonus_per_piece,'pessoas',b.people),
       b.updated_at,'recuperado:bonus:'||b.cut_id::text
from public.cut_bonus b
left join public.cuts c on c.id=b.cut_id
where not exists (select 1 from public.audit_log a
  where a.action='bonus_definido' and a.entity_id=b.cut_id::text)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

insert into public.audit_log
  (actor_id,actor_name,target_user_id,action,entity_type,entity_id,summary,
   before_data,after_data,created_at,dedupe_key)
select a.created_by,coalesce(p.full_name,'Sistema'),a.user_id,
       'falta_corte_registrada','falta_corte',a.cut_id::text,
       'Registrou falta de '||coalesce(u.full_name,'costureiro')||
         ' em "'||coalesce(c.title,'corte')||'"',
       '{}'::jsonb,
       jsonb_build_object('corte',c.title,'quem_faltou',u.full_name,
         'valor_por_peca_informado',a.piece_value),
       a.created_at,
       'recuperado:falta:'||a.cut_id::text||':'||a.user_id::text
from public.cut_absences a
left join public.profiles p on p.id=a.created_by
left join public.profiles u on u.id=a.user_id
left join public.cuts c on c.id=a.cut_id
where not exists (select 1 from public.audit_log x
  where x.action='falta_corte_registrada'
    and x.entity_id=a.cut_id::text and x.target_user_id=a.user_id)
on conflict (dedupe_key) where dedupe_key is not null do nothing;

-- 7) Folha para Patrões e dono: salários de todo mundo, total da equipe
--    por corte e ganho/recebido/falta da semana. O servidor calcula com
--    valor por peça (padrão R$ 0,40 ou salvo), valor diferente por corte,
--    bônus dividido entre participantes e extra de quem faltou. Quem
--    faltou recebe R$ 0,00 daquele corte. Diária/semana fica separada do
--    valor dos cortes, porque não é por corte.
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.paid_at, co.paid_by,
             co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, b.bonus_per_piece, b.people, a.faltaram,
             a.valor_falta, cp.paid
  ),
  valores as (
    select pe.*,
      coalesce(sum(case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        ) end),0) as ganho_cortes,
      coalesce(sum(case
        when not co.paid
          or pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        ) end),0) as recebido_cortes
    from pessoas pe
    left join cortes_semana co on true
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value,
           'ganho_cortes', round(v.ganho_cortes,2),
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;

-- 8) Confirmar/corrigir/desfazer pagamento de um, dois, vários ou todos
--    os cortes. Patrões e dono confirmam; gerente organiza/corrige sem
--    ver salário alheio. Semana travada: gerente não corrige; Patrões e
--    dono continuam podendo registrar o pagamento.
create or replace function public.set_cut_payments(
  p_cut_ids uuid[], p_paid boolean)
returns int
language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text;
  v_ids uuid[]; v_cut record; v_changed int := 0;
begin
  if v_actor is null or not (public.is_patroes() or public.is_manager()) then
    raise exception 'só Patrões, administrador ou gerente de produção mexem no pagamento dos cortes';
  end if;
  if p_cut_ids is null or cardinality(p_cut_ids) not between 1 and 100 then
    raise exception 'selecione pelo menos um corte';
  end if;
  select array_agg(distinct x) into v_ids from unnest(p_cut_ids) x;
  if exists (select 1 from unnest(v_ids) x
             left join public.cuts c on c.id = x where c.id is null) then
    raise exception 'corte não encontrado';
  end if;
  if not public.is_patroes() and exists (
    select 1 from public.cuts c
    join public.weeks w on w.id = c.week_id
    where c.id = any(v_ids) and w.locked) then
    raise exception 'semana travada: só Patrões ou o administrador corrigem o pagamento nela';
  end if;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  for v_cut in
    select c.id, c.title, c.week_id,
           coalesce(cp.paid,false) as paid_before
    from public.cuts c
    left join public.cut_payments cp on cp.cut_id = c.id
    where c.id = any(v_ids)
    order by c.created_at
    for update of c
  loop
    if v_cut.paid_before is distinct from coalesce(p_paid,false) then
      insert into public.cut_payments
        (cut_id,paid,paid_at,paid_by,updated_by,updated_at)
      values (v_cut.id, coalesce(p_paid,false),
              case when p_paid then now() else null end,
              case when p_paid then v_actor else null end,
              v_actor, now())
      on conflict (cut_id) do update set
        paid = excluded.paid,
        paid_at = excluded.paid_at,
        paid_by = excluded.paid_by,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at;
      v_changed := v_changed + 1;
      perform public.audit_event(v_actor,null,
        case when p_paid then 'corte_pago' else 'corte_pagamento_desfeito' end,
        'pagamento_corte',v_cut.id::text,
        case when p_paid
             then 'Confirmou pagamento do corte "'||v_cut.title||'"'
             else 'Desfez pagamento do corte "'||v_cut.title||
                  '": voltou para a receber' end,
        jsonb_build_object('corte',v_cut.title,
          'semana',public.audit_week_label(v_cut.week_id),
          'pagamento',case when v_cut.paid_before then 'pago'
                           else 'a receber' end),
        jsonb_build_object('corte',v_cut.title,
          'semana',public.audit_week_label(v_cut.week_id),
          'pagamento',case when p_paid then 'pago' else 'a receber' end,
          'confirmado_por',v_actor_name));
      perform public.notify_approved(v_actor,'pagamento_corte',
        case when p_paid then 'Corte pago ✓' else 'Pagamento desfeito' end,
        case when p_paid
             then 'O corte "'||v_cut.title||'" foi marcado como pago por '||
                  coalesce(v_actor_name,'Patrões')||
                  '. Toque para ver quanto você recebeu e quanto falta.'
             else 'O pagamento do corte "'||v_cut.title||
                  '" foi desfeito por '||coalesce(v_actor_name,'a equipe')||
                  ' e ele voltou para a receber.' end,
        'costureiro',v_cut.id,
        'pagamento:'||v_cut.id::text||':'||
          case when p_paid then 'pago' else 'a-receber' end||':'||
          extract(epoch from now())::bigint::text);
    end if;
  end loop;
  return v_changed;
end $$;
revoke all on function public.set_cut_payments(uuid[],boolean)
  from public, anon;
grant execute on function public.set_cut_payments(uuid[],boolean)
  to authenticated;

-- 9) Só Patrões e o dono editam valor de costureiro/auxiliar/gerente.
--    A pessoa afetada recebe aviso no sininho e na aba Costureiro/tesoura,
--    no local do valor, com anterior/atual, quem editou e quando.
--    O dono também vê no histórico quem editou, antes/depois e quando.
create or replace function public.patroes_edit_salary(
  p_user_id uuid, p_piece_value numeric,
  p_daily_value numeric, p_weekly_value numeric)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text; v_target record;
  v_before record; v_notice uuid; v_detalhes text := '';
begin
  if v_actor is null or not public.is_patroes() then
    raise exception 'só Patrões e o administrador editam valores da equipe';
  end if;
  if p_piece_value is null or p_piece_value < 0 or p_piece_value > 100
     or p_daily_value is null or p_daily_value < 0 or p_daily_value > 100000
     or p_weekly_value is null or p_weekly_value < 0
     or p_weekly_value > 100000 then
    raise exception 'confira os valores: peça até R$ 100,00 e diária/semana até R$ 100.000,00';
  end if;
  select p.id, p.full_name, p.category, p.status into v_target
  from public.profiles p where p.id = p_user_id;
  if v_target.id is null
     or not (v_target.status='approved'
             or lower((select email from public.profiles
                       where id=p_user_id)) =
                'joaopaulomarcelino60@gmail.com')
     or coalesce(v_target.category,'gerente')
          not in ('gerente','costureiro','auxiliar') then
    raise exception 'pessoa não encontrada na equipe';
  end if;
  select coalesce(s.pay_type,
           case when v_target.category='auxiliar' then 'diaria'
                else 'peca' end) as pay_type,
         case when coalesce(s.piece_value,0) > 0 then s.piece_value
              else 0.40 end as piece_value,
         coalesce(s.daily_value,0) as daily_value,
         coalesce(s.weekly_value,0) as weekly_value,
         coalesce(s.piece_values,'{}'::jsonb) as piece_values
    into v_before
  from (select 1) um
  left join public.private_settings s on s.user_id = p_user_id;
  if v_before.piece_value = p_piece_value
     and v_before.daily_value = p_daily_value
     and v_before.weekly_value = p_weekly_value then
    return false;
  end if;
  insert into public.private_settings
    (user_id,piece_value,pay_type,daily_value,weekly_value,piece_values,
     updated_at)
  values (p_user_id,p_piece_value,v_before.pay_type,p_daily_value,
          p_weekly_value,v_before.piece_values,now())
  on conflict (user_id) do update set
    piece_value = excluded.piece_value,
    daily_value = excluded.daily_value,
    weekly_value = excluded.weekly_value,
    updated_at = excluded.updated_at;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  if v_before.piece_value is distinct from p_piece_value then
    v_detalhes := v_detalhes || ' Valor por peça: ' ||
      public.brl(v_before.piece_value) || ' → ' ||
      public.brl(p_piece_value) || '.';
  end if;
  if v_before.daily_value is distinct from p_daily_value then
    v_detalhes := v_detalhes || ' Valor da diária: ' ||
      public.brl(v_before.daily_value) || ' → ' ||
      public.brl(p_daily_value) || '.';
  end if;
  if v_before.weekly_value is distinct from p_weekly_value then
    v_detalhes := v_detalhes || ' Valor da semana: ' ||
      public.brl(v_before.weekly_value) || ' → ' ||
      public.brl(p_weekly_value) || '.';
  end if;
  insert into public.salary_edit_notices
    (user_id,actor_id,actor_name,kind,summary,before_data,after_data)
  values (p_user_id,v_actor,coalesce(v_actor_name,'Patrões'),'salario',
    'Seu valor foi editado pelos patrões.' || v_detalhes,
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',v_before.piece_value,
      'valor_diaria',v_before.daily_value,
      'valor_semana',v_before.weekly_value),
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',p_piece_value,
      'valor_diaria',p_daily_value,
      'valor_semana',p_weekly_value,
      'editado_por',v_actor_name))
  returning id into v_notice;
  perform public.notify_insert(p_user_id,'valor_editado',
    'Seu valor foi editado pelos patrões',
    'Editado por '||coalesce(v_actor_name,'Patrões')||'.'||v_detalhes||
    ' Toque para ver na aba Costureiro.',
    'costureiro',v_notice,'valor-editado:'||v_notice::text);
  perform public.audit_event(v_actor,p_user_id,'salario_editado_patroes',
    'salario',p_user_id::text,
    'Editou valores de '||v_target.full_name||' (Patrões/administrador)',
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',v_before.piece_value,
      'valor_diaria',v_before.daily_value,
      'valor_semana',v_before.weekly_value),
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',p_piece_value,
      'valor_diaria',p_daily_value,
      'valor_semana',p_weekly_value,
      'editado_por',v_actor_name));
  return true;
end $$;
revoke all on function public.patroes_edit_salary(uuid,numeric,numeric,numeric)
  from public, anon;
grant execute on function public.patroes_edit_salary(uuid,numeric,numeric,numeric)
  to authenticated;

-- Bônus por corte e bônus padrão: gerente/dono como antes; Patrões também
-- editam. Quando Patrões/dono editam, cada costureiro/gerente afetado
-- recebe aviso no sininho e na aba Costureiro, com anterior/atual.
create or replace function public.edit_cut_bonus(
  p_cut_id uuid, p_bonus numeric, p_people int)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text; v_cut record;
  v_before record; v_notice uuid; v_person record;
begin
  if v_actor is null
     or not (public.is_manager() or public.is_patroes()) then
    raise exception 'só gerente, Patrões ou administrador editam o bônus';
  end if;
  if p_bonus is null or p_bonus < 0 or p_bonus > 100
     or p_people is null or p_people not between 1 and 10 then
    raise exception 'confira o bônus e o total da equipe';
  end if;
  select c.id, c.title, c.week_id, w.locked into v_cut
  from public.cuts c join public.weeks w on w.id = c.week_id
  where c.id = p_cut_id;
  if v_cut.id is null then raise exception 'corte não encontrado'; end if;
  if v_cut.locked and not public.is_patroes() then
    raise exception 'semana travada: só Patrões ou o administrador editam o bônus nela';
  end if;
  select coalesce(b.bonus_per_piece,0) as bonus_per_piece,
         coalesce(b.people,6) as people into v_before
  from (select 1) um
  left join public.cut_bonus b on b.cut_id = p_cut_id;
  if v_before.bonus_per_piece = p_bonus and v_before.people = p_people then
    return false;
  end if;
  insert into public.cut_bonus (cut_id,bonus_per_piece,people,updated_at)
  values (p_cut_id,p_bonus,p_people,now())
  on conflict (cut_id) do update set
    bonus_per_piece = excluded.bonus_per_piece,
    people = excluded.people,
    updated_at = excluded.updated_at;
  -- O registro de bônus no histórico nasce pelo gatilho já existente.
  if public.is_patroes() then
    select full_name into v_actor_name from public.profiles
     where id = v_actor;
    for v_person in
      select p.id from public.profiles p
      where (p.status='approved'
             or lower(p.email)='joaopaulomarcelino60@gmail.com')
        and coalesce(p.category,'gerente') in ('gerente','costureiro')
    loop
      insert into public.salary_edit_notices
        (user_id,actor_id,actor_name,kind,cut_id,summary,
         before_data,after_data)
      values (v_person.id,v_actor,coalesce(v_actor_name,'Patrões'),
        'bonus_corte',p_cut_id,
        'Valor do bônus editado pelos patrões no corte "'||v_cut.title||
        '": '||public.brl(v_before.bonus_per_piece)||' → '||
        public.brl(p_bonus)||' por peça; equipe '||v_before.people||
        ' → '||p_people||' pessoas.',
        jsonb_build_object('corte',v_cut.title,
          'bonus_por_peca',v_before.bonus_per_piece,
          'pessoas',v_before.people),
        jsonb_build_object('corte',v_cut.title,
          'bonus_por_peca',p_bonus,'pessoas',p_people,
          'editado_por',v_actor_name))
      returning id into v_notice;
      perform public.notify_insert(v_person.id,'valor_editado',
        'Valor do bônus editado pelos patrões',
        'Corte "'||v_cut.title||'": bônus '||
        public.brl(v_before.bonus_per_piece)||' → '||public.brl(p_bonus)||
        ' por peça. Editado por '||coalesce(v_actor_name,'Patrões')||'.',
        'costureiro',v_notice,'valor-editado:'||v_notice::text);
    end loop;
  end if;
  return true;
end $$;
revoke all on function public.edit_cut_bonus(uuid,numeric,int)
  from public, anon;
grant execute on function public.edit_cut_bonus(uuid,numeric,int)
  to authenticated;

create or replace function public.edit_default_bonus(
  p_bonus numeric, p_people int)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text; v_before record;
  v_notice uuid; v_person record;
begin
  if v_actor is null
     or not (public.is_manager() or public.is_patroes()) then
    raise exception 'só gerente, Patrões ou administrador editam o bônus padrão';
  end if;
  if p_bonus is null or p_bonus < 0 or p_bonus > 100
     or p_people is null or p_people not between 1 and 10 then
    raise exception 'confira o bônus padrão e o total da equipe';
  end if;
  select coalesce(s.bonus_per_piece,0) as bonus_per_piece,
         coalesce(s.people,6) as people into v_before
  from (select 1) um
  left join public.app_settings s on s.id = 1;
  if v_before.bonus_per_piece = p_bonus and v_before.people = p_people then
    return false;
  end if;
  insert into public.app_settings (id,bonus_per_piece,people,updated_at)
  values (1,p_bonus,p_people,now())
  on conflict (id) do update set
    bonus_per_piece = excluded.bonus_per_piece,
    people = excluded.people,
    updated_at = excluded.updated_at;
  if public.is_patroes() then
    select full_name into v_actor_name from public.profiles
     where id = v_actor;
    for v_person in
      select p.id from public.profiles p
      where (p.status='approved'
             or lower(p.email)='joaopaulomarcelino60@gmail.com')
        and coalesce(p.category,'gerente') in ('gerente','costureiro')
    loop
      insert into public.salary_edit_notices
        (user_id,actor_id,actor_name,kind,summary,before_data,after_data)
      values (v_person.id,v_actor,coalesce(v_actor_name,'Patrões'),
        'bonus_padrao',
        'Valor do bônus padrão editado pelos patrões: '||
        public.brl(v_before.bonus_per_piece)||' → '||public.brl(p_bonus)||
        ' por peça; equipe '||v_before.people||' → '||p_people||
        ' pessoas.',
        jsonb_build_object('bonus_padrao_por_peca',v_before.bonus_per_piece,
          'pessoas',v_before.people),
        jsonb_build_object('bonus_padrao_por_peca',p_bonus,
          'pessoas',p_people,'editado_por',v_actor_name))
      returning id into v_notice;
      perform public.notify_insert(v_person.id,'valor_editado',
        'Valor do bônus padrão editado pelos patrões',
        'Bônus padrão '||public.brl(v_before.bonus_per_piece)||' → '||
        public.brl(p_bonus)||' por peça. Editado por '||
        coalesce(v_actor_name,'Patrões')||'.',
        'costureiro',v_notice,'valor-editado:'||v_notice::text);
    end loop;
  end if;
  return true;
end $$;
revoke all on function public.edit_default_bonus(numeric,int)
  from public, anon;
grant execute on function public.edit_default_bonus(numeric,int)
  to authenticated;

-- Tempo real: pagamento, aviso de valor e falta aparecem sem atualizar.
do $$
declare t text;
begin
  foreach t in array array['cut_payments','salary_edit_notices',
                           'cut_absences'] loop
    if not exists (select 1 from pg_publication_tables
                   where pubname='supabase_realtime'
                     and schemaname='public' and tablename=t) then
      execute format(
        'alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;

-- 10) Prioridade dos Patrões: recado e sugestão deles sobem com destaque
--     e aviso no sininho conforme o destino. Recado selecionado continua
--     só para quem foi marcado (dono/gerente não furam a seleção).
--     Sugestão de pacotes avisa dono e gerentes. Sugestão geral continua
--     só do dono, como o João pediu.
create or replace function public.notify_message_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare autor text; categoria text; prioridade boolean;
begin
  select full_name, category into autor, categoria
    from public.profiles where id=new.author_id;
  prioridade := categoria='patroes';
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'recado',
         case when prioridade
              then '⭐ Prioridade dos Patrões: recado de '||coalesce(autor,'Patrões')
              else 'Recado de '||coalesce(autor,'equipe') end,
         new.text,'recado',new.id,'recado:'||new.id::text
  from public.profiles p
  where (p.status='approved'
         or lower(p.email)='joaopaulomarcelino60@gmail.com')
    and p.id<>new.author_id
    and (new.recipient_ids is null or p.id=any(new.recipient_ids))
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_message_insert on public.messages;
create trigger notifications_message_insert after insert on public.messages
  for each row execute function public.notify_message_insert();

create or replace function public.notify_package_suggestion_insert()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'sugestao_pacotes',
         '⭐ Prioridade dos Patrões: sugestão de pacotes',
         coalesce(new.author_name,'Patrões')||' sugeriu pacotes em "'||
         new.cut_title||'". Toque para aceitar ou recusar.',
         'recado',new.id,'sugestao-pacotes:'||new.id::text
  from public.profiles p
  where (lower(p.email)='joaopaulomarcelino60@gmail.com'
         or (p.status='approved' and p.category='gerente'))
    and p.id<>new.author_id
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
drop trigger if exists notifications_package_suggestion_insert
  on public.package_suggestions;
create trigger notifications_package_suggestion_insert
  after insert on public.package_suggestions
  for each row execute function public.notify_package_suggestion_insert();

create or replace function public.notify_suggestion_insert() returns trigger
language plpgsql security definer set search_path = public as $$
declare dono uuid; categoria text;
begin
  select id into dono from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  select category into categoria from public.profiles where id=new.user_id;
  if dono is not null and dono<>new.user_id then
    perform public.notify_insert(dono,'sugestao',
      case when categoria='patroes'
           then '⭐ Prioridade dos Patrões: sugestão nova'
           else 'Sugestão nova' end,
      new.name||' enviou uma sugestão. Toque para ler.','sugestao',new.id,
      'sugestao:'||new.id::text);
  end if;
  return new;
end $$;
drop trigger if exists notifications_suggestion_insert on public.suggestions;
create trigger notifications_suggestion_insert after insert on public.suggestions
  for each row execute function public.notify_suggestion_insert();
-- Fim da seção da versão 72.

-- ---------- Versão 73: contas explicadas nos salários dos Patrões/dono (2026-12-31) ----------
-- Só amplia patroes_payroll (mesma trava: só Patrões e dono) com a conta
-- por pessoa e por corte: peças × valor = base; bônus ÷ participantes;
-- extra de quem faltou; pré-total; pago/a receber; somas da semana.
-- Auxiliar/diária/semana continuam sem bônus de costureiro na tela.
-- Idempotente, não apaga dados.
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.paid_at, co.paid_by,
             co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, c.title, c.status, c.created_at, b.bonus_per_piece,
             b.people, a.faltaram, a.valor_falta, cp.paid
  ),
  detalhe as (
    select pe.id as user_id, co.id as cut_id, co.title, co.status,
           co.created_at, co.pecas, co.bonus_per_piece, co.valor_falta,
           co.paid,
           greatest(1, co.people -
             least(co.faltaram, greatest(0, co.people - 1)))
             as participantes,
           exists (select 1 from public.cut_absences x
                   where x.cut_id=co.id and x.user_id=pe.id) as faltou,
           coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                    pe.piece_value) as piece_value_cut,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * coalesce(
                  nullif(pe.piece_values ->> co.id::text,'')::numeric,
                  pe.piece_value) end as base,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.bonus_per_piece /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as bonus_share,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.valor_falta /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as extra
    from pessoas pe cross join cortes_semana co
  ),
  valores as (
    select pe.*,
      coalesce(sum(d.base + d.bonus_share + d.extra),0) as ganho_cortes,
      coalesce(sum(case when d.paid
        then d.base + d.bonus_share + d.extra else 0 end),0)
        as recebido_cortes,
      coalesce(sum(d.base),0) as base_semana,
      coalesce(sum(d.bonus_share),0) as bonus_semana,
      coalesce(sum(d.extra),0) as extra_semana,
      coalesce(jsonb_agg(jsonb_build_object(
        'cut_id', d.cut_id, 'title', d.title, 'status', d.status,
        'pecas', d.pecas, 'piece_value_cut', d.piece_value_cut,
        'bonus_per_piece', d.bonus_per_piece,
        'participantes', d.participantes, 'valor_falta', d.valor_falta,
        'faltou', d.faltou, 'paid', d.paid,
        'base', round(d.base,2), 'bonus_share', round(d.bonus_share,2),
        'extra', round(d.extra,2),
        'pretotal', round(d.base + d.bonus_share + d.extra,2)
      ) order by d.created_at) filter (where d.cut_id is not null),
        '[]'::jsonb) as cortes_detalhe
    from pessoas pe
    left join detalhe d on d.user_id = pe.id
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value,
           'ganho_cortes', round(v.ganho_cortes,2),
           'base_semana', round(v.base_semana,2),
           'bonus_semana', round(v.bonus_semana,2),
           'extra_semana', round(v.extra_semana,2),
           'cortes_detalhe', v.cortes_detalhe,
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;
-- Fim da seção da versão 73.

-- ---------- Versão 74: Pix CNPJ no perfil + copiar na folha (2026-12-31) ----------
-- Cada pessoa cadastra na Conta a própria chave Pix, sempre CNPJ (aqui só
-- funciona Pix CNPJ; CPF não). Patrões e dono veem na folha de salários e
-- copiam com um toque para pagar. Privacidade no servidor: só a própria
-- pessoa, Patrões e dono leem; gerente/costureiro/auxiliar não leem o Pix
-- de outra pessoa. Aviso na tela até 3 jan 2027; a partir de 4 jan 2027 o
-- cadastro é obrigatório para continuar (pagamento não será por CPF), sem
-- travar o dono de entrar para administrar/recuperar.
-- Idempotente, não apaga dados. Exige a v73 já rodada.
create table if not exists public.pix_keys (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  pix_cnpj text not null check (pix_cnpj ~ '^[0-9]{14}$'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.pix_keys enable row level security;

-- Validação de CNPJ no servidor (formato + dígitos verificadores).
create or replace function public.cnpj_valido(p_cnpj text)
returns boolean language plpgsql immutable set search_path = public as $$
declare d text := regexp_replace(coalesce(p_cnpj,''), '[^0-9]', '', 'g');
        soma int; r int; i int; dv1 int; dv2 int;
        pesos1 int[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
        pesos2 int[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
begin
  if length(d) <> 14 or d ~ '^(.)\1{13}$' then return false; end if;
  soma := 0;
  for i in 1..12 loop soma := soma + substr(d,i,1)::int * pesos1[i]; end loop;
  r := soma % 11; dv1 := case when r < 2 then 0 else 11 - r end;
  if dv1 <> substr(d,13,1)::int then return false; end if;
  soma := 0;
  for i in 1..13 loop soma := soma + substr(d,i,1)::int * pesos2[i]; end loop;
  r := soma % 11; dv2 := case when r < 2 then 0 else 11 - r end;
  return dv2 = substr(d,14,1)::int;
end $$;
revoke all on function public.cnpj_valido(text) from public, anon;
grant execute on function public.cnpj_valido(text) to authenticated;

-- RLS direta: lê só a própria pessoa ou Patrões/dono; escreve só a própria.
drop policy if exists pix_keys_select on public.pix_keys;
create policy pix_keys_select on public.pix_keys for select to authenticated
  using (user_id = auth.uid() or public.is_patroes());
drop policy if exists pix_keys_insert on public.pix_keys;
create policy pix_keys_insert on public.pix_keys for insert to authenticated
  with check (user_id = auth.uid() and public.cnpj_valido(pix_cnpj));
drop policy if exists pix_keys_update on public.pix_keys;
create policy pix_keys_update on public.pix_keys for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.cnpj_valido(pix_cnpj));
drop policy if exists pix_keys_delete on public.pix_keys;
create policy pix_keys_delete on public.pix_keys for delete to authenticated
  using (user_id = auth.uid());
revoke all on public.pix_keys from public, anon;
grant select, insert, update, delete on public.pix_keys to authenticated;

-- Ler o próprio Pix (Conta/baixar dados). Nunca o de outra pessoa.
create or replace function public.my_pix_key()
returns text language sql stable security definer set search_path = public as $$
  select pix_cnpj from public.pix_keys where user_id = auth.uid()
$$;
revoke all on function public.my_pix_key() from public, anon;
grant execute on function public.my_pix_key() to authenticated;

-- Salvar/apagar o próprio Pix. Vazio apaga. Histórico do dono registra a
-- ação sem guardar o número do CNPJ.
create or replace function public.set_my_pix_key(p_pix_cnpj text)
returns text language plpgsql security definer set search_path = public as $$
declare d text := regexp_replace(coalesce(p_pix_cnpj,''), '[^0-9]', '', 'g');
        v_nome text; v_tinha boolean;
begin
  if auth.uid() is null then raise exception 'faça login para salvar o Pix'; end if;
  select full_name into v_nome from public.profiles where id = auth.uid();
  if v_nome is null then raise exception 'perfil não encontrado'; end if;
  select exists(select 1 from public.pix_keys where user_id = auth.uid())
    into v_tinha;
  if d = '' then
    delete from public.pix_keys where user_id = auth.uid();
    if v_tinha then
      perform public.audit_event(auth.uid(), auth.uid(), 'pix_removido',
        'perfil', auth.uid()::text,
        'Removeu o Pix CNPJ do perfil: ' || v_nome,
        jsonb_build_object('pix_cnpj_cadastrado', true),
        jsonb_build_object('pix_cnpj_cadastrado', false));
    end if;
    return null;
  end if;
  if not public.cnpj_valido(d) then
    raise exception 'CNPJ inválido: confira os 14 números. Pix de CPF não funciona aqui.';
  end if;
  insert into public.pix_keys (user_id, pix_cnpj)
  values (auth.uid(), d)
  on conflict (user_id) do update
    set pix_cnpj = excluded.pix_cnpj, updated_at = now();
  perform public.audit_event(auth.uid(), auth.uid(),
    case when v_tinha then 'pix_atualizado' else 'pix_cadastrado' end,
    'perfil', auth.uid()::text,
    case when v_tinha then 'Atualizou o Pix CNPJ do perfil: '
         else 'Cadastrou o Pix CNPJ no perfil: ' end || v_nome,
    jsonb_build_object('pix_cnpj_cadastrado', v_tinha),
    jsonb_build_object('pix_cnpj_cadastrado', true));
  return d;
end $$;
revoke all on function public.set_my_pix_key(text) from public, anon;
grant execute on function public.set_my_pix_key(text) to authenticated;

-- Regras novas (Pix CNPJ): aceite uma vez nesta versão.
create or replace function public.my_consent_status()
returns table (consent_version text, consent_at timestamptz, termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.consent_version, p.consent_at,
         (p.consent_version = '2026-12-31-v74')
  from public.profiles p
  where p.id = auth.uid()
$$;
revoke all on function public.my_consent_status() from public, anon;
grant execute on function public.my_consent_status() to authenticated;
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at, (p.consent_version = '2026-12-31-v74')
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;
create or replace function public.audit_profiles() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_actor uuid := coalesce(auth.uid(), new.id); v_summary text;
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(v_actor,new.id,'perfil_criado','perfil',
      new.id::text,'Criou conta: '||new.full_name,
      '{}'::jsonb,
      jsonb_build_object('nome',new.full_name,'status',new.status,
        'categoria',public.audit_category_label(new.category),
        'termos_aceitos',new.consent_version='2026-12-31-v74'));
    return new;
  end if;
  if old.full_name is not distinct from new.full_name
     and old.status is not distinct from new.status
     and old.category is not distinct from new.category
     and old.consent_version is not distinct from new.consent_version
     and old.photo_data is not distinct from new.photo_data then
    return new;
  end if;
  v_summary := case
    when old.consent_version is distinct from new.consent_version
         and new.consent_version='2026-12-31-v74'
      then 'Aceitou privacidade e regras de uso: '||new.full_name
    when old.status is distinct from new.status and new.status='approved'
      then 'Aprovou/desbloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='blocked'
      then 'Bloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='rejected'
      then 'Recusou cadastro: '||new.full_name
    when old.category is distinct from new.category
      then 'Mudou categoria de '||new.full_name||' para '||
           public.audit_category_label(new.category)
    when old.full_name is distinct from new.full_name
      then 'Mudou nome do perfil: '||new.full_name
    else 'Alterou perfil: '||new.full_name end;
  perform public.audit_event(v_actor,new.id,'perfil_alterado','perfil',
    new.id::text,v_summary,
    jsonb_build_object('nome',old.full_name,'status',old.status,
      'categoria',public.audit_category_label(old.category),
      'termos_aceitos',old.consent_version='2026-12-31-v74'),
    jsonb_build_object('nome',new.full_name,'status',new.status,
      'categoria',public.audit_category_label(new.category),
      'termos_aceitos',new.consent_version='2026-12-31-v74'));
  return new;
end $$;
drop trigger if exists audit_profiles_trg on public.profiles;
create trigger audit_profiles_trg after insert or update on public.profiles
  for each row execute function public.audit_profiles();

-- Folha dos Patrões/dono passa a trazer o Pix CNPJ de cada pessoa (mesma
-- trava is_patroes(): gerente/costureiro/auxiliar não recebem folha nem Pix
-- alheio). Contas explicadas da v73 preservadas.
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.paid_at, co.paid_by,
             co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, b.bonus_per_piece, b.people, a.faltaram,
             a.valor_falta, cp.paid
  ),
  valores as (
    select pe.*,
      coalesce(sum(case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        ) end),0) as ganho_cortes,
      coalesce(sum(case
        when not co.paid
          or pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        ) end),0) as recebido_cortes
    from pessoas pe
    left join cortes_semana co on true
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values, pe.pix_cnpj
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value, 'pix_cnpj', v.pix_cnpj,
           'ganho_cortes', round(v.ganho_cortes,2),
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;
-- Fim da seção da versão 74.


-- ---------- Versão 77: cargo visível Administrador (2026-12-31) ----------
-- Só o rótulo: permissões, email master e categorias gravadas não mudam.
-- Marcador público para a equipe ver o selo Administrador sem ler o email
-- de outra pessoa. Idempotente, não apaga dados.
alter table public.profiles
  add column if not exists administrador boolean
  generated always as (lower(email) = 'joaopaulomarcelino60@gmail.com') stored;
grant select (administrador) on public.profiles to authenticated;
-- Fim da seção da versão 77.

-- ---------- Versão 78: conferência antes de pagar + push no celular ----------
-- Conferência: só tela, usando patroes_payroll (servidor já trava Patrões/
-- administrador; gerente não recebe folha). Aqui a folha volta a trazer
-- cortes_detalhe/base/bônus/extra da v73 (a v74 tinha perdido ao somar o
-- Pix), que a conferência e as contas explicadas usam.
-- Push: assinatura por aparelho com RLS (só a própria pessoa), gatilho nas
-- notifications existentes (destinatário já decidido no banco: recado
-- selecionado só marcados) chamando /api/push via pg_net com segredo
-- compartilhado guardado em tabela privada. claim_push marca uma vez só
-- (dedupe). Sem segredo configurado, gatilho não chama nada e o sininho
-- continua igual. Idempotente, não apaga dados.
create extension if not exists pg_net;

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  endpoint text not null unique check (char_length(endpoint) between 10 and 2000),
  p256dh text not null check (char_length(p256dh) between 10 and 500),
  auth text not null check (char_length(auth) between 5 and 500),
  user_agent text check (user_agent is null or char_length(user_agent) <= 240),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_push_subscriptions_user
  on public.push_subscriptions (user_id);
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from public, anon, authenticated;
grant select, insert, update, delete on public.push_subscriptions to authenticated;
drop policy if exists push_subscriptions_own on public.push_subscriptions;
create policy push_subscriptions_own on public.push_subscriptions
  for all using (user_id = auth.uid() and public.is_approved())
  with check (user_id = auth.uid() and public.is_approved());

-- Segredo compartilhado banco <-> /api/push. Tabela privada: ninguém lê
-- pela API. O valor é inserido UMA vez na publicação (SQL Editor, fora do
-- schema.sql e fora do chat) igual ao PUSH_WEBHOOK_SECRET da Vercel.
create table if not exists public.push_config (
  id boolean primary key default true check (id),
  webhook_secret text
);
alter table public.push_config enable row level security;
revoke all on public.push_config from public, anon, authenticated;
insert into public.push_config (id) values (true) on conflict (id) do nothing;

alter table public.notifications
  add column if not exists push_sent_at timestamptz;

-- Reivindica o envio uma vez só e devolve dados seguros + assinaturas do
-- destinatário. Exige o segredo: usuário comum não forja push para outro.
create or replace function public.claim_push(
  p_notification_id uuid, p_secret text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_secret text; v_notif record; v_assinaturas jsonb; v_nao_lidas int;
begin
  select webhook_secret into v_secret from public.push_config where id;
  if v_secret is null or v_secret = '' or p_secret is distinct from v_secret then
    raise exception 'segredo de push inválido';
  end if;
  update public.notifications
     set push_sent_at = now()
   where id = p_notification_id and push_sent_at is null
   returning * into v_notif;
  if v_notif.id is null then return null; end if; -- já enviado: dedupe
  select coalesce(jsonb_agg(jsonb_build_object(
           'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
    into v_assinaturas
    from public.push_subscriptions s
    join public.profiles p on p.id = s.user_id
   where s.user_id = v_notif.user_id
     and (p.status = 'approved'
          or lower(p.email) = 'joaopaulomarcelino60@gmail.com');
  select count(*)::int into v_nao_lidas
    from public.notifications
   where user_id = v_notif.user_id and read_at is null;
  return jsonb_build_object(
    'id', v_notif.id, 'kind', v_notif.kind, 'title', v_notif.title,
    'body', v_notif.body, 'target_tab', v_notif.target_tab,
    'target_id', v_notif.target_id, 'nao_lidas', v_nao_lidas,
    'assinaturas', v_assinaturas);
end $$;
revoke all on function public.claim_push(uuid,text) from public, anon;
grant execute on function public.claim_push(uuid,text) to authenticated, anon;

create or replace function public.push_remover_invalidas(
  p_secret text, p_endpoints text[])
returns int language plpgsql security definer set search_path = public as $$
declare v_secret text; v_n int;
begin
  select webhook_secret into v_secret from public.push_config where id;
  if v_secret is null or v_secret = '' or p_secret is distinct from v_secret then
    raise exception 'segredo de push inválido';
  end if;
  delete from public.push_subscriptions where endpoint = any(p_endpoints);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.push_remover_invalidas(text,text[]) from public, anon;
grant execute on function public.push_remover_invalidas(text,text[]) to authenticated, anon;

-- Gatilho: notificação nova (destinatário já decidido pelas regras do
-- sininho) chama o endpoint. Sem segredo/assinatura, não chama nada.
-- pg_net é assíncrono: falha de rede não trava quem mandou o recado.
create or replace function public.notify_push_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_secret text;
begin
  select webhook_secret into v_secret from public.push_config where id;
  if v_secret is null or v_secret = '' then return new; end if;
  if not exists (select 1 from public.push_subscriptions s
                  where s.user_id = new.user_id) then return new; end if;
  perform net.http_post(
    url := 'https://smart-producoes.vercel.app/api/push',
    body := jsonb_build_object('notification_id', new.id),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-push-secret', v_secret),
    timeout_milliseconds := 8000);
  return new;
exception when others then
  return new; -- push nunca pode travar recado/corte
end $$;
revoke all on function public.notify_push_trigger() from public, anon, authenticated;
drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications
  for each row execute function public.notify_push_trigger();

-- Regras novas (push/assinatura do aparelho): aceite uma vez nesta versão.
create or replace function public.my_consent_status()
returns table (consent_version text, consent_at timestamptz, termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.consent_version, p.consent_at,
         (p.consent_version = '2026-12-31-v78')
  from public.profiles p
  where p.id = auth.uid()
$$;
revoke all on function public.my_consent_status() from public, anon;
grant execute on function public.my_consent_status() to authenticated;
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at, (p.consent_version = '2026-12-31-v78')
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;

create or replace function public.audit_profiles() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_actor uuid := coalesce(auth.uid(), new.id); v_summary text;
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(v_actor,new.id,'perfil_criado','perfil',
      new.id::text,'Criou conta: '||new.full_name,
      '{}'::jsonb,
      jsonb_build_object('nome',new.full_name,'status',new.status,
        'categoria',public.audit_category_label(new.category),
        'termos_aceitos',new.consent_version='2026-12-31-v78'));
    return new;
  end if;
  if old.full_name is not distinct from new.full_name
     and old.status is not distinct from new.status
     and old.category is not distinct from new.category
     and old.consent_version is not distinct from new.consent_version
     and old.photo_data is not distinct from new.photo_data then
    return new;
  end if;
  v_summary := case
    when old.consent_version is distinct from new.consent_version
         and new.consent_version='2026-12-31-v78'
      then 'Aceitou privacidade e regras de uso: '||new.full_name
    when old.status is distinct from new.status and new.status='approved'
      then 'Aprovou/desbloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='blocked'
      then 'Bloqueou: '||new.full_name
    when old.status is distinct from new.status and new.status='rejected'
      then 'Recusou cadastro: '||new.full_name
    when old.category is distinct from new.category
      then 'Mudou categoria de '||new.full_name||' para '||
           public.audit_category_label(new.category)
    when old.full_name is distinct from new.full_name
      then 'Mudou nome do perfil: '||new.full_name
    else 'Alterou perfil: '||new.full_name end;
  perform public.audit_event(v_actor,new.id,'perfil_alterado','perfil',
    new.id::text,v_summary,
    jsonb_build_object('nome',old.full_name,'status',old.status,
      'categoria',public.audit_category_label(old.category),
      'termos_aceitos',old.consent_version='2026-12-31-v78'),
    jsonb_build_object('nome',new.full_name,'status',new.status,
      'categoria',public.audit_category_label(new.category),
      'termos_aceitos',new.consent_version='2026-12-31-v78'));
  return new;
end $$;
drop trigger if exists audit_profiles_trg on public.profiles;
create trigger audit_profiles_trg after insert or update on public.profiles
  for each row execute function public.audit_profiles();

-- Folha dos Patrões com contas explicadas restauradas (v73) + Pix (v74):
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.paid_at, co.paid_by,
             co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, b.bonus_per_piece, b.people, a.faltaram,
             a.valor_falta, cp.paid
  ),
  detalhe as (
    select pe.id as user_id, co.id as cut_id, co.title, co.status,
           co.created_at, co.pecas, co.bonus_per_piece, co.valor_falta,
           co.paid,
           greatest(1, co.people -
             least(co.faltaram, greatest(0, co.people - 1)))
             as participantes,
           exists (select 1 from public.cut_absences x
                   where x.cut_id=co.id and x.user_id=pe.id) as faltou,
           coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                    pe.piece_value) as piece_value_cut,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * coalesce(
                  nullif(pe.piece_values ->> co.id::text,'')::numeric,
                  pe.piece_value) end as base,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.bonus_per_piece /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as bonus_share,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.valor_falta /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as extra
    from pessoas pe cross join cortes_semana co
  ),
  valores as (
    select pe.*,
      coalesce(sum(d.base + d.bonus_share + d.extra),0) as ganho_cortes,
      coalesce(sum(case when d.paid
        then d.base + d.bonus_share + d.extra else 0 end),0)
        as recebido_cortes,
      coalesce(sum(d.base),0) as base_semana,
      coalesce(sum(d.bonus_share),0) as bonus_semana,
      coalesce(sum(d.extra),0) as extra_semana,
      coalesce(jsonb_agg(jsonb_build_object(
        'cut_id', d.cut_id, 'title', d.title, 'status', d.status,
        'pecas', d.pecas, 'piece_value_cut', d.piece_value_cut,
        'bonus_per_piece', d.bonus_per_piece,
        'participantes', d.participantes, 'valor_falta', d.valor_falta,
        'faltou', d.faltou, 'paid', d.paid,
        'base', round(d.base,2), 'bonus_share', round(d.bonus_share,2),
        'extra', round(d.extra,2),
        'pretotal', round(d.base + d.bonus_share + d.extra,2)
      ) order by d.created_at) filter (where d.cut_id is not null),
        '[]'::jsonb) as cortes_detalhe
    from pessoas pe
    left join detalhe d on d.user_id = pe.id
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values, pe.pix_cnpj
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value, 'pix_cnpj', v.pix_cnpj,
           'ganho_cortes', round(v.ganho_cortes,2),
           'base_semana', round(v.base_semana,2),
           'bonus_semana', round(v.bonus_semana,2),
           'extra_semana', round(v.extra_semana,2),
           'cortes_detalhe', v.cortes_detalhe,
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;
-- Fim da seção da versão 78.

-- ---------- Versão 79: meta diferenciada + push sem segredo no chat + termos uma vez ----------
-- Meta: meta batida só com peças finalizadas; aviso de 200 pelo total
-- em andamento+finalizado. Push: segredo nasce no banco, VAPID gravado
-- só pelo administrador via RPC, nada de variável na Vercel/chat.
-- Termos: quem aceitou v72/v74/v78 (ou 2026-12-30) não vê de novo.
-- Idempotente, não apaga dados, sem novo aceite obrigatório.
create extension if not exists pgcrypto;
create extension if not exists pg_net;

alter table public.push_config
  add column if not exists vapid_public text,
  add column if not exists vapid_private text,
  add column if not exists vapid_subject text,
  add column if not exists configured_at timestamptz,
  add column if not exists configured_by uuid;
alter table public.push_config enable row level security;
revoke all on public.push_config from public, anon, authenticated;
insert into public.push_config (id) values (true) on conflict (id) do nothing;
-- Segredo do gatilho gerado no banco, se ainda vazio. Nunca sai daqui:
-- só o gatilho lê e manda no cabeçalho para /api/push, e claim_push confere.
update public.push_config
   set webhook_secret = encode(gen_random_bytes(32), 'hex')
 where id and (webhook_secret is null or webhook_secret = '');

-- Público: só diz se está configurado e a chave PÚBLICA.
create or replace function public.push_public_config()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'configurado', coalesce(webhook_secret <> '' and vapid_public <> ''
      and vapid_private <> '', false),
    'chave_publica', case when webhook_secret <> '' and vapid_public <> ''
      and vapid_private <> '' then vapid_public else null end)
  from public.push_config where id
$$;
revoke all on function public.push_public_config() from public;
grant execute on function public.push_public_config() to anon, authenticated;

-- Setup/rotate VAPID: só João Administrador (is_owner pelo JWT no banco).
-- Devolve só configurado + chave pública; privada nunca volta.
create or replace function public.push_setup_vapid(
  p_public text, p_private text, p_subject text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.is_owner() then
    raise exception 'só o administrador configura as notificações do servidor';
  end if;
  if p_public is null or p_public !~ '^[A-Za-z0-9_-]{80,120}$'
     or p_private is null or p_private !~ '^[A-Za-z0-9_-]{40,60}$'
     or p_subject is null
     or p_subject !~ '^(mailto:[^[:space:]]+@[^[:space:]]+|https://[^[:space:]]+)$' then
    raise exception 'chaves de notificação inválidas';
  end if;
  insert into public.push_config (id) values (true) on conflict (id) do nothing;
  update public.push_config set
    vapid_public = p_public, vapid_private = p_private,
    vapid_subject = p_subject, configured_at = now(),
    configured_by = auth.uid(),
    webhook_secret = case when webhook_secret is null or webhook_secret = ''
      then encode(gen_random_bytes(32), 'hex') else webhook_secret end
  where id;
  return jsonb_build_object('configurado', true, 'chave_publica', p_public);
end $$;
revoke all on function public.push_setup_vapid(text,text,text) from public, anon;
grant execute on function public.push_setup_vapid(text,text,text) to authenticated;

-- claim_push v79: exige segredo e só então devolve VAPID + assinaturas.
create or replace function public.claim_push(
  p_notification_id uuid, p_secret text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_cfg record; v_notif record; v_assinaturas jsonb; v_nao_lidas int;
begin
  select * into v_cfg from public.push_config where id;
  if v_cfg.webhook_secret is null or v_cfg.webhook_secret = ''
     or p_secret is distinct from v_cfg.webhook_secret then
    raise exception 'segredo de push inválido';
  end if;
  update public.notifications
     set push_sent_at = now()
   where id = p_notification_id and push_sent_at is null
   returning * into v_notif;
  if v_notif.id is null then return null; end if; -- já enviado: dedupe
  select coalesce(jsonb_agg(jsonb_build_object(
           'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth)), '[]'::jsonb)
    into v_assinaturas
    from public.push_subscriptions s
    join public.profiles p on p.id = s.user_id
   where s.user_id = v_notif.user_id
     and (p.status = 'approved'
          or lower(p.email) = 'joaopaulomarcelino60@gmail.com');
  select count(*)::int into v_nao_lidas
    from public.notifications
   where user_id = v_notif.user_id and read_at is null;
  return jsonb_build_object(
    'id', v_notif.id, 'kind', v_notif.kind, 'title', v_notif.title,
    'body', v_notif.body, 'target_tab', v_notif.target_tab,
    'target_id', v_notif.target_id, 'nao_lidas', v_nao_lidas,
    'assinaturas', v_assinaturas,
    'vapid_publica', v_cfg.vapid_public,
    'vapid_privada', v_cfg.vapid_private,
    'vapid_subject', v_cfg.vapid_subject);
end $$;
revoke all on function public.claim_push(uuid,text) from public, anon;
grant execute on function public.claim_push(uuid,text) to authenticated, anon;

-- Gatilho só chama com segredo + VAPID + assinatura do destinatário.
create or replace function public.notify_push_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_cfg record;
begin
  select * into v_cfg from public.push_config where id;
  if v_cfg.webhook_secret is null or v_cfg.webhook_secret = ''
     or v_cfg.vapid_public is null or v_cfg.vapid_public = ''
     or v_cfg.vapid_private is null or v_cfg.vapid_private = '' then
    return new;
  end if;
  if not exists (select 1 from public.push_subscriptions s
                  where s.user_id = new.user_id) then return new; end if;
  perform net.http_post(
    url := 'https://smart-producoes.vercel.app/api/push',
    body := jsonb_build_object('notification_id', new.id),
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-push-secret', v_cfg.webhook_secret),
    timeout_milliseconds := 8000);
  return new;
exception when others then
  return new; -- push nunca pode travar recado/corte
end $$;
revoke all on function public.notify_push_trigger() from public, anon, authenticated;
drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications
  for each row execute function public.notify_push_trigger();

-- Teste de push: logado/aprovado cria aviso só para si (gatilho envia).
-- Sem chave privada na mão de usuário; trava de 30s contra spam.
create or replace function public.push_criar_teste()
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); v_cfg record;
begin
  if uid is null or not public.is_approved() then
    return jsonb_build_object('ok', false, 'codigo', 'SEM_LOGIN');
  end if;
  select * into v_cfg from public.push_config where id;
  if v_cfg.vapid_public is null or v_cfg.vapid_public = ''
     or v_cfg.vapid_private is null or v_cfg.vapid_private = '' then
    return jsonb_build_object('ok', false, 'codigo', 'PUSH_NAO_CONFIGURADO');
  end if;
  if not exists (select 1 from public.push_subscriptions where user_id = uid) then
    return jsonb_build_object('ok', false, 'codigo', 'SEM_ASSINATURA');
  end if;
  if exists (select 1 from public.notifications
              where user_id = uid and kind = 'conta'
                and dedupe_key like 'push-teste:%'
                and created_at > now() - interval '30 seconds') then
    return jsonb_build_object('ok', false, 'codigo', 'AGUARDE');
  end if;
  perform public.notify_insert(uid, 'conta', 'Smart Produções',
    'Notificação de teste: está funcionando neste aparelho ✓',
    'conta', null, 'push-teste:' || gen_random_uuid()::text);
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.push_criar_teste() from public, anon;
grant execute on function public.push_criar_teste() to authenticated;

-- Termos uma vez: aceites recentes valem; gravação pela própria pessoa
-- via RPC (não depende de grant/RLS da tabela), ninguém grava por outro.
create or replace function public.profiles_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.email := lower(trim(new.email));
    if new.email = 'joaopaulomarcelino60@gmail.com' then
      new.status := 'approved';
      if new.category is null then new.category := 'gerente'; end if;
    else
      new.status := 'pending';
      new.category := null;
    end if;
    return new;
  end if;
  new.id := old.id;
  new.email := old.email;
  new.created_at := old.created_at;
  -- Aceite: só a própria pessoa grava o seu, e só versão conhecida.
  if auth.uid() is distinct from old.id
     or new.consent_version is null
     or new.consent_version not in
       ('2026-12-30','2026-12-31-v72','2026-12-31-v74','2026-12-31-v78') then
    new.consent_version := old.consent_version;
    new.consent_at := old.consent_at;
  end if;
  if lower(old.email) = 'joaopaulomarcelino60@gmail.com' then
    new.status := 'approved';
    if new.category is null then new.category := 'gerente'; end if;
  elsif not public.is_owner() then
    new.status := old.status;
    new.category := old.category;
  end if;
  return new;
end $$;
drop trigger if exists profiles_guard_trg on public.profiles;
create trigger profiles_guard_trg before insert or update on public.profiles
  for each row execute function public.profiles_guard();

create or replace function public.aceitar_termos()
returns jsonb language plpgsql security definer set search_path = public as $$
declare uid uuid := auth.uid(); v_versao text; v_quando timestamptz;
begin
  if uid is null then raise exception 'sem login'; end if;
  select consent_version, consent_at into v_versao, v_quando
    from public.profiles where id = uid;
  if not found then raise exception 'perfil não encontrado'; end if;
  if v_versao in ('2026-12-30','2026-12-31-v72','2026-12-31-v74','2026-12-31-v78') then
    return jsonb_build_object('ok', true, 'consent_version', v_versao,
      'consent_at', v_quando, 'ja_aceito', true);
  end if;
  update public.profiles
     set consent_version = '2026-12-31-v78', consent_at = now()
   where id = uid
   returning consent_version, consent_at into v_versao, v_quando;
  return jsonb_build_object('ok', true, 'consent_version', v_versao,
    'consent_at', v_quando, 'ja_aceito', false);
end $$;
revoke all on function public.aceitar_termos() from public, anon;
grant execute on function public.aceitar_termos() to authenticated;

create or replace function public.my_consent_status()
returns table (consent_version text, consent_at timestamptz, termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.consent_version, p.consent_at,
         (p.consent_version in
           ('2026-12-30','2026-12-31-v72','2026-12-31-v74','2026-12-31-v78'))
  from public.profiles p
  where p.id = auth.uid()
$$;
revoke all on function public.my_consent_status() from public, anon;
grant execute on function public.my_consent_status() to authenticated;
drop function if exists public.owner_profiles();
create function public.owner_profiles()
returns table (id uuid, email text, full_name text, photo_data text,
               status text, category text, created_at timestamptz,
               termos_aceitos boolean)
language sql stable security definer set search_path = public as $$
  select p.id, p.email, p.full_name, p.photo_data, p.status, p.category,
         p.created_at,
         (p.consent_version in
           ('2026-12-30','2026-12-31-v72','2026-12-31-v74','2026-12-31-v78'))
  from public.profiles p
  where public.is_owner()
  order by p.created_at
$$;
revoke all on function public.owner_profiles() from public, anon;
grant execute on function public.owner_profiles() to authenticated;

-- Meta diferenciada no servidor: batida só finalizado; 200 pelo total.
create or replace function public.notify_my_goal(p_week_id uuid, p_kind text)
returns boolean language plpgsql security definer set search_path = public as $$
declare uid uuid:=auth.uid(); meta int; finalizadas bigint; total bigint; falta bigint;
begin
  if uid is null or not public.is_approved()
     or p_kind not in ('meta_batida','meta_200') then return false; end if;
  select goal into meta from public.weeks where id=p_week_id;
  if meta is null or meta<=0 then return false; end if;
  select coalesce(sum(p.qty) filter (where c.status='finalizado'),0),
         coalesce(sum(p.qty),0)
    into finalizadas, total
    from public.cuts c join public.packages p on p.cut_id=c.id and p.selected
   where c.week_id=p_week_id and c.status in ('andamento','finalizado');
  falta:=meta-total;
  if p_kind='meta_batida' and finalizadas>=meta then
    perform public.notify_insert(uid,'meta_batida','Meta batida 🎉',
      'Bateu a meta da semana com '||finalizadas::text||
      ' peças finalizadas.',
      'quadro',p_week_id,'meta-batida:'||p_week_id::text||':'||meta::text);
    return true;
  end if;
  if p_kind='meta_200' and total>0 and falta>0 and falta<=200 then
    perform public.notify_insert(uid,'meta_200','Quase lá 🎯',
      'Faltam '||falta::text||' peças para a meta de '||meta::text||
      ' contando o corte em andamento. A meta só bate quando finalizar; próximo da fila ainda não conta.',
      'quadro',p_week_id,'meta-200:'||p_week_id::text||':'||meta::text);
    return true;
  end if;
  return false;
end $$;
revoke all on function public.notify_my_goal(uuid,text) from public, anon;
grant execute on function public.notify_my_goal(uuid,text) to authenticated;
-- Fim da seção da versão 79.


-- ---------- Versão 82: corte pago travado; desbloquear só Patrões/administrador ----------
-- RODAR ESTA SEÇÃO INTEIRA, do marcador acima até o fim do arquivo, no
-- SQL Editor do Supabase, ANTES de publicar o index.html versão 82.
-- Idempotente, não apaga dados e sem novo aceite de termos.
-- Regra do João: marcou Pago, o corte trava. Para editar nome, pacotes,
-- status, bônus, faltas, passar resto ou apagar, Patrões ou o
-- administrador precisam desbloquear. Desbloquear NÃO apaga o pagamento.
-- Se depois mexer em dado que afeta valor, fica "conferir diferença" até
-- Patrões/administrador reconfirmarem (trava de novo) ou desfazerem o
-- pagamento. Gerente não desbloqueia, não reconfirma e não desfaz pago.
-- Pagamento parcial: só os cortes selecionados e pagos travam.

alter table public.cut_payments
  add column if not exists locked boolean not null default false,
  add column if not exists needs_review boolean not null default false,
  add column if not exists unlocked_at timestamptz,
  add column if not exists unlocked_by uuid references public.profiles(id),
  add column if not exists reconfirmed_at timestamptz,
  add column if not exists reconfirmed_by uuid references public.profiles(id),
  add column if not exists review_at timestamptz,
  add column if not exists review_by uuid references public.profiles(id),
  add column if not exists review_reason text;
-- Corte já pago antes da v82 nasce travado. unlocked_at impede rodar o
-- SQL de novo e travar outra vez um corte que os Patrões desbloquearam.
update public.cut_payments
   set locked = true
 where paid and not locked and unlocked_at is null;
update public.cut_payments
   set locked = false, needs_review = false
 where not paid and (locked or needs_review);
alter table public.cut_payments
  drop constraint if exists cut_payments_locked_paid_check;
alter table public.cut_payments
  add constraint cut_payments_locked_paid_check
  check ((not locked or paid) and (not needs_review or paid));
create index if not exists idx_cut_payments_locked_review
  on public.cut_payments (paid, locked, needs_review);

-- Sininho aceita as abas atuais, inclusive Funções do patrão.
alter table public.notifications
  drop constraint if exists notifications_target_tab_check;
alter table public.notifications
  add constraint notifications_target_tab_check
  check (target_tab in ('quadro','grafico','notinha','recado','costureiro',
    'patrao','sugestao','conta','usuarios'));
alter table public.notifications drop constraint if exists notifications_kind_check;
alter table public.notifications add constraint notifications_kind_check
  check (kind in ('corte_novo','corte_concluido','corte_andamento','recado',
    'corte_caminho','sugestao_pacotes','resposta_recado','meta_batida',
    'meta_200','semana_encerrando','semana_encerrada','sugestao','conta',
    'pagamento_corte','valor_editado'));

-- Aviso sem valores para gerente/Patrões/administrador. Quem fez recebe
-- cópia só se for o administrador, como nos avisos gerais.
create or replace function public.notify_cut_payment_roles(
  p_actor uuid, p_title text, p_body text, p_cut_id uuid, p_dedupe text)
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'pagamento_corte',left(p_title,160),left(p_body,700),
         'quadro',p_cut_id,left(p_dedupe,240)
  from public.profiles p
  where (lower(p.email)='joaopaulomarcelino60@gmail.com'
         or (p.status='approved' and p.category in ('gerente','patroes')))
    and (p_actor is null or p.id<>p_actor
         or lower(p.email)='joaopaulomarcelino60@gmail.com')
  on conflict (user_id,dedupe_key) do nothing;
end $$;
revoke all on function public.notify_cut_payment_roles(uuid,text,text,uuid,text)
  from public, anon, authenticated;

-- Marca "conferir diferença" uma vez, com histórico e aviso sem valores.
create or replace function public.mark_cut_payment_review(
  p_cut_id uuid, p_reason text)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_cut record; v_actor uuid := auth.uid(); v_actor_name text;
begin
  update public.cut_payments
     set needs_review = true,
         review_at = now(),
         review_by = v_actor,
         review_reason = left(coalesce(p_reason,'edição depois do pagamento'),240),
         updated_by = coalesce(v_actor,updated_by),
         updated_at = now()
   where cut_id = p_cut_id and paid and not needs_review
   returning cut_id into v_cut;
  if v_cut.cut_id is null then return false; end if;
  select c.title, c.week_id into v_cut from public.cuts c where c.id = p_cut_id;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  perform public.audit_event(v_actor,null,'corte_pago_conferir',
    'pagamento_corte',p_cut_id::text,
    'Editou dado que afeta o valor do corte pago "'||coalesce(v_cut.title,'corte')||
    '"; pagamento ficou para conferir diferença',
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','conferir_diferenca',false),
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','conferir_diferenca',true,
      'motivo',left(coalesce(p_reason,'edição depois do pagamento'),240),
      'editado_por',v_actor_name));
  perform public.notify_cut_payment_roles(v_actor,
    '⚠ Corte pago: conferir diferença',
    'O corte "'||coalesce(v_cut.title,'corte')||'" já estava pago e teve edição que pode mudar o valor. Patrões ou o administrador precisam conferir e reconfirmar, ou desfazer o pagamento.',
    p_cut_id,
    'pagamento-conferir:'||p_cut_id::text||':'||
      extract(epoch from now())::bigint::text);
  return true;
end $$;
revoke all on function public.mark_cut_payment_review(uuid,text)
  from public, anon, authenticated;

-- Trava central usada pelos gatilhos: vale para tela, RPC e API direta.
create or replace function public.assert_cut_editable(
  p_cut_id uuid, p_value_change boolean default false,
  p_reason text default 'edição depois do pagamento')
returns void language plpgsql security definer set search_path = public as $$
declare v_pay record; v_title text;
begin
  if p_cut_id is null then return; end if;
  select cp.paid, cp.locked, cp.needs_review into v_pay
  from public.cut_payments cp where cp.cut_id = p_cut_id
  for update;
  if not found or not coalesce(v_pay.paid,false) then return; end if;
  if coalesce(v_pay.locked,false) then
    select title into v_title from public.cuts where id = p_cut_id;
    raise exception '🔒 Corte pago e travado: "%" não pode ser editado. Patrões ou o administrador precisam desbloquear o corte em Funções do patrão.',
      coalesce(v_title,'corte');
  end if;
  if coalesce(p_value_change,false) then
    perform public.mark_cut_payment_review(p_cut_id,p_reason);
  end if;
end $$;
revoke all on function public.assert_cut_editable(uuid,boolean,text)
  from public, anon, authenticated;

-- Corte: nome/status/fila/foto/semana etc. travam; mudar de semana afeta
-- a folha e marca conferir. Apagar corte pago exige desfazer pagamento.
create or replace function public.cut_paid_lock_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_pay record;
begin
  if tg_op = 'DELETE' then
    select paid, locked into v_pay from public.cut_payments
     where cut_id = old.id;
    if coalesce(v_pay.paid,false) then
      raise exception '🔒 Corte pago não pode ser apagado: "%" continua pago. Patrões ou o administrador precisam desfazer o pagamento antes de apagar.',
        old.title;
    end if;
    return old;
  end if;
  if new.week_id is distinct from old.week_id
     or new.title is distinct from old.title
     or new.photo_data is distinct from old.photo_data
     or new.photos_data is distinct from old.photos_data
     or new.cut_date is distinct from old.cut_date
     or new.target_qty is distinct from old.target_qty
     or new.size_min is distinct from old.size_min
     or new.size_max is distinct from old.size_max
     or new.status is distinct from old.status
     or new.ordem is distinct from old.ordem
     or new.finished_photo_data is distinct from old.finished_photo_data
     or new.finished_photo_at is distinct from old.finished_photo_at
     or new.finished_by is distinct from old.finished_by
     or new.finished_ai_summary is distinct from old.finished_ai_summary then
    perform public.assert_cut_editable(old.id,
      new.week_id is distinct from old.week_id,
      'corte mudou de semana depois do pagamento');
  end if;
  return new;
end $$;
revoke all on function public.cut_paid_lock_guard()
  from public, anon, authenticated;
drop trigger if exists cut_paid_lock_guard_trg on public.cuts;
create trigger cut_paid_lock_guard_trg
  before update or delete on public.cuts
  for each row execute function public.cut_paid_lock_guard();

-- Pacotes: selecionar/desmarcar, quantidade, tamanho, mover de corte
-- (passar resto), adicionar e apagar afetam valor.
create or replace function public.package_paid_lock_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.assert_cut_editable(new.cut_id,true,
      'pacote adicionado depois do pagamento');
    return new;
  elsif tg_op = 'DELETE' then
    perform public.assert_cut_editable(old.cut_id,true,
      'pacote apagado depois do pagamento');
    return old;
  end if;
  if new.cut_id is distinct from old.cut_id
     or new.size is distinct from old.size
     or new.qty is distinct from old.qty
     or new.selected is distinct from old.selected then
    perform public.assert_cut_editable(old.cut_id,true,
      'pacotes editados depois do pagamento');
    if new.cut_id is distinct from old.cut_id then
      perform public.assert_cut_editable(new.cut_id,true,
        'pacote movido para corte pago');
    end if;
  end if;
  return new;
end $$;
revoke all on function public.package_paid_lock_guard()
  from public, anon, authenticated;
drop trigger if exists package_paid_lock_guard_trg on public.packages;
create trigger package_paid_lock_guard_trg
  before insert or update or delete on public.packages
  for each row execute function public.package_paid_lock_guard();

-- Bônus do corte afeta valor.
create or replace function public.cut_bonus_paid_lock_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.assert_cut_editable(new.cut_id,true,
      'bônus definido depois do pagamento');
    return new;
  elsif tg_op = 'DELETE' then
    perform public.assert_cut_editable(old.cut_id,true,
      'bônus apagado depois do pagamento');
    return old;
  end if;
  if new.bonus_per_piece is distinct from old.bonus_per_piece
     or new.people is distinct from old.people then
    perform public.assert_cut_editable(old.cut_id,true,
      'bônus editado depois do pagamento');
  end if;
  return new;
end $$;
revoke all on function public.cut_bonus_paid_lock_guard()
  from public, anon, authenticated;
drop trigger if exists cut_bonus_paid_lock_guard_trg on public.cut_bonus;
create trigger cut_bonus_paid_lock_guard_trg
  before insert or update or delete on public.cut_bonus
  for each row execute function public.cut_bonus_paid_lock_guard();

-- Faltas afetam divisão do bônus e extra.
create or replace function public.cut_absence_paid_lock_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.assert_cut_editable(new.cut_id,true,
      'falta registrada depois do pagamento');
    return new;
  elsif tg_op = 'DELETE' then
    perform public.assert_cut_editable(old.cut_id,true,
      'falta removida depois do pagamento');
    return old;
  end if;
  if new.cut_id is distinct from old.cut_id
     or new.user_id is distinct from old.user_id
     or new.piece_value is distinct from old.piece_value then
    perform public.assert_cut_editable(old.cut_id,true,
      'falta editada depois do pagamento');
    if new.cut_id is distinct from old.cut_id then
      perform public.assert_cut_editable(new.cut_id,true,
        'falta movida para corte pago');
    end if;
  end if;
  return new;
end $$;
revoke all on function public.cut_absence_paid_lock_guard()
  from public, anon, authenticated;
drop trigger if exists cut_absence_paid_lock_guard_trg on public.cut_absences;
create trigger cut_absence_paid_lock_guard_trg
  before insert or update or delete on public.cut_absences
  for each row execute function public.cut_absence_paid_lock_guard();

-- Valor por peça global/específico também muda conta de corte pago.
-- Não trava salário futuro: marca conferir nos cortes pagos de semanas
-- não travadas. Diária/semana separadas não marcam corte.
create or replace function public.private_settings_paid_review() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_cut record; v_global boolean; v_keys text[];
begin
  if tg_op <> 'UPDATE' then return new; end if;
  if old.pay_type is distinct from new.pay_type
     and (old.pay_type = 'peca' or new.pay_type = 'peca') then
    v_global := true;
  else
    v_global := old.piece_value is distinct from new.piece_value
      and (old.pay_type = 'peca' or new.pay_type = 'peca');
  end if;
  select array_agg(k) into v_keys
  from (
    select key as k from jsonb_each(coalesce(old.piece_values,'{}'::jsonb))
    union
    select key as k from jsonb_each(coalesce(new.piece_values,'{}'::jsonb))
  ) chaves
  where coalesce(old.piece_values,'{}'::jsonb) -> k
        is distinct from coalesce(new.piece_values,'{}'::jsonb) -> k;
  if not coalesce(v_global,false) and coalesce(cardinality(v_keys),0) = 0 then
    return new;
  end if;
  for v_cut in
    select c.id
    from public.cuts c
    join public.weeks w on w.id = c.week_id
    join public.cut_payments cp on cp.cut_id = c.id and cp.paid
    where not w.locked
      and (v_global or c.id::text = any(v_keys))
  loop
    perform public.mark_cut_payment_review(v_cut.id,
      'valor por peça editado depois do pagamento');
  end loop;
  return new;
end $$;
revoke all on function public.private_settings_paid_review()
  from public, anon, authenticated;
drop trigger if exists private_settings_paid_review_trg
  on public.private_settings;
create trigger private_settings_paid_review_trg
  after update on public.private_settings
  for each row execute function public.private_settings_paid_review();

-- Desbloquear: só Patrões/administrador; pagamento continua registrado.
create or replace function public.unlock_cut_payment(p_cut_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_actor uuid := auth.uid(); v_actor_name text; v_cut record;
begin
  if v_actor is null or not public.is_patroes() then
    raise exception 'só Patrões ou o administrador desbloqueiam corte pago; gerente não desbloqueia';
  end if;
  select c.id, c.title, c.week_id, cp.paid, cp.locked, cp.needs_review
    into v_cut
  from public.cuts c
  left join public.cut_payments cp on cp.cut_id = c.id
  where c.id = p_cut_id
  for update of c;
  if v_cut.id is null then raise exception 'corte não encontrado'; end if;
  if not coalesce(v_cut.paid,false) then
    raise exception 'este corte ainda está a receber; não está travado por pagamento';
  end if;
  if not coalesce(v_cut.locked,false) then return false; end if;
  update public.cut_payments
     set locked = false, unlocked_at = now(), unlocked_by = v_actor,
         updated_by = v_actor, updated_at = now()
   where cut_id = p_cut_id;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  perform public.audit_event(v_actor,null,'corte_pago_desbloqueado',
    'pagamento_corte',p_cut_id::text,
    'Desbloqueou o corte pago "'||v_cut.title||'" para edição; pagamento continua registrado',
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','travado',true,
      'conferir_diferenca',coalesce(v_cut.needs_review,false)),
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','travado',false,
      'conferir_diferenca',coalesce(v_cut.needs_review,false),
      'desbloqueado_por',v_actor_name));
  perform public.notify_approved(v_actor,'pagamento_corte',
    '🔓 Corte pago desbloqueado',
    'O corte "'||v_cut.title||'" foi desbloqueado por '||
      coalesce(v_actor_name,'Patrões')||
      ' para edição. O pagamento continua registrado; se mexer em pacote, bônus, falta ou valor, Patrões ou o administrador precisam conferir a diferença.',
    'quadro',p_cut_id,
    'pagamento-desbloqueado:'||p_cut_id::text||':'||
      extract(epoch from now())::bigint::text);
  return true;
end $$;
revoke all on function public.unlock_cut_payment(uuid) from public, anon;
grant execute on function public.unlock_cut_payment(uuid) to authenticated;

-- Reconfirmar depois de conferir: trava de novo e limpa conferir.
create or replace function public.reconfirm_cut_payment(p_cut_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_actor uuid := auth.uid(); v_actor_name text; v_cut record;
begin
  if v_actor is null or not public.is_patroes() then
    raise exception 'só Patrões ou o administrador reconfirmam pagamento de corte';
  end if;
  select c.id, c.title, c.week_id, cp.paid, cp.locked, cp.needs_review
    into v_cut
  from public.cuts c
  left join public.cut_payments cp on cp.cut_id = c.id
  where c.id = p_cut_id
  for update of c;
  if v_cut.id is null then raise exception 'corte não encontrado'; end if;
  if not coalesce(v_cut.paid,false) then
    raise exception 'este corte está a receber; confirme o pagamento antes de travar';
  end if;
  if coalesce(v_cut.locked,false) and not coalesce(v_cut.needs_review,false) then
    return false;
  end if;
  update public.cut_payments
     set locked = true, needs_review = false,
         reconfirmed_at = now(), reconfirmed_by = v_actor,
         review_at = null, review_by = null, review_reason = null,
         updated_by = v_actor, updated_at = now()
   where cut_id = p_cut_id;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  perform public.audit_event(v_actor,null,'corte_pago_reconfirmado',
    'pagamento_corte',p_cut_id::text,
    'Conferiu e reconfirmou o pagamento do corte "'||v_cut.title||'"; corte travado de novo',
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','travado',coalesce(v_cut.locked,false),
      'conferir_diferenca',coalesce(v_cut.needs_review,false)),
    jsonb_build_object('corte',v_cut.title,
      'semana',public.audit_week_label(v_cut.week_id),
      'pagamento','pago','travado',true,'conferir_diferenca',false,
      'reconfirmado_por',v_actor_name));
  perform public.notify_approved(v_actor,'pagamento_corte',
    '🔒 Pagamento reconfirmado',
    'O pagamento do corte "'||v_cut.title||'" foi conferido e reconfirmado por '||
      coalesce(v_actor_name,'Patrões')||'. O corte travou de novo.',
    'quadro',p_cut_id,
    'pagamento-reconfirmado:'||p_cut_id::text||':'||
      extract(epoch from now())::bigint::text);
  return true;
end $$;
revoke all on function public.reconfirm_cut_payment(uuid) from public, anon;
grant execute on function public.reconfirm_cut_payment(uuid) to authenticated;

-- Confirmar/desfazer: confirmar trava só selecionados. Desfazer pago só
-- Patrões/administrador e destrava. Gerente pode marcar pago organizando,
-- mas não desbloqueia, não reconfirma e não desfaz.
create or replace function public.set_cut_payments(
  p_cut_ids uuid[], p_paid boolean)
returns int language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text;
  v_ids uuid[]; v_cut record; v_changed int := 0;
begin
  if v_actor is null or not (public.is_patroes() or public.is_manager()) then
    raise exception 'só Patrões, administrador ou gerente de produção mexem no pagamento dos cortes';
  end if;
  if not coalesce(p_paid,false) and not public.is_patroes() then
    raise exception 'só Patrões ou o administrador desfazem pagamento de corte pago; gerente não desbloqueia nem desfaz';
  end if;
  if p_cut_ids is null or cardinality(p_cut_ids) not between 1 and 100 then
    raise exception 'selecione pelo menos um corte';
  end if;
  select array_agg(distinct x) into v_ids from unnest(p_cut_ids) x;
  if exists (select 1 from unnest(v_ids) x
             left join public.cuts c on c.id = x where c.id is null) then
    raise exception 'corte não encontrado';
  end if;
  if not public.is_patroes() and exists (
    select 1 from public.cuts c
    join public.weeks w on w.id = c.week_id
    where c.id = any(v_ids) and w.locked) then
    raise exception 'semana travada: só Patrões ou o administrador corrigem o pagamento nela';
  end if;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  for v_cut in
    select c.id, c.title, c.week_id,
           coalesce(cp.paid,false) as paid_before,
           coalesce(cp.locked,false) as locked_before,
           coalesce(cp.needs_review,false) as review_before
    from public.cuts c
    left join public.cut_payments cp on cp.cut_id = c.id
    where c.id = any(v_ids)
    order by c.created_at
    for update of c
  loop
    if coalesce(p_paid,false) and v_cut.paid_before
       and (not v_cut.locked_before or v_cut.review_before) then
      if not public.is_patroes() then
        raise exception 'corte pago desbloqueado ou para conferir: só Patrões ou o administrador reconfirmam e travam de novo';
      end if;
      perform public.reconfirm_cut_payment(v_cut.id);
      v_changed := v_changed + 1;
    elsif v_cut.paid_before is distinct from coalesce(p_paid,false) then
      insert into public.cut_payments
        (cut_id,paid,paid_at,paid_by,locked,needs_review,
         unlocked_at,unlocked_by,reconfirmed_at,reconfirmed_by,
         review_at,review_by,review_reason,updated_by,updated_at)
      values (v_cut.id, coalesce(p_paid,false),
              case when p_paid then now() else null end,
              case when p_paid then v_actor else null end,
              coalesce(p_paid,false), false,
              null,null,null,null,null,null,null,
              v_actor, now())
      on conflict (cut_id) do update set
        paid = excluded.paid,
        paid_at = excluded.paid_at,
        paid_by = excluded.paid_by,
        locked = excluded.locked,
        needs_review = false,
        unlocked_at = null,
        unlocked_by = null,
        reconfirmed_at = null,
        reconfirmed_by = null,
        review_at = null,
        review_by = null,
        review_reason = null,
        updated_by = excluded.updated_by,
        updated_at = excluded.updated_at;
      v_changed := v_changed + 1;
      perform public.audit_event(v_actor,null,
        case when p_paid then 'corte_pago' else 'corte_pagamento_desfeito' end,
        'pagamento_corte',v_cut.id::text,
        case when p_paid
             then 'Confirmou pagamento do corte "'||v_cut.title||'"; corte travado'
             else 'Desfez pagamento do corte "'||v_cut.title||
                  '": voltou para a receber e destravou' end,
        jsonb_build_object('corte',v_cut.title,
          'semana',public.audit_week_label(v_cut.week_id),
          'pagamento',case when v_cut.paid_before then 'pago'
                           else 'a receber' end,
          'travado',v_cut.locked_before,
          'conferir_diferenca',v_cut.review_before),
        jsonb_build_object('corte',v_cut.title,
          'semana',public.audit_week_label(v_cut.week_id),
          'pagamento',case when p_paid then 'pago' else 'a receber' end,
          'travado',coalesce(p_paid,false),
          'conferir_diferenca',false,
          'confirmado_por',v_actor_name));
      perform public.notify_approved(v_actor,'pagamento_corte',
        case when p_paid then '🔒 Corte pago e travado'
             else 'Pagamento desfeito' end,
        case when p_paid
             then 'O corte "'||v_cut.title||'" foi marcado como pago e travado por '||
                  coalesce(v_actor_name,'Patrões')||
                  '. Para editar, Patrões ou o administrador precisam desbloquear.'
             else 'O pagamento do corte "'||v_cut.title||
                  '" foi desfeito por '||coalesce(v_actor_name,'Patrões')||
                  ', voltou para a receber e destravou.' end,
        'costureiro',v_cut.id,
        'pagamento:'||v_cut.id::text||':'||
          case when p_paid then 'pago-travado' else 'a-receber' end||':'||
          extract(epoch from now())::bigint::text);
    end if;
  end loop;
  return v_changed;
end $$;
revoke all on function public.set_cut_payments(uuid[],boolean)
  from public, anon;
grant execute on function public.set_cut_payments(uuid[],boolean)
  to authenticated;

-- Bônus por RPC também passa pela trava antes de gravar/avisar.
create or replace function public.edit_cut_bonus(
  p_cut_id uuid, p_bonus numeric, p_people int)
returns boolean language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text; v_cut record;
  v_before record; v_notice uuid; v_person record;
begin
  if v_actor is null
     or not (public.is_manager() or public.is_patroes()) then
    raise exception 'só gerente, Patrões ou administrador editam o bônus';
  end if;
  if p_bonus is null or p_bonus < 0 or p_bonus > 100
     or p_people is null or p_people not between 1 and 10 then
    raise exception 'confira o bônus e o total da equipe';
  end if;
  select c.id, c.title, c.week_id, w.locked into v_cut
  from public.cuts c join public.weeks w on w.id = c.week_id
  where c.id = p_cut_id;
  if v_cut.id is null then raise exception 'corte não encontrado'; end if;
  if v_cut.locked and not public.is_patroes() then
    raise exception 'semana travada: só Patrões ou o administrador editam o bônus nela';
  end if;
  select coalesce(b.bonus_per_piece,0) as bonus_per_piece,
         coalesce(b.people,6) as people into v_before
  from (select 1) um
  left join public.cut_bonus b on b.cut_id = p_cut_id;
  if v_before.bonus_per_piece = p_bonus and v_before.people = p_people then
    return false;
  end if;
  perform public.assert_cut_editable(p_cut_id,true,
    'bônus editado depois do pagamento');
  insert into public.cut_bonus (cut_id,bonus_per_piece,people,updated_at)
  values (p_cut_id,p_bonus,p_people,now())
  on conflict (cut_id) do update set
    bonus_per_piece = excluded.bonus_per_piece,
    people = excluded.people,
    updated_at = excluded.updated_at;
  if public.is_patroes() then
    select full_name into v_actor_name from public.profiles
     where id = v_actor;
    for v_person in
      select p.id from public.profiles p
      where (p.status='approved'
             or lower(p.email)='joaopaulomarcelino60@gmail.com')
        and coalesce(p.category,'gerente') in ('gerente','costureiro')
    loop
      insert into public.salary_edit_notices
        (user_id,actor_id,actor_name,kind,cut_id,summary,
         before_data,after_data)
      values (v_person.id,v_actor,coalesce(v_actor_name,'Patrões'),
        'bonus_corte',p_cut_id,
        'Valor do bônus editado pelos patrões no corte "'||v_cut.title||
        '": '||public.brl(v_before.bonus_per_piece)||' → '||
        public.brl(p_bonus)||' por peça; equipe '||v_before.people||
        ' → '||p_people||' pessoas.',
        jsonb_build_object('corte',v_cut.title,
          'bonus_por_peca',v_before.bonus_per_piece,
          'pessoas',v_before.people),
        jsonb_build_object('corte',v_cut.title,
          'bonus_por_peca',p_bonus,'pessoas',p_people,
          'editado_por',v_actor_name))
      returning id into v_notice;
      perform public.notify_insert(v_person.id,'valor_editado',
        'Valor do bônus editado pelos patrões',
        'Corte "'||v_cut.title||'": bônus '||
        public.brl(v_before.bonus_per_piece)||' → '||public.brl(p_bonus)||
        ' por peça. Editado por '||coalesce(v_actor_name,'Patrões')||'.',
        'costureiro',v_notice,'valor-editado:'||v_notice::text);
    end loop;
  end if;
  return true;
end $$;
revoke all on function public.edit_cut_bonus(uuid,numeric,int)
  from public, anon;
grant execute on function public.edit_cut_bonus(uuid,numeric,int)
  to authenticated;
-- Fim da seção da versão 82.

-- ---------- Versão 87: folha Patrões corrigida + botão Voltar ----------
-- Causa do erro visto na v86: a v78 redefiniu patroes_payroll, mas a
-- CTE cortes_semana deixou de selecionar title/status/created_at e a
-- CTE detalhe continuou usando co.title/co.status/co.created_at.
-- CREATE FUNCTION em PL/pgSQL aceita sem executar a consulta; por isso
-- o SQL deu Success e o erro só apareceu ao abrir Funções do patrão.
-- Esta seção redefine a mesma RPC com o contrato completo, sem mudar
-- permissão: continua só Patrões/administrador. Idempotente.
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           coalesce(cp.locked,false) as locked,
           coalesce(cp.needs_review,false) as needs_review,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.locked, cp.needs_review, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.locked, co.needs_review,
             co.paid_at, co.paid_by, co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'locked', t.locked, 'needs_review', t.needs_review,
           'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           case when coalesce(s.piece_value,0) > 0 then s.piece_value
                else 0.40 end as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram,
             a.valor_falta, cp.paid
  ),
  detalhe as (
    select pe.id as user_id, co.id as cut_id, co.title, co.status,
           co.created_at, co.pecas, co.bonus_per_piece, co.valor_falta,
           co.paid,
           greatest(1, co.people -
             least(co.faltaram, greatest(0, co.people - 1)))
             as participantes,
           exists (select 1 from public.cut_absences x
                   where x.cut_id=co.id and x.user_id=pe.id) as faltou,
           coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                    pe.piece_value) as piece_value_cut,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * coalesce(
                  nullif(pe.piece_values ->> co.id::text,'')::numeric,
                  pe.piece_value) end as base,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.bonus_per_piece /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as bonus_share,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.valor_falta /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as extra
    from pessoas pe cross join cortes_semana co
  ),
  valores as (
    select pe.*,
      coalesce(sum(d.base + d.bonus_share + d.extra),0) as ganho_cortes,
      coalesce(sum(case when d.paid
        then d.base + d.bonus_share + d.extra else 0 end),0)
        as recebido_cortes,
      coalesce(sum(d.base),0) as base_semana,
      coalesce(sum(d.bonus_share),0) as bonus_semana,
      coalesce(sum(d.extra),0) as extra_semana,
      coalesce(jsonb_agg(jsonb_build_object(
        'cut_id', d.cut_id, 'title', d.title, 'status', d.status,
        'pecas', d.pecas, 'piece_value_cut', d.piece_value_cut,
        'bonus_per_piece', d.bonus_per_piece,
        'participantes', d.participantes, 'valor_falta', d.valor_falta,
        'faltou', d.faltou, 'paid', d.paid,
        'base', round(d.base,2), 'bonus_share', round(d.bonus_share,2),
        'extra', round(d.extra,2),
        'pretotal', round(d.base + d.bonus_share + d.extra,2)
      ) order by d.created_at) filter (where d.cut_id is not null),
        '[]'::jsonb) as cortes_detalhe
    from pessoas pe
    left join detalhe d on d.user_id = pe.id
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values, pe.pix_cnpj
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value, 'pix_cnpj', v.pix_cnpj,
           'ganho_cortes', round(v.ganho_cortes,2),
           'base_semana', round(v.base_semana,2),
           'bonus_semana', round(v.bonus_semana,2),
           'extra_semana', round(v.extra_semana,2),
           'cortes_detalhe', v.cortes_detalhe,
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;
-- Fim da seção da versão 87.

-- ---------- Versão 88: Patrões na Notinha + destinatários da sugestão ----------
-- João liberou: Patrões veem todos os cortes lançados da semana atual e
-- da seguinte, sugerem pacotes em qualquer status e lançam/editam na
-- Notinha como gerente, respeitando semana travada e corte pago travado.
-- Ao sugerir pacotes, Patrões escolhem um, vários ou todos os gerentes;
-- só os escolhidos veem/decidem/recebem notificação (push segue a
-- notificação). João Administrador recebe cópia e, como administrador,
-- também pode decidir. Sugestões antigas sem destinatário continuam
-- visíveis para todos os gerentes. Idempotente; sem novo aceite de termos.

create or replace function public.proxima_semana_info()
returns table (year int, month int, week_no int)
language sql stable set search_path = public as $$
  select case when s.week_no < 4 then s.year
              when s.month < 12 then s.year else s.year + 1 end,
         case when s.week_no < 4 then s.month
              when s.month < 12 then s.month + 1 else 1 end,
         case when s.week_no < 4 then s.week_no + 1 else 1 end
  from public.semana_atual() s
$$;
revoke all on function public.proxima_semana_info() from public, anon;
grant execute on function public.proxima_semana_info() to authenticated;

create or replace function public.week_current_or_next(
  p_year int, p_month int, p_week_no int)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.semana_atual() s
     where s.year = p_year and s.month = p_month and s.week_no = p_week_no
    union all
    select 1 from public.proxima_semana_info() s
     where s.year = p_year and s.month = p_month and s.week_no = p_week_no
  )
$$;
revoke all on function public.week_current_or_next(int,int,int)
  from public, anon;
grant execute on function public.week_current_or_next(int,int,int)
  to authenticated;

create or replace function public.week_id_current_or_next(p_week_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.weeks w
     where w.id = p_week_id
       and public.week_current_or_next(w.year, w.month, w.week_no)
  )
$$;
revoke all on function public.week_id_current_or_next(uuid)
  from public, anon;
grant execute on function public.week_id_current_or_next(uuid)
  to authenticated;

create or replace function public.cut_current_or_next(p_cut_id uuid)
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.cuts c
     where c.id = p_cut_id
       and public.week_id_current_or_next(c.week_id)
  )
$$;
revoke all on function public.cut_current_or_next(uuid) from public, anon;
grant execute on function public.cut_current_or_next(uuid) to authenticated;

-- Quem edita corte: João Administrador, gerente de produção ou Patrões.
-- Não amplia salário, usuários, sugestões recebidas nem trava de semana:
-- essas funções continuam nas suas próprias regras.
create or replace function public.can_edit_cuts() returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_manager()
      or (public.my_status() = 'approved' and public.my_category() = 'patroes')
$$;
revoke all on function public.can_edit_cuts() from public, anon;
grant execute on function public.can_edit_cuts() to authenticated;

-- Criar semana destino: gerente/João como antes; Patrões só atual/seguinte;
-- aprovado comum continua só criando a semana atual se ela ainda não existe.
drop policy if exists weeks_insert on public.weeks;
create policy weeks_insert on public.weeks for insert with check (
  closed = false and locked = false
  and (
    public.is_manager()
    or (public.my_status() = 'approved' and public.my_category() = 'patroes'
        and public.week_current_or_next(year, month, week_no))
    or (public.is_approved() and (goal is null or goal = 2000)
        and exists (select 1 from public.semana_atual() s
                     where s.year = weeks.year and s.month = weeks.month
                       and s.week_no = weeks.week_no))
  )
);

-- Cortes: Patrões escrevem só na semana atual/seguinte e fora de semana
-- travada. Gerente continua como antes; João Administrador escreve em
-- qualquer semana. Corte pago travado continua barrado pelos gatilhos v82.
drop policy if exists cuts_insert on public.cuts;
create policy cuts_insert on public.cuts for insert with check (
  public.can_edit_cuts() and created_by = auth.uid()
  and (public.is_owner()
       or (not exists (select 1 from public.weeks w
                        where w.id = week_id and w.locked)
           and (public.is_manager()
                or public.week_id_current_or_next(week_id))))
);
drop policy if exists cuts_update on public.cuts;
create policy cuts_update on public.cuts for update
  using (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.weeks w
                          where w.id = week_id and w.locked)
             and (public.is_manager()
                  or public.week_id_current_or_next(week_id))))
  )
  with check (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.weeks w
                          where w.id = week_id and w.locked)
             and (public.is_manager()
                  or public.week_id_current_or_next(week_id))))
  );
drop policy if exists cuts_delete on public.cuts;
create policy cuts_delete on public.cuts for delete
  using (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.weeks w
                          where w.id = week_id and w.locked)
             and (public.is_manager()
                  or public.week_id_current_or_next(week_id))))
  );

-- Pacotes seguem a mesma regra do corte.
drop policy if exists packages_write on public.packages;
create policy packages_write on public.packages for all
  using (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.cuts c
                           join public.weeks w on w.id = c.week_id
                          where c.id = cut_id and w.locked)
             and (public.is_manager()
                  or public.cut_current_or_next(cut_id))))
  )
  with check (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.cuts c
                           join public.weeks w on w.id = c.week_id
                          where c.id = cut_id and w.locked)
             and (public.is_manager()
                  or public.cut_current_or_next(cut_id))))
  );

-- Bônus direto do lançamento/edição: mesma regra. A edição com aviso e
-- histórico continua pelas funções edit_cut_bonus/edit_default_bonus.
drop policy if exists bonus_write on public.cut_bonus;
create policy bonus_write on public.cut_bonus for all
  using (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.cuts c
                           join public.weeks w on w.id = c.week_id
                          where c.id = cut_id and w.locked)
             and (public.is_manager()
                  or public.cut_current_or_next(cut_id))))
  )
  with check (
    public.can_edit_cuts()
    and (public.is_owner()
         or (not exists (select 1 from public.cuts c
                           join public.weeks w on w.id = c.week_id
                          where c.id = cut_id and w.locked)
             and (public.is_manager()
                  or public.cut_current_or_next(cut_id))))
  );

-- Editar corte transacional também libera Patrões na atual/seguinte.
create or replace function public.update_cut_with_packages(
  p_cut_id uuid, p_title text, p_packages jsonb)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_week uuid; v_locked boolean; item jsonb; v_id uuid;
  v_size int; v_qty int; v_selected boolean; v_ids uuid[] := '{}';
begin
  if not public.can_edit_cuts() then
    raise exception 'só o administrador, o gerente de produção e os Patrões editam corte';
  end if;
  if p_title is null or char_length(trim(p_title)) not between 1 and 120 then
    raise exception 'nome do corte inválido';
  end if;
  if p_packages is null or jsonb_typeof(p_packages) <> 'array'
     or jsonb_array_length(p_packages) not between 1 and 100 then
    raise exception 'deixe pelo menos um pacote';
  end if;
  select c.week_id, w.locked into v_week, v_locked
    from public.cuts c join public.weeks w on w.id = c.week_id
   where c.id = p_cut_id
   for update of c;
  if v_week is null then raise exception 'corte não encontrado'; end if;
  if v_locked and not public.is_owner() then
    raise exception 'semana travada: só o João (administrador) edita corte nela';
  end if;
  if not public.is_manager()
     and not public.week_id_current_or_next(v_week) then
    raise exception 'Patrões editam corte da semana atual ou da semana seguinte';
  end if;
  perform public.assert_cut_editable(p_cut_id, true,
    'nome e pacotes editados depois do pagamento');
  for item in select * from jsonb_array_elements(p_packages) loop
    v_size := (item->>'size')::int;
    v_qty := (item->>'qty')::int;
    v_selected := coalesce((item->>'selected')::boolean, true);
    if v_size is null or v_size not in (34,36,38,40,42,44,46,48) then
      raise exception 'tamanho precisa ser par, de 34 a 48';
    end if;
    if v_qty is null or v_qty not between 1 and 100000 then
      raise exception 'quantidade de cada pacote precisa ser de 1 a 100000';
    end if;
    if item->>'id' is not null and item->>'id' <> '' then
      v_id := (item->>'id')::uuid;
      if v_id = any (v_ids) then raise exception 'pacote repetido na edição'; end if;
      if not exists (select 1 from public.packages
                      where id = v_id and cut_id = p_cut_id) then
        raise exception 'pacote não pertence a este corte';
      end if;
      v_ids := v_ids || v_id;
    end if;
  end loop;
  update public.cuts set title = trim(p_title) where id = p_cut_id;
  delete from public.packages
   where cut_id = p_cut_id and not (id = any (v_ids));
  for item in select * from jsonb_array_elements(p_packages) loop
    v_size := (item->>'size')::int;
    v_qty := (item->>'qty')::int;
    v_selected := coalesce((item->>'selected')::boolean, true);
    if item->>'id' is not null and item->>'id' <> '' then
      update public.packages
         set size = v_size, qty = v_qty, selected = v_selected
       where id = (item->>'id')::uuid and cut_id = p_cut_id;
    else
      insert into public.packages (cut_id, size, qty, selected)
      values (p_cut_id, v_size, v_qty, v_selected);
    end if;
  end loop;
  return true;
end $$;
revoke all on function public.update_cut_with_packages(uuid,text,jsonb)
  from public, anon;
grant execute on function public.update_cut_with_packages(uuid,text,jsonb)
  to authenticated;

-- Destinatários gerentes da sugestão de pacotes.
alter table public.package_suggestions
  add column if not exists recipient_ids uuid[] not null default '{}'::uuid[];
alter table public.package_suggestions
  add column if not exists recipient_names text[] not null default '{}'::text[];
create index if not exists idx_package_suggestions_recipients
  on public.package_suggestions using gin (recipient_ids);

-- Leitura: autor Patrões/João vê a própria; João vê cópia de todas;
-- gerente só vê se foi escolhido. Lista vazia = sugestão antiga, todos
-- os gerentes continuam vendo para não perder decisão pendente.
drop policy if exists package_suggestions_select on public.package_suggestions;
create policy package_suggestions_select on public.package_suggestions
  for select using (
    public.is_owner()
    or (public.is_patroes() and author_id = auth.uid())
    or (public.my_status() = 'approved' and public.my_category() = 'gerente'
        and (coalesce(cardinality(recipient_ids),0) = 0
             or auth.uid() = any (recipient_ids)))
  );
drop policy if exists package_suggestions_insert on public.package_suggestions;
create policy package_suggestions_insert on public.package_suggestions
  for insert with check (
    public.is_patroes() and author_id = auth.uid() and status = 'pending'
    and coalesce(cardinality(recipient_ids),0) between 1 and 50
  );

-- Guard: qualquer status, só semana atual/seguinte, corte pago travado não
-- recebe sugestão de mudança, destinatário precisa ser gerente aprovado,
-- sem repetir e sem ser o autor. Nomes vêm do perfil no servidor.
create or replace function public.package_suggestions_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_status text; v_title text; item jsonb; v_pkg record;
  v_mode text; v_suggested int; v_normalized jsonb := '[]'::jsonb;
  v_seen uuid[] := '{}'; v_recipient uuid; v_recipient_name text;
  v_recipients uuid[] := '{}'; v_recipient_names text[] := '{}';
  v_paid boolean; v_locked boolean;
begin
  if not public.is_patroes() then
    raise exception 'só quem está na categoria Patrões, ou o administrador, sugere pacotes';
  end if;
  new.author_id := auth.uid();
  new.status := 'pending';
  new.decided_by := null;
  new.decided_at := null;
  select c.status, c.title, coalesce(cp.paid,false), coalesce(cp.locked,false)
    into v_status, v_title, v_paid, v_locked
    from public.cuts c
    left join public.cut_payments cp on cp.cut_id = c.id
   where c.id = new.cut_id;
  if v_title is null then raise exception 'corte não encontrado'; end if;
  if not public.cut_current_or_next(new.cut_id) then
    raise exception 'só dá para sugerir pacote de corte da semana atual ou da semana seguinte';
  end if;
  if v_paid and v_locked then
    raise exception '🔒 Corte pago e travado: desbloqueie o corte antes de sugerir mudança de pacote';
  end if;
  if new.recipient_ids is null
     or coalesce(cardinality(new.recipient_ids),0) not between 1 and 50 then
    raise exception 'escolha pelo menos um gerente para receber e decidir a sugestão';
  end if;
  foreach v_recipient in array new.recipient_ids loop
    if v_recipient = new.author_id then
      raise exception 'o gerente escolhido não pode ser quem enviou a sugestão';
    end if;
    if v_recipient = any (v_recipients) then
      raise exception 'gerente escolhido repetido na sugestão';
    end if;
    select full_name into v_recipient_name
      from public.profiles
     where id = v_recipient and status = 'approved' and category = 'gerente';
    if v_recipient_name is null then
      raise exception 'escolha somente gerente de produção aprovado para receber a sugestão';
    end if;
    v_recipients := v_recipients || v_recipient;
    v_recipient_names := v_recipient_names || v_recipient_name;
  end loop;
  new.recipient_ids := v_recipients;
  new.recipient_names := v_recipient_names;
  select full_name into new.author_name
    from public.profiles where id = new.author_id;
  new.cut_title := v_title;
  if new.items is null or jsonb_typeof(new.items) <> 'array'
     or jsonb_array_length(new.items) not between 1 and 50 then
    raise exception 'marque pelo menos um pacote';
  end if;
  for item in select * from jsonb_array_elements(new.items) loop
    select p.id, p.size, p.qty into v_pkg
      from public.packages p
     where p.id = (item->>'package_id')::uuid and p.cut_id = new.cut_id;
    if v_pkg.id is null then
      raise exception 'pacote não pertence a este corte';
    end if;
    if v_pkg.id = any (v_seen) then
      raise exception 'pacote repetido na sugestão';
    end if;
    v_seen := v_seen || v_pkg.id;
    v_mode := item->>'mode';
    if v_mode = 'inteiro' then
      v_suggested := v_pkg.qty;
    elsif v_mode = 'metade' then
      if v_pkg.qty < 2 then
        raise exception 'pacote de 1 peça não tem metade';
      end if;
      v_suggested := floor(v_pkg.qty / 2.0)::int;
    elsif v_mode = 'quantidade' then
      v_suggested := (item->>'suggested_qty')::int;
      if v_suggested is null or v_suggested not between 1 and v_pkg.qty then
        raise exception 'quantidade sugerida fora do pacote';
      end if;
    else
      raise exception 'escolha inteiro, metade ou outra quantidade';
    end if;
    v_normalized := v_normalized || jsonb_build_array(jsonb_build_object(
      'package_id', v_pkg.id,
      'size', v_pkg.size,
      'mode', v_mode,
      'original_qty', v_pkg.qty,
      'suggested_qty', v_suggested,
      'remainder_qty', v_pkg.qty - v_suggested
    ));
  end loop;
  new.items := v_normalized;
  return new;
end $$;
revoke all on function public.package_suggestions_guard()
  from public, anon, authenticated;
drop trigger if exists package_suggestions_guard_trg on public.package_suggestions;
create trigger package_suggestions_guard_trg
  before insert on public.package_suggestions
  for each row execute function public.package_suggestions_guard();

-- Notificação/push: só gerentes escolhidos + cópia do João. Quem enviou
-- não recebe a própria notificação de decisão pendente.
create or replace function public.notify_package_suggestion_insert()
returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.notifications
    (user_id,kind,title,body,target_tab,target_id,dedupe_key)
  select p.id,'sugestao_pacotes',
         '⭐ Prioridade dos Patrões: sugestão de pacotes',
         coalesce(new.author_name,'Patrões')||' sugeriu pacotes em "'||
         new.cut_title||'". Para decidir: '||
         coalesce(array_to_string(new.recipient_names, ', '),'gerente escolhido')||
         '. Toque para aceitar ou recusar.',
         'recado',new.id,'sugestao-pacotes:'||new.id::text
  from public.profiles p
  where p.id <> new.author_id
    and (lower(p.email)='joaopaulomarcelino60@gmail.com'
         or (p.status='approved' and p.category='gerente'
             and p.id = any (new.recipient_ids)))
  on conflict (user_id,dedupe_key) do nothing;
  return new;
end $$;
revoke all on function public.notify_package_suggestion_insert()
  from public, anon, authenticated;
drop trigger if exists notifications_package_suggestion_insert
  on public.package_suggestions;
create trigger notifications_package_suggestion_insert
  after insert on public.package_suggestions
  for each row execute function public.notify_package_suggestion_insert();

-- Decisão: gerente escolhido (ou qualquer gerente nas antigas sem lista)
-- ou João Administrador na cópia dele. Gerente não escolhido não decide.
create or replace function public.decide_package_suggestion(
  p_suggestion_id uuid, p_accept boolean)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  sug record; item jsonb; v_pkg record; v_locked boolean;
  v_suggested int; v_owner uuid;
begin
  select * into sug from public.package_suggestions
   where id = p_suggestion_id for update;
  if sug.id is null then raise exception 'sugestão não encontrada'; end if;
  if not public.is_owner()
     and not (public.my_status() = 'approved'
              and public.my_category() = 'gerente'
              and (coalesce(cardinality(sug.recipient_ids),0) = 0
                   or auth.uid() = any (sug.recipient_ids))) then
    raise exception 'só o gerente escolhido, ou o administrador na cópia dele, decide esta sugestão de pacotes';
  end if;
  if sug.status <> 'pending' then
    raise exception 'essa sugestão já foi decidida';
  end if;
  select w.locked into v_locked
    from public.cuts c join public.weeks w on w.id = c.week_id
   where c.id = sug.cut_id;
  if v_locked and not public.is_owner() then
    raise exception 'semana travada: só o João (administrador) decide nela';
  end if;
  if p_accept then
    perform public.assert_cut_editable(sug.cut_id, true,
      'sugestão de pacotes aceita depois do pagamento');
    for item in select * from jsonb_array_elements(sug.items) loop
      select p.id, p.size, p.qty into v_pkg
        from public.packages p
       where p.id = (item->>'package_id')::uuid and p.cut_id = sug.cut_id
       for update;
      if v_pkg.id is null then
        raise exception 'pacote da sugestão não existe mais; recuse e peça nova sugestão';
      end if;
      v_suggested := (item->>'suggested_qty')::int;
      if v_pkg.qty <> (item->>'original_qty')::int
         or v_suggested is null or v_suggested not between 1 and v_pkg.qty then
        raise exception 'o pacote mudou depois da sugestão; recuse e peça nova sugestão';
      end if;
      if v_suggested = v_pkg.qty then
        update public.packages set selected = true where id = v_pkg.id;
      else
        update public.packages
           set qty = v_suggested, selected = true
         where id = v_pkg.id;
        insert into public.packages (cut_id, size, qty, selected)
        values (sug.cut_id, v_pkg.size, v_pkg.qty - v_suggested, false);
      end if;
    end loop;
  end if;
  update public.package_suggestions
     set status = case when p_accept then 'accepted' else 'rejected' end,
         decided_by = auth.uid(), decided_at = now()
   where id = p_suggestion_id;
  perform public.notify_insert(sug.author_id,'sugestao_pacotes',
    case when p_accept then 'Sugestão de pacotes aceita ✓'
         else 'Sugestão de pacotes recusada' end,
    case when p_accept
         then 'Sua sugestão em "'||sug.cut_title||'" foi aceita e aplicada. O resto ficou preservado.'
         else 'Sua sugestão em "'||sug.cut_title||'" foi recusada. A seleção real não mudou.' end,
    'recado',sug.id,'sugestao-pacotes-decidida:'||sug.id::text);
  select id into v_owner from public.profiles
   where lower(email)='joaopaulomarcelino60@gmail.com' limit 1;
  if v_owner is not null and v_owner <> auth.uid() and v_owner <> sug.author_id then
    perform public.notify_insert(v_owner,'sugestao_pacotes',
      case when p_accept then 'Cópia: sugestão de pacotes aceita ✓'
           else 'Cópia: sugestão de pacotes recusada' end,
      'A sugestão em "'||sug.cut_title||'", para '||
      coalesce(array_to_string(sug.recipient_names, ', '),'gerente escolhido')||
      case when p_accept then ', foi aceita e aplicada.'
           else ', foi recusada. A seleção real não mudou.' end,
      'recado',sug.id,'sugestao-pacotes-decidida-copia:'||sug.id::text);
  end if;
  return true;
end $$;
revoke all on function public.decide_package_suggestion(uuid,boolean)
  from public, anon;
grant execute on function public.decide_package_suggestion(uuid,boolean)
  to authenticated;

-- Histórico do João mostra para quais gerentes a sugestão foi.
create or replace function public.audit_package_suggestions() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.audit_event(new.author_id,new.author_id,
      'sugestao_pacotes_enviada','sugestao_pacotes',new.id::text,
      'Sugeriu pacotes em "'||new.cut_title||'" para '||
      coalesce(array_to_string(new.recipient_names, ', '),'gerente escolhido'),
      '{}'::jsonb,
      jsonb_build_object('corte',new.cut_title,'status',new.status,
        'itens',new.items,'gerentes_destinatarios',new.recipient_names));
    return new;
  end if;
  if old.status is not distinct from new.status then return new; end if;
  perform public.audit_event(auth.uid(),new.author_id,
    case when new.status='accepted'
         then 'sugestao_pacotes_aceita' else 'sugestao_pacotes_recusada' end,
    'sugestao_pacotes',new.id::text,
    case when new.status='accepted'
         then 'Aceitou sugestão de pacotes em "'||new.cut_title||'"'
         else 'Recusou sugestão de pacotes em "'||new.cut_title||'"' end,
    jsonb_build_object('corte',new.cut_title,'status',old.status,
      'itens',old.items,'gerentes_destinatarios',old.recipient_names),
    jsonb_build_object('corte',new.cut_title,'status',new.status,
      'itens',new.items,'gerentes_destinatarios',new.recipient_names));
  return new;
end $$;
revoke all on function public.audit_package_suggestions()
  from public, anon, authenticated;
drop trigger if exists audit_package_suggestions_trg
  on public.package_suggestions;
create trigger audit_package_suggestions_trg
  after insert or update on public.package_suggestions
  for each row execute function public.audit_package_suggestions();
-- Fim da seção da versão 88.

-- ---------- Versão 91: todas as contas em Funcionários + editar salário ----------
-- Idempotente. Patrões/João Administrador veem todas as contas criadas:
-- aprovado com salário na folha; aguardando/bloqueado/recusado identificado,
-- sem salário/Pix inventado e sem edição até aprovar. A lista de contas não
-- devolve email, salário nem Pix. Edição aceita qualquer valor válido >= 0
-- (inclusive baixar até R$ 0,00), avisa a pessoa no sininho/push e no valor,
-- com anterior/atual/quem/quando. Push continua sem valor na barra.

-- Remove tetos antigos das colunas de valor, mantendo só >= 0.
do $$
declare r record;
begin
  for r in
    select conname from pg_constraint
    where conrelid='public.private_settings'::regclass and contype='c'
      and (pg_get_constraintdef(oid) ilike '%piece_value%'
        or pg_get_constraintdef(oid) ilike '%daily_value%'
        or pg_get_constraintdef(oid) ilike '%weekly_value%')
  loop
    execute format('alter table public.private_settings drop constraint %I',r.conname);
  end loop;
end $$;
alter table public.private_settings
  alter column piece_value type numeric(10,2),
  alter column daily_value type numeric(10,2),
  alter column weekly_value type numeric(10,2);
alter table public.private_settings
  add constraint private_settings_piece_value_nonnegative
    check (piece_value >= 0),
  add constraint private_settings_daily_value_nonnegative
    check (daily_value >= 0),
  add constraint private_settings_weekly_value_nonnegative
    check (weekly_value >= 0);

-- Todas as contas (perfis criados), só Patrões/João. Sem email/salário/Pix.
create or replace function public.patroes_contas_funcionarios()
returns table (id uuid, full_name text, photo_data text, status text,
               category text, created_at timestamptz, administrador boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem as contas dos funcionários';
  end if;
  return query
    select p.id, p.full_name, p.photo_data, p.status, p.category, p.created_at,
           coalesce(p.administrador,false)
    from public.profiles p
    order by case p.status when 'pending' then 0 when 'blocked' then 1
               when 'rejected' then 2 else 3 end,
             p.full_name, p.created_at;
end $$;
revoke all on function public.patroes_contas_funcionarios() from public, anon;
grant execute on function public.patroes_contas_funcionarios() to authenticated;

-- Folha igual à v87, mas R$ 0,00 salvo é valor real; só sem registro usa 0,40.
create or replace function public.patroes_payroll(p_week_id uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cuts jsonb; v_people jsonb; v_diaria numeric;
begin
  if not public.is_patroes() then
    raise exception 'só Patrões e o administrador veem salários e total da equipe';
  end if;
  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           coalesce(s.piece_value,0.40) as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes as (
    select c.id, c.week_id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid,
           coalesce(cp.locked,false) as locked,
           coalesce(cp.needs_review,false) as needs_review,
           cp.paid_at, cp.paid_by, pp.full_name as paid_by_name
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    left join public.profiles pp on pp.id = cp.paid_by
    group by c.id, c.week_id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram, a.valor_falta,
             cp.paid, cp.locked, cp.needs_review, cp.paid_at, cp.paid_by, pp.full_name
  ),
  pessoa_corte as (
    select pe.id as user_id, co.id as cut_id, co.week_id, co.paid,
      case
        when pe.category not in ('gerente','costureiro')
          or pe.pay_type <> 'peca'
          or exists (select 1 from public.cut_absences x
                     where x.cut_id=co.id and x.user_id=pe.id)
        then 0::numeric
        else co.pecas * (
          coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                   pe.piece_value)
          + co.bonus_per_piece /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
          + co.valor_falta /
            greatest(1, co.people -
              least(co.faltaram, greatest(0, co.people - 1)))
        )
      end as valor
    from pessoas pe cross join cortes co
  ),
  totais_corte as (
    select co.*, coalesce(sum(pc.valor),0) as total_equipe
    from cortes co
    left join pessoa_corte pc on pc.cut_id = co.id
    group by co.id, co.week_id, co.title, co.status, co.created_at,
             co.pecas, co.bonus_per_piece, co.people, co.faltaram,
             co.valor_falta, co.paid, co.locked, co.needs_review,
             co.paid_at, co.paid_by, co.paid_by_name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'cut_id', t.id, 'week_id', t.week_id, 'title', t.title,
           'status', t.status, 'pecas', t.pecas,
           'bonus_per_piece', t.bonus_per_piece, 'people', t.people,
           'faltaram', t.faltaram,
           'participantes', greatest(1, t.people -
             least(t.faltaram, greatest(0, t.people - 1))),
           'total_equipe', round(t.total_equipe,2),
           'paid', t.paid, 'locked', t.locked, 'needs_review', t.needs_review,
           'paid_at', t.paid_at,
           'paid_by', t.paid_by, 'paid_by_name', t.paid_by_name
         ) order by t.created_at), '[]'::jsonb)
    into v_cuts
  from totais_corte t;

  with pessoas as (
    select p.id, p.full_name, p.category, p.status,
           coalesce(s.pay_type,
             case when p.category='auxiliar' then 'diaria' else 'peca' end)
             as pay_type,
           coalesce(s.piece_value,0.40) as piece_value,
           coalesce(s.daily_value,0) as daily_value,
           coalesce(s.weekly_value,0) as weekly_value,
           coalesce(s.piece_values,'{}'::jsonb) as piece_values,
           px.pix_cnpj
    from public.profiles p
    left join public.private_settings s on s.user_id = p.id
    left join public.pix_keys px on px.user_id = p.id
    where (p.status='approved'
           or lower(p.email)='joaopaulomarcelino60@gmail.com')
      and coalesce(p.category,'gerente') in ('gerente','costureiro','auxiliar')
  ),
  cortes_semana as (
    select c.id, c.title, c.status, c.created_at,
           coalesce(sum(pk.qty) filter (where pk.selected),0)::bigint
             as pecas,
           coalesce(b.bonus_per_piece,0) as bonus_per_piece,
           coalesce(b.people,6) as people,
           coalesce(a.faltaram,0) as faltaram,
           coalesce(a.valor_falta,0) as valor_falta,
           coalesce(cp.paid,false) as paid
    from public.cuts c
    left join public.packages pk on pk.cut_id = c.id
    left join public.cut_bonus b on b.cut_id = c.id
    left join (
      select cut_id, count(*)::int as faltaram,
             coalesce(sum(piece_value),0) as valor_falta
      from public.cut_absences group by cut_id
    ) a on a.cut_id = c.id
    left join public.cut_payments cp on cp.cut_id = c.id
    where p_week_id is not null and c.week_id = p_week_id
    group by c.id, c.title, c.status, c.created_at,
             b.bonus_per_piece, b.people, a.faltaram,
             a.valor_falta, cp.paid
  ),
  detalhe as (
    select pe.id as user_id, co.id as cut_id, co.title, co.status,
           co.created_at, co.pecas, co.bonus_per_piece, co.valor_falta,
           co.paid,
           greatest(1, co.people -
             least(co.faltaram, greatest(0, co.people - 1)))
             as participantes,
           exists (select 1 from public.cut_absences x
                   where x.cut_id=co.id and x.user_id=pe.id) as faltou,
           coalesce(nullif(pe.piece_values ->> co.id::text,'')::numeric,
                    pe.piece_value) as piece_value_cut,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * coalesce(
                  nullif(pe.piece_values ->> co.id::text,'')::numeric,
                  pe.piece_value) end as base,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.bonus_per_piece /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as bonus_share,
           case when pe.category not in ('gerente','costureiro')
                  or pe.pay_type <> 'peca'
                  or exists (select 1 from public.cut_absences x
                             where x.cut_id=co.id and x.user_id=pe.id)
                then 0::numeric
                else co.pecas * co.valor_falta /
                  greatest(1, co.people -
                    least(co.faltaram, greatest(0, co.people - 1)))
                end as extra
    from pessoas pe cross join cortes_semana co
  ),
  valores as (
    select pe.*,
      coalesce(sum(d.base + d.bonus_share + d.extra),0) as ganho_cortes,
      coalesce(sum(case when d.paid
        then d.base + d.bonus_share + d.extra else 0 end),0)
        as recebido_cortes,
      coalesce(sum(d.base),0) as base_semana,
      coalesce(sum(d.bonus_share),0) as bonus_semana,
      coalesce(sum(d.extra),0) as extra_semana,
      coalesce(jsonb_agg(jsonb_build_object(
        'cut_id', d.cut_id, 'title', d.title, 'status', d.status,
        'pecas', d.pecas, 'piece_value_cut', d.piece_value_cut,
        'bonus_per_piece', d.bonus_per_piece,
        'participantes', d.participantes, 'valor_falta', d.valor_falta,
        'faltou', d.faltou, 'paid', d.paid,
        'base', round(d.base,2), 'bonus_share', round(d.bonus_share,2),
        'extra', round(d.extra,2),
        'pretotal', round(d.base + d.bonus_share + d.extra,2)
      ) order by d.created_at) filter (where d.cut_id is not null),
        '[]'::jsonb) as cortes_detalhe
    from pessoas pe
    left join detalhe d on d.user_id = pe.id
    group by pe.id, pe.full_name, pe.category, pe.status, pe.pay_type,
             pe.piece_value, pe.daily_value, pe.weekly_value,
             pe.piece_values, pe.pix_cnpj
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', v.id, 'full_name', v.full_name,
           'category', v.category, 'pay_type', v.pay_type,
           'piece_value', v.piece_value,
           'daily_value', v.daily_value,
           'weekly_value', v.weekly_value, 'pix_cnpj', v.pix_cnpj,
           'ganho_cortes', round(v.ganho_cortes,2),
           'base_semana', round(v.base_semana,2),
           'bonus_semana', round(v.bonus_semana,2),
           'extra_semana', round(v.extra_semana,2),
           'cortes_detalhe', v.cortes_detalhe,
           'recebido_cortes', round(v.recebido_cortes,2),
           'falta_cortes', round(v.ganho_cortes - v.recebido_cortes,2),
           'valor_diaria_semana', round(case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2),
           'ganho_semana', round(v.ganho_cortes + case v.pay_type
             when 'diaria' then v.daily_value * 6
             when 'semana' then v.weekly_value else 0 end,2)
         ) order by v.full_name), '[]'::jsonb),
         coalesce(sum(case v.pay_type
           when 'diaria' then v.daily_value * 6
           when 'semana' then v.weekly_value else 0 end),0)
    into v_people, v_diaria
  from valores v;

  return jsonb_build_object(
    'cuts', v_cuts,
    'people', v_people,
    'diaria_semana_total', round(coalesce(v_diaria,0),2));
end $$;
revoke all on function public.patroes_payroll(uuid) from public, anon;
grant execute on function public.patroes_payroll(uuid) to authenticated;
-- Fim da seção da versão 87.

-- Edição de salário sem teto de negócio, com aviso completo à pessoa.
create or replace function public.patroes_edit_salary(
  p_user_id uuid, p_piece_value numeric,
  p_daily_value numeric, p_weekly_value numeric)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  v_actor uuid := auth.uid(); v_actor_name text; v_target record;
  v_before record; v_notice uuid; v_detalhes text := '';
begin
  if v_actor is null or not public.is_patroes() then
    raise exception 'só Patrões e o administrador editam valores da equipe';
  end if;
  -- Qualquer quantia válida a partir de zero, em centavos. O limite é só
  -- o da coluna numeric(10,2); não há teto de negócio para aumentar/baixar.
  if p_piece_value is null or p_piece_value < 0 or p_piece_value > 99999999.99
     or p_daily_value is null or p_daily_value < 0
     or p_daily_value > 99999999.99
     or p_weekly_value is null or p_weekly_value < 0
     or p_weekly_value > 99999999.99 then
    raise exception 'confira os valores: qualquer valor válido a partir de R$ 0,00';
  end if;
  p_piece_value := round(p_piece_value,2);
  p_daily_value := round(p_daily_value,2);
  p_weekly_value := round(p_weekly_value,2);
  select p.id, p.full_name, p.category, p.status into v_target
  from public.profiles p where p.id = p_user_id;
  if v_target.id is null
     or not (v_target.status='approved'
             or lower((select email from public.profiles
                       where id=p_user_id)) =
                'joaopaulomarcelino60@gmail.com')
     or coalesce(v_target.category,'gerente')
          not in ('gerente','costureiro','auxiliar') then
    raise exception 'pessoa não encontrada na equipe';
  end if;
  select coalesce(s.pay_type,
           case when v_target.category='auxiliar' then 'diaria'
                else 'peca' end) as pay_type,
         coalesce(s.piece_value,0.40) as piece_value,
         coalesce(s.daily_value,0) as daily_value,
         coalesce(s.weekly_value,0) as weekly_value,
         coalesce(s.piece_values,'{}'::jsonb) as piece_values
    into v_before
  from (select 1) um
  left join public.private_settings s on s.user_id = p_user_id;
  if v_before.piece_value = p_piece_value
     and v_before.daily_value = p_daily_value
     and v_before.weekly_value = p_weekly_value then
    return false;
  end if;
  insert into public.private_settings
    (user_id,piece_value,pay_type,daily_value,weekly_value,piece_values,
     updated_at)
  values (p_user_id,p_piece_value,v_before.pay_type,p_daily_value,
          p_weekly_value,v_before.piece_values,now())
  on conflict (user_id) do update set
    piece_value = excluded.piece_value,
    daily_value = excluded.daily_value,
    weekly_value = excluded.weekly_value,
    updated_at = excluded.updated_at;
  select full_name into v_actor_name from public.profiles where id = v_actor;
  if v_before.piece_value is distinct from p_piece_value then
    v_detalhes := v_detalhes || ' Valor por peça: ' ||
      public.brl(v_before.piece_value) || ' → ' ||
      public.brl(p_piece_value) || '.';
  end if;
  if v_before.daily_value is distinct from p_daily_value then
    v_detalhes := v_detalhes || ' Valor da diária: ' ||
      public.brl(v_before.daily_value) || ' → ' ||
      public.brl(p_daily_value) || '.';
  end if;
  if v_before.weekly_value is distinct from p_weekly_value then
    v_detalhes := v_detalhes || ' Valor da semana: ' ||
      public.brl(v_before.weekly_value) || ' → ' ||
      public.brl(p_weekly_value) || '.';
  end if;
  insert into public.salary_edit_notices
    (user_id,actor_id,actor_name,kind,summary,before_data,after_data)
  values (p_user_id,v_actor,coalesce(v_actor_name,'Patrões'),'salario',
    'Seu salário foi alterado pelos patrões.' || v_detalhes,
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',v_before.piece_value,
      'valor_diaria',v_before.daily_value,
      'valor_semana',v_before.weekly_value),
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',p_piece_value,
      'valor_diaria',p_daily_value,
      'valor_semana',p_weekly_value,
      'editado_por',v_actor_name,'editado_em',now()))
  returning id into v_notice;
  perform public.notify_insert(p_user_id,'valor_editado',
    'Seu salário foi alterado pelos patrões',
    'Editado por '||coalesce(v_actor_name,'Patrões')||' em '||
    to_char(now() at time zone 'America/Sao_Paulo','DD/MM/YYYY HH24:MI')||'.'||
    v_detalhes||' Toque para ver na aba Costureiro.',
    'costureiro',v_notice,'valor-editado:'||v_notice::text);
  perform public.audit_event(v_actor,p_user_id,'salario_editado_patroes',
    'salario',p_user_id::text,
    'Editou valores de '||v_target.full_name||' (Patrões/administrador)',
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',v_before.piece_value,
      'valor_diaria',v_before.daily_value,
      'valor_semana',v_before.weekly_value),
    jsonb_build_object('pessoa',v_target.full_name,
      'tipo_pagamento',v_before.pay_type,
      'valor_por_peca',p_piece_value,
      'valor_diaria',p_daily_value,
      'valor_semana',p_weekly_value,
      'editado_por',v_actor_name));
  return true;
end $$;
revoke all on function public.patroes_edit_salary(uuid,numeric,numeric,numeric)
  from public, anon;
grant execute on function public.patroes_edit_salary(uuid,numeric,numeric,numeric)
  to authenticated;
-- Fim da seção da versão 91.

-- ---------- Versão 92: remover notificação externa ----------
-- João removeu a função de notificação que não funcionou. Desliga o
-- gatilho que chamava /api/push e apaga assinaturas/configuração do
-- aparelho, sem apagar public.notifications: o sininho interno, o
-- histórico e o recado com o aplicativo aberto continuam iguais.
-- Idempotente e sem novo aceite de termos.
drop trigger if exists notifications_push on public.notifications;
drop function if exists public.notify_push_trigger();
drop function if exists public.push_criar_teste();
drop function if exists public.push_setup_vapid(text,text,text);
drop function if exists public.push_public_config();
drop function if exists public.claim_push(uuid,text);
drop function if exists public.push_remover_invalidas(text,text[]);
drop table if exists public.push_subscriptions;
drop table if exists public.push_config;
alter table public.notifications drop column if exists push_sent_at;
-- Fim da seção da versão 92.
