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
  piece_value numeric(10,2) not null default 0.50 check (piece_value >= 0 and piece_value <= 100),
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
