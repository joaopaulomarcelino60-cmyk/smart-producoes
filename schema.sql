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
    raise exception 'só o dono e o gerente de produção editam corte';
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
    raise exception 'semana travada: só o João (dono) edita corte nela';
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
    raise exception 'só o dono e o gerente de produção decidem sugestão de pacotes';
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
    raise exception 'semana travada: só o João (dono) decide nela';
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
