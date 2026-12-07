-- =====================================================================
-- Painel da plataforma: só quem a SETia aprova abre estúdio.
-- Pode rodar mais de uma vez. Já está incluído no fim do schema.sql.
-- Depois de rodar, torne sua conta administradora (troque o e-mail):
--   insert into public.admins_plataforma(user_id)
--   select id from auth.users where email = 'seu-email@exemplo.com'
--   on conflict do nothing;
-- =====================================================================

create table if not exists public.admins_plataforma (
  user_id   uuid primary key references auth.users(id) on delete cascade,
  criado_em timestamptz not null default now()
);

create table if not exists public.solicitacoes (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  email          citext not null,
  nome_estudio   text not null check (length(trim(nome_estudio)) between 2 and 120),
  nome_professor text not null check (length(trim(nome_professor)) between 2 and 120),
  telefone       text check (telefone is null or telefone ~ '^[0-9 ()+.-]{8,20}$'),
  status         text not null default 'pendente' check (status in ('pendente','aprovada','recusada')),
  criado_em      timestamptz not null default now(),
  decidido_em    timestamptz,
  decidido_por   uuid references auth.users(id) on delete set null,
  org_id         uuid references public.organizacoes(id) on delete set null
);
create unique index if not exists sol_uma_pendente on public.solicitacoes (user_id) where status = 'pendente';

create or replace function public.sou_admin() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from admins_plataforma where user_id = auth.uid())
$$;

-- Abrir estúdio direto agora é só para a administração; os demais pedem acesso
create or replace function public.criar_organizacao(p_nome text, p_nome_professor text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; e citext;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  if not sou_admin() then raise exception 'acesso liberado pela SETia: envie uma solicitação'; end if;
  select email into e from auth.users where id = auth.uid();
  if exists(select 1 from membros where user_id = auth.uid()) then
    raise exception 'esta conta já pertence a um estúdio';
  end if;
  insert into organizacoes(nome, criado_por) values (p_nome, auth.uid()) returning id into o;
  insert into membros(org_id, email, nome, papel, user_id) values (o, e, p_nome_professor, 'dono', auth.uid());
  return o;
end $$;

create or replace function public.solicitar_estudio(p_nome text, p_nome_professor text, p_telefone text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare s uuid; e citext; conf timestamptz;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  select email, email_confirmed_at into e, conf from auth.users where id = auth.uid();
  if conf is null then raise exception 'confirme o e-mail antes de pedir acesso'; end if;
  if exists(select 1 from membros where user_id = auth.uid()) then raise exception 'esta conta já pertence a um estúdio'; end if;
  if exists(select 1 from alunos where user_id = auth.uid()) then raise exception 'esta conta é de aluno'; end if;
  if exists(select 1 from solicitacoes where user_id = auth.uid() and status = 'pendente') then raise exception 'já existe um pedido em análise'; end if;
  insert into solicitacoes(user_id, email, nome_estudio, nome_professor, telefone)
  values (auth.uid(), e, trim(p_nome), trim(p_nome_professor), nullif(trim(coalesce(p_telefone,'')),''))
  returning id into s;
  return s;
end $$;

create or replace function public.aprovar_solicitacao(p_id uuid, p_plano text, p_limite int)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare r solicitacoes; o uuid;
begin
  if not sou_admin() then raise exception 'sem permissão'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 5000 then raise exception 'limite de alunos inválido'; end if;
  select * into r from solicitacoes where id = p_id and status = 'pendente' for update;
  if not found then raise exception 'pedido não encontrado ou já decidido'; end if;
  if exists(select 1 from membros where user_id = r.user_id) then raise exception 'esta conta já pertence a um estúdio'; end if;
  insert into organizacoes(nome, plano, limite_alunos, criado_por)
  values (r.nome_estudio, p_plano, p_limite, r.user_id) returning id into o;
  insert into membros(org_id, email, nome, papel, user_id) values (o, r.email, r.nome_professor, 'dono', r.user_id);
  update solicitacoes set status = 'aprovada', decidido_em = now(), decidido_por = auth.uid(), org_id = o where id = p_id;
  return o;
end $$;

create or replace function public.recusar_solicitacao(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not sou_admin() then raise exception 'sem permissão'; end if;
  update solicitacoes set status = 'recusada', decidido_em = now(), decidido_por = auth.uid()
  where id = p_id and status = 'pendente';
  if not found then raise exception 'pedido não encontrado ou já decidido'; end if;
end $$;

-- Visão geral dos estúdios para a administração: contagens, sem dados de alunos
create or replace function public.admin_estudios()
returns table(id uuid, nome text, plano text, limite_alunos int, criado_em timestamptz,
              dono_email text, professores bigint, alunos bigint, avaliacoes bigint)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not sou_admin() then raise exception 'sem permissão'; end if;
  return query
  select o.id, o.nome, o.plano, o.limite_alunos, o.criado_em,
         (select m.email::text from membros m where m.org_id = o.id and m.papel = 'dono' order by m.criado_em limit 1),
         (select count(*) from membros m where m.org_id = o.id and m.ativo),
         (select count(*) from alunos a where a.org_id = o.id),
         (select count(*) from avaliacoes v where v.org_id = o.id)
  from organizacoes o order by o.criado_em desc;
end $$;

create or replace function public.admin_alterar_estudio(p_org uuid, p_plano text, p_limite int)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not sou_admin() then raise exception 'sem permissão'; end if;
  if p_limite is null or p_limite < 1 or p_limite > 5000 then raise exception 'limite de alunos inválido'; end if;
  update organizacoes set plano = p_plano, limite_alunos = p_limite where id = p_org;
  if not found then raise exception 'estúdio não encontrado'; end if;
end $$;

alter table public.admins_plataforma enable row level security;
alter table public.solicitacoes enable row level security;
drop policy if exists sol_ler on public.solicitacoes;
create policy sol_ler on public.solicitacoes for select using (user_id = auth.uid() or sou_admin());

revoke all on public.admins_plataforma, public.solicitacoes from anon, authenticated;
grant select on public.solicitacoes to authenticated;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('sou_admin','criar_organizacao','solicitar_estudio','aprovar_solicitacao','recusar_solicitacao','admin_estudios','admin_alterar_estudio')
  loop execute format('revoke all on function %s from public, anon', f); execute format('grant execute on function %s to authenticated', f); end loop;
end $$;
