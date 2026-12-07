-- =====================================================================
-- SETia Avaliação Física: esquema do banco (Supabase / Postgres 15+)
-- Rodar uma vez no SQL Editor do projeto Supabase.
-- Isolamento por organização (academia, estúdio ou professor autônomo)
-- com Row Level Security em todas as tabelas.
-- =====================================================================

create extension if not exists citext;

-- ---------- Tabelas ----------
create table public.organizacoes (
  id          uuid primary key default gen_random_uuid(),
  nome        text not null check (length(trim(nome)) between 2 and 120),
  plano       text not null default 'teste' check (plano in ('teste','individual','estudio','academia')),
  limite_alunos int not null default 30,
  logo        text check (logo is null or (length(logo) <= 420000 and logo ~ '^data:image/(png|jpeg|svg\+xml);base64,')),
  criado_em   timestamptz not null default now(),
  criado_por  uuid references auth.users(id)
);

create table public.membros (
  id        uuid primary key default gen_random_uuid(),
  org_id    uuid not null references public.organizacoes(id) on delete cascade,
  email     citext not null,
  nome      text not null,
  papel     text not null default 'professor' check (papel in ('dono','professor')),
  registro_cref text,
  user_id   uuid references auth.users(id) on delete set null,
  ativo     boolean not null default true,
  criado_em timestamptz not null default now(),
  unique (org_id, email)
);

create table public.alunos (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizacoes(id) on delete cascade,
  professor_id  uuid references public.membros(id) on delete set null,
  nome          text not null check (length(trim(nome)) between 2 and 120),
  sexo          char(1) not null check (sexo in ('M','F')),
  nascimento    date not null check (nascimento > '1900-01-01' and nascimento <= current_date),
  matricula     text,
  email         citext,
  user_id       uuid references auth.users(id) on delete set null,
  telefone      text check (telefone is null or telefone ~ '^[0-9 ()+.-]{8,20}$'),
  metas         jsonb not null default '{}' check (pg_column_size(metas) < 2000),
  reaval_dias   int not null default 90 check (reaval_dias between 15 and 365),
  criado_em     timestamptz not null default now(),
  unique (org_id, email)
);

create table public.consentimentos (
  id            uuid primary key default gen_random_uuid(),
  aluno_id      uuid not null references public.alunos(id) on delete cascade,
  versao_termo  text not null,
  meio          text not null check (meio in ('eletronico','papel')),
  aceito_em     timestamptz not null default now(),
  registrado_por uuid not null default auth.uid() references auth.users(id),
  revogado_em   timestamptz
);

create table public.avaliacoes (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizacoes(id) on delete cascade,
  aluno_id      uuid not null references public.alunos(id) on delete cascade,
  data          date not null check (data <= current_date + 1),
  avaliador_id  uuid references public.membros(id) on delete set null,
  avaliador_nome text not null,
  peso          numeric(5,2) not null check (peso between 25 and 300),
  altura        numeric(5,1) not null check (altura between 100 and 230),
  anamnese      jsonb not null default '{}',
  parq          jsonb not null default '{}',
  dobras        jsonb not null default '{}',
  diametros     jsonb not null default '{}',
  perimetros    jsonb not null default '{}',
  importado     jsonb,
  protocolo     text not null default 'jp7' check (protocolo in ('jp7','jp3')),
  dobras_medidas jsonb not null default '{}',
  constraint jsonb_tamanho check (pg_column_size(anamnese)+pg_column_size(parq)+pg_column_size(dobras)+pg_column_size(diametros)+pg_column_size(perimetros)+pg_column_size(dobras_medidas)+coalesce(pg_column_size(importado),0) < 60000),
  criado_em     timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  atualizado_por uuid default auth.uid()
);
create index on public.avaliacoes (aluno_id, data);

-- Notas do professor: tabela separada para o aluno nunca conseguir lê-las
create table public.notas_avaliacao (
  avaliacao_id  uuid primary key references public.avaliacoes(id) on delete cascade,
  org_id        uuid not null references public.organizacoes(id) on delete cascade,
  texto         text not null default '' check (length(texto) <= 4000),
  atualizado_em timestamptz not null default now(),
  atualizado_por uuid default auth.uid()
);

-- Anamnese e PAR-Q preenchidos pelo próprio aluno antes da avaliação
create table public.pre_avaliacoes (
  id        uuid primary key default gen_random_uuid(),
  aluno_id  uuid not null references public.alunos(id) on delete cascade,
  org_id    uuid not null references public.organizacoes(id) on delete cascade,
  anamnese  jsonb not null default '{}',
  parq      jsonb not null default '{}',
  criado_em timestamptz not null default now(),
  usada_em  timestamptz,
  check (pg_column_size(anamnese) + pg_column_size(parq) < 20000)
);
create unique index pre_uma_pendente on public.pre_avaliacoes (aluno_id) where usada_em is null;

create table public.log_acesso (
  id        bigserial primary key,
  org_id    uuid,
  user_id   uuid,
  acao      text not null,
  tabela    text,
  registro  uuid,
  em        timestamptz not null default now()
);
create index on public.log_acesso (org_id, em desc);

-- ---------- Funções auxiliares (security definer evita recursão nas políticas) ----------
create or replace function public.minhas_orgs() returns setof uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select org_id from membros where user_id = auth.uid() and ativo
$$;

create or replace function public.sou_dono(o uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from membros where org_id = o and user_id = auth.uid() and ativo and papel = 'dono')
$$;

create or replace function public.gerencio_aluno(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(
    select 1 from alunos al join membros m on m.org_id = al.org_id
    where al.id = a and m.user_id = auth.uid() and m.ativo
      and (m.papel = 'dono' or al.professor_id = m.id))
$$;

create or replace function public.gerencio_linha(o uuid, prof uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from membros m where m.org_id = o and m.user_id = auth.uid() and m.ativo
                and (m.papel = 'dono' or m.id = prof))
$$;

create or replace function public.maior_de_idade(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select nascimento <= current_date - interval '18 years' from alunos where id = a), false)
$$;

create or replace function public.sou_o_aluno(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from alunos where id = a and user_id = auth.uid())
$$;

create or replace function public.tem_consentimento(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from consentimentos where aluno_id = a and revogado_em is null)
$$;

-- ---------- Vincular conta ao confirmar e-mail ----------
-- Só vincula depois que o e-mail é confirmado: sem isso, alguém poderia
-- criar conta com o e-mail de um aluno e ver os dados dele.
create or replace function public.vincular_conta() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.email_confirmed_at is not null and (tg_op = 'INSERT' or old.email_confirmed_at is null) then
    update membros set user_id = new.id where email = new.email::citext and user_id is null;
    update alunos  set user_id = new.id where email = new.email::citext and user_id is null;
  end if;
  return new;
end $$;

create trigger trg_vincular_conta
after insert or update of email_confirmed_at on auth.users
for each row execute function public.vincular_conta();

-- ---------- RPCs ----------
create or replace function public.criar_organizacao(p_nome text, p_nome_professor text)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; e citext;
begin
  if auth.uid() is null then raise exception 'não autenticado'; end if;
  select email into e from auth.users where id = auth.uid();
  if exists(select 1 from membros where user_id = auth.uid()) then
    raise exception 'esta conta já pertence a um estúdio';
  end if;
  insert into organizacoes(nome, criado_por) values (p_nome, auth.uid()) returning id into o;
  insert into membros(org_id, email, nome, papel, user_id) values (o, e, p_nome_professor, 'dono', auth.uid());
  return o;
end $$;

create or replace function public.registrar_acesso(p_acao text, p_tabela text, p_registro uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; a uuid;
begin
  if p_acao not in ('ver_relatorio','ver_aluno','exportar_dados','ver_fotos','ver_pdf') or p_tabela not in ('avaliacoes','alunos') then return; end if;
  if p_tabela = 'avaliacoes' then select org_id, aluno_id into o, a from avaliacoes where id = p_registro;
  else select org_id, id into o, a from alunos where id = p_registro; end if;
  if a is null or not (gerencio_aluno(a) or sou_o_aluno(a)) then return; end if;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values (o, auth.uid(), p_acao, p_tabela, p_registro);
end $$;

-- Revogação do consentimento (aluno ou quem gerencia); não há UPDATE direto na tabela
create or replace function public.revogar_consentimento(a uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid;
begin
  if not (sou_o_aluno(a) or gerencio_aluno(a)) then raise exception 'sem permissão'; end if;
  update consentimentos set revogado_em = now() where aluno_id = a and revogado_em is null;
  delete from pre_avaliacoes where aluno_id = a and usada_em is null;
  select org_id into o from alunos where id = a;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values (o, auth.uid(), 'revogar_consentimento', 'alunos', a);
end $$;

-- Professor marca a pré-avaliação como usada ao salvar a avaliação
create or replace function public.marcar_pre_usada(p uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a uuid;
begin
  select aluno_id into a from pre_avaliacoes where id = p;
  if a is null or not gerencio_aluno(a) then raise exception 'sem permissão'; end if;
  update pre_avaliacoes set usada_em = now() where id = p and usada_em is null;
end $$;

-- Exclusão a pedido do titular (LGPD art. 18): apaga aluno, avaliações e consentimentos.
create or replace function public.excluir_aluno_definitivo(a uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid;
begin
  if not gerencio_aluno(a) then raise exception 'sem permissão'; end if;
  select org_id into o from alunos where id = a;
  delete from alunos where id = a;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values (o, auth.uid(), 'excluir_titular', 'alunos', a);
end $$;

-- ---------- Auditoria de escrita ----------
create or replace function public.auditar() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into log_acesso(org_id, user_id, acao, tabela, registro)
  values (coalesce(new.org_id, old.org_id), auth.uid(), lower(tg_op), tg_table_name, coalesce(new.id, old.id));
  if tg_op = 'UPDATE' then new.atualizado_em = now(); new.atualizado_por = auth.uid(); end if;
  return coalesce(new, old);
end $$;
create trigger trg_aud_aval before update on public.avaliacoes for each row execute function public.auditar();
create trigger trg_aud_aval_id after insert or delete on public.avaliacoes for each row execute function public.auditar();

-- Colunas que o cliente não controla (security invoker: current_user é o papel de quem chamou)
create or replace function public.proteger_aluno() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    if tg_op = 'INSERT' then
      new.user_id := null; new.criado_em := now();
    else
      new.user_id := old.user_id; new.org_id := old.org_id; new.criado_em := old.criado_em;
      if new.email is distinct from old.email then new.user_id := null; end if;
    end if;
    if new.professor_id is not null and not exists(select 1 from membros where id = new.professor_id and org_id = new.org_id) then
      raise exception 'professor de outro estúdio';
    end if;
  end if;
  return new;
end $$;
create trigger trg_proteger_aluno before insert or update on public.alunos for each row execute function public.proteger_aluno();

create or replace function public.proteger_membro() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    if tg_op = 'INSERT' then new.user_id := null; new.criado_em := now();
    else new.user_id := old.user_id; new.org_id := old.org_id; new.criado_em := old.criado_em;
      if old.papel = 'dono' then new.papel := 'dono'; new.ativo := true; end if;
    end if;
  end if;
  return new;
end $$;
create trigger trg_proteger_membro before insert or update on public.membros for each row execute function public.proteger_membro();

create or replace function public.carimbar_consentimento() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    new.registrado_por := auth.uid(); new.aceito_em := now(); new.revogado_em := null;
  end if;
  return new;
end $$;
create trigger trg_carimbar_cons before insert on public.consentimentos for each row execute function public.carimbar_consentimento();

create or replace function public.carimbar_avaliacao() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    if tg_op = 'INSERT' then
      new.avaliador_id := (select id from membros where user_id = auth.uid() and org_id = new.org_id and ativo limit 1);
      new.criado_em := now();
    else
      new.avaliador_id := old.avaliador_id; new.criado_em := old.criado_em; new.org_id := old.org_id; new.aluno_id := old.aluno_id;
    end if;
    new.atualizado_em := now(); new.atualizado_por := auth.uid();
  end if;
  return new;
end $$;
create trigger trg_carimbar_aval before insert or update on public.avaliacoes for each row execute function public.carimbar_avaliacao();

create or replace function public.proteger_org() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    new.plano := old.plano; new.limite_alunos := old.limite_alunos; new.criado_por := old.criado_por; new.criado_em := old.criado_em;
  end if;
  return new;
end $$;
create trigger trg_proteger_org before update on public.organizacoes for each row execute function public.proteger_org();

create or replace function public.carimbar_pre() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then new.criado_em := now(); new.usada_em := null; end if;
  return new;
end $$;
create trigger trg_carimbar_pre before insert on public.pre_avaliacoes for each row execute function public.carimbar_pre();

-- Limite de alunos do plano
create or replace function public.checar_limite() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform 1 from organizacoes where id = new.org_id for update;
  if (select count(*) from alunos where org_id = new.org_id) >= (select limite_alunos from organizacoes where id = new.org_id) then
    raise exception 'limite de alunos do plano atingido';
  end if;
  return new;
end $$;
create trigger trg_limite before insert on public.alunos for each row execute function public.checar_limite();

-- ---------- Row Level Security ----------
alter table public.organizacoes   enable row level security;
alter table public.membros        enable row level security;
alter table public.alunos         enable row level security;
alter table public.consentimentos enable row level security;
alter table public.avaliacoes     enable row level security;
alter table public.log_acesso     enable row level security;
alter table public.notas_avaliacao enable row level security;
alter table public.pre_avaliacoes enable row level security;

-- organizações: membros leem; dono renomeia (plano e limite só pela SETia, via service role)
create policy org_ler on public.organizacoes for select using (id in (select minhas_orgs()));
create policy org_alterar on public.organizacoes for update using (sou_dono(id)) with check (sou_dono(id));
create policy org_alunos_ler on public.organizacoes for select
  using (id in (select org_id from public.alunos where user_id = auth.uid()));

-- membros: equipe se vê; só o dono inclui, altera e remove
create policy mem_ler on public.membros for select using (org_id in (select minhas_orgs()));
create policy mem_incluir on public.membros for insert with check (sou_dono(org_id) and papel = 'professor');
create policy mem_alterar on public.membros for update using (sou_dono(org_id)) with check (sou_dono(org_id));
create policy mem_remover on public.membros for delete using (sou_dono(org_id) and papel = 'professor');

-- alunos: dono vê todos da org; professor vê os seus; aluno vê o próprio cadastro
create policy alu_ler on public.alunos for select using (gerencio_linha(org_id, professor_id) or user_id = auth.uid());
create policy alu_incluir on public.alunos for insert with check (
  org_id in (select minhas_orgs())
  and (sou_dono(org_id) or professor_id in (select id from public.membros where user_id = auth.uid() and org_id = alunos.org_id)));
create policy alu_alterar on public.alunos for update using (gerencio_linha(org_id, professor_id)) with check (gerencio_linha(org_id, professor_id));
-- exclusão só pela função excluir_aluno_definitivo (registra no log)

-- consentimentos: quem gerencia o aluno ou o próprio aluno
create policy con_ler on public.consentimentos for select using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));
create policy con_incluir on public.consentimentos for insert with check (
  registrado_por = auth.uid() and (
    (meio = 'eletronico' and sou_o_aluno(aluno_id) and maior_de_idade(aluno_id)) or (meio = 'papel' and gerencio_aluno(aluno_id))));
-- revogação só pela função revogar_consentimento

-- avaliações: professor responsável e dono escrevem; aluno só lê as próprias
create policy ava_ler on public.avaliacoes for select using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));
create policy ava_incluir on public.avaliacoes for insert with check (
  gerencio_aluno(aluno_id) and tem_consentimento(aluno_id)
  and org_id = (select org_id from public.alunos where id = aluno_id));
create policy ava_alterar on public.avaliacoes for update using (gerencio_aluno(aluno_id))
  with check (gerencio_aluno(aluno_id) and tem_consentimento(aluno_id) and org_id = (select org_id from public.alunos where id = aluno_id));
create policy ava_remover on public.avaliacoes for delete using (gerencio_aluno(aluno_id));

-- notas privadas: só quem gerencia o aluno (o aluno não tem política de leitura)
create policy not_ler on public.notas_avaliacao for select using (gerencio_aluno((select aluno_id from public.avaliacoes where id = avaliacao_id)));
create policy not_incluir on public.notas_avaliacao for insert with check (gerencio_aluno((select aluno_id from public.avaliacoes where id = avaliacao_id)) and org_id = (select org_id from public.avaliacoes where id = avaliacao_id));
create policy not_alterar on public.notas_avaliacao for update using (gerencio_aluno((select aluno_id from public.avaliacoes where id = avaliacao_id))) with check (org_id = (select org_id from public.avaliacoes where id = avaliacao_id));

-- pré-avaliação: o aluno envia a própria (com termo ativo); quem gerencia lê; ninguém altera direto
create policy pre_ler on public.pre_avaliacoes for select using ((gerencio_aluno(aluno_id) and tem_consentimento(aluno_id)) or sou_o_aluno(aluno_id));
create policy pre_incluir on public.pre_avaliacoes for insert with check (
  sou_o_aluno(aluno_id) and tem_consentimento(aluno_id) and org_id = (select org_id from public.alunos where id = aluno_id));

-- log: só o dono lê o da própria organização; ninguém escreve direto
create policy log_ler on public.log_acesso for select using (sou_dono(org_id));

-- Permissões das tabelas. Projetos novos do Supabase não dão acesso automático
-- às tabelas criadas por SQL; o RLS acima decide quais linhas cada um vê.
grant usage on schema public to authenticated, anon;
revoke all on all tables in schema public from anon;
grant select, insert, update, delete on public.membros, public.avaliacoes, public.notas_avaliacao to authenticated;
grant select, insert, update on public.alunos to authenticated;
grant select, insert on public.consentimentos, public.pre_avaliacoes to authenticated;
grant select on public.log_acesso to authenticated;

-- Permissões das funções
do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('minhas_orgs','sou_dono','gerencio_aluno','gerencio_linha','sou_o_aluno','tem_consentimento','maior_de_idade','criar_organizacao','registrar_acesso','excluir_aluno_definitivo','revogar_consentimento','marcar_pre_usada')
  loop execute format('revoke all on function %s from public, anon', f); execute format('grant execute on function %s to authenticated', f); end loop;
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('vincular_conta','auditar','checar_limite','proteger_aluno','proteger_membro','carimbar_consentimento','carimbar_avaliacao','proteger_org','carimbar_pre')
  loop execute format('revoke all on function %s from public, anon, authenticated', f); end loop;
end $$;
revoke update on public.consentimentos from authenticated, anon;
revoke update, delete on public.pre_avaliacoes from authenticated, anon;
-- o aluno lê só nome e logo do estúdio; plano e limite ficam fora do alcance do cliente
revoke select, update on public.organizacoes from authenticated, anon;
grant select (id, nome, logo, criado_em) on public.organizacoes to authenticated;
grant update (nome, logo) on public.organizacoes to authenticated;

-- ---------- Plataforma: pedidos de acesso e administração ----------
-- Depois de rodar, torne sua conta administradora (troque o e-mail):
--   insert into public.admins_plataforma(user_id) select id from auth.users where email = 'seu-email@exemplo.com' on conflict do nothing;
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

-- ---------- Faixas possíveis das medidas ----------
create or replace function public.validar_avaliacao() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
declare k text; v text; x numeric;
begin
  for k, v in select key, value from jsonb_each_text(new.dobras) loop
    x := case when v ~ '^-?[0-9]+(\.[0-9]+)?$' then v::numeric end;
    if x is null or x < 1 or x > 80 then raise exception 'medida fora da faixa: dobra % = % mm (esperado de 1 a 80)', k, v; end if;
  end loop;
  for k, v in select key, value from jsonb_each_text(new.perimetros) loop
    x := case when v ~ '^-?[0-9]+(\.[0-9]+)?$' then v::numeric end;
    if x is null or x < 10 or x > 250 then raise exception 'medida fora da faixa: perímetro % = % cm (esperado de 10 a 250)', k, v; end if;
  end loop;
  for k, v in select key, value from jsonb_each_text(new.diametros) loop
    x := case when v ~ '^-?[0-9]+(\.[0-9]+)?$' then v::numeric end;
    if x is null or x < 2 or x > 20 then raise exception 'medida fora da faixa: diâmetro % = % cm (esperado de 2 a 20)', k, v; end if;
  end loop;
  return new;
end $$;
drop trigger if exists trg_validar_aval on public.avaliacoes;
create trigger trg_validar_aval before insert or update of dobras, perimetros, diametros on public.avaliacoes
for each row execute function public.validar_avaliacao();
revoke all on function public.validar_avaliacao() from public, anon, authenticated;

-- ---------- PDFs, fotos, agenda e diário ----------
-- ---------- Auxiliares ----------
create or replace function public.hoje_br() returns date
language sql stable set search_path = public, pg_temp as $$
  select (now() at time zone 'America/Sao_Paulo')::date
$$;

create or replace function public.uuid_ou_nulo(t text) returns uuid
language sql immutable set search_path = public, pg_temp as $$
  select case when t ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then t::uuid end
$$;

create or replace function public.posso_ver_aluno(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select gerencio_aluno(a) or sou_o_aluno(a)
$$;

create or replace function public.org_do_aluno(a uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select org_id from alunos where id = a and posso_ver_aluno(a)
$$;

-- Versão anterior deste arquivo guardava a autorização de fotos dentro de consentimentos
alter table public.consentimentos drop column if exists fotos;

-- ---------- Autorização de fotos (separada do termo geral) ----------
create table if not exists public.consentimentos_fotos (
  id             uuid primary key default gen_random_uuid(),
  aluno_id       uuid not null references public.alunos(id) on delete cascade,
  meio           text not null check (meio in ('eletronico','papel')),
  aceito_em      timestamptz not null default now(),
  registrado_por uuid not null default auth.uid() references auth.users(id),
  revogado_em    timestamptz
);

create or replace function public.tem_consentimento_fotos(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select posso_ver_aluno(a) and tem_consentimento(a)
     and exists(select 1 from consentimentos_fotos where aluno_id = a and revogado_em is null)
$$;

create or replace function public.carimbar_cons_fotos() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    new.registrado_por := auth.uid(); new.aceito_em := now(); new.revogado_em := null;
  end if;
  return new;
end $$;
drop trigger if exists trg_carimbar_cons_fotos on public.consentimentos_fotos;
create trigger trg_carimbar_cons_fotos before insert on public.consentimentos_fotos for each row execute function public.carimbar_cons_fotos();

-- ---------- PDFs enviados ----------
create table if not exists public.envios_pdf (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizacoes(id) on delete cascade,
  aluno_id     uuid not null references public.alunos(id) on delete cascade,
  caminho      text not null unique,
  nome_arquivo text not null check (length(nome_arquivo) between 1 and 200),
  tamanho      int check (tamanho between 1 and 10485760),
  status       text not null default 'pendente' check (status in ('pendente','importado','descartado')),
  enviado_em   timestamptz not null default now(),
  enviado_por  uuid default auth.uid(),
  revisado_em  timestamptz
);
create index if not exists envios_pdf_aluno on public.envios_pdf (aluno_id, enviado_em desc);

create or replace function public.pdfs_pendentes(a uuid) returns int
language sql stable security definer set search_path = public, pg_temp as $$
  select case when posso_ver_aluno(a) then (select count(*)::int from envios_pdf where aluno_id = a and status = 'pendente') end
$$;

create or replace function public.carimbar_envio() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    if tg_op = 'INSERT' then
      new.status := 'pendente'; new.enviado_em := now(); new.enviado_por := auth.uid(); new.revisado_em := null;
    else
      new.aluno_id := old.aluno_id; new.org_id := old.org_id; new.caminho := old.caminho;
      new.enviado_em := old.enviado_em; new.enviado_por := old.enviado_por; new.revisado_em := now();
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_carimbar_envio on public.envios_pdf;
create trigger trg_carimbar_envio before insert or update on public.envios_pdf for each row execute function public.carimbar_envio();

-- Limite de 10 pendentes por aluno, com trava contra envios simultâneos e em lote
create or replace function public.limitar_envios() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform pg_advisory_xact_lock(hashtext('envios_pdf:' || new.aluno_id::text));
  if (select count(*) from envios_pdf where aluno_id = new.aluno_id and status = 'pendente') >= 10 then
    raise exception 'limite de PDFs pendentes';
  end if;
  return new;
end $$;
drop trigger if exists trg_limitar_envios on public.envios_pdf;
create trigger trg_limitar_envios before insert on public.envios_pdf for each row execute function public.limitar_envios();

-- ---------- Fotos ----------
create table if not exists public.fotos (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.organizacoes(id) on delete cascade,
  aluno_id   uuid not null references public.alunos(id) on delete cascade,
  caminho    text not null unique,
  posicao    text not null default 'frente' check (posicao in ('frente','costas','lado_d','lado_e','outra')),
  data       date not null default current_date check (data >= '2000-01-01' and data <= current_date + 1),
  criado_em  timestamptz not null default now(),
  criado_por uuid default auth.uid()
);
create index if not exists fotos_aluno on public.fotos (aluno_id, data desc);

-- ---------- Agenda ----------
create table if not exists public.aulas (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizacoes(id) on delete cascade,
  professor_id uuid not null references public.membros(id) on delete restrict,
  titulo       text not null check (length(trim(titulo)) between 2 and 80),
  dias_semana  smallint[] not null check (array_length(dias_semana,1) between 1 and 7 and dias_semana <@ array[0,1,2,3,4,5,6]::smallint[]),
  hora         time not null,
  duracao_min  smallint not null default 60 check (duracao_min between 15 and 240),
  local        text check (local is null or length(local) <= 120),
  inicio       date not null default current_date,
  fim          date check (fim is null or fim >= inicio),
  ativa        boolean not null default true,
  criado_em    timestamptz not null default now()
);

create table if not exists public.aula_alunos (
  aula_id  uuid not null references public.aulas(id) on delete cascade,
  aluno_id uuid not null references public.alunos(id) on delete cascade,
  primary key (aula_id, aluno_id)
);

create table if not exists public.avisos_aula (
  id         uuid primary key default gen_random_uuid(),
  aula_id    uuid not null references public.aulas(id) on delete cascade,
  data       date,
  texto      text not null check (length(trim(texto)) between 1 and 500),
  criado_em  timestamptz not null default now(),
  criado_por uuid default auth.uid()
);
create index if not exists avisos_aula_idx on public.avisos_aula (aula_id, criado_em desc);

create table if not exists public.presencas (
  aula_id       uuid not null references public.aulas(id) on delete cascade,
  aluno_id      uuid not null references public.alunos(id) on delete cascade,
  data          date not null,
  resposta      text not null check (resposta in ('vou','nao_vou')),
  respondido_em timestamptz not null default now(),
  primary key (aula_id, aluno_id, data)
);

create or replace function public.gerencio_aula(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select gerencio_linha(org_id, professor_id) from aulas where id = a), false)
$$;

create or replace function public.participo_aula(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from aula_alunos aa join alunos al on al.id = aa.aluno_id
                where aa.aula_id = a and al.user_id = auth.uid())
$$;

create or replace function public.aula_ocorre(a uuid, d date) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select (gerencio_aula(a) or participo_aula(a)) and exists(select 1 from aulas where id = a and ativa and d >= inicio and (fim is null or d <= fim)
                and extract(dow from d)::smallint = any(dias_semana))
$$;

create or replace function public.carimbar_aviso() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then new.criado_em := now(); new.criado_por := auth.uid(); end if;
  return new;
end $$;
drop trigger if exists trg_carimbar_aviso on public.avisos_aula;
create trigger trg_carimbar_aviso before insert on public.avisos_aula for each row execute function public.carimbar_aviso();

-- Professor da aula precisa ser do mesmo estúdio
create or replace function public.proteger_aula() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    if tg_op = 'UPDATE' then new.org_id := old.org_id; new.criado_em := old.criado_em; end if;
    if not exists(select 1 from membros where id = new.professor_id and org_id = new.org_id) then
      raise exception 'professor de outro estúdio';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_proteger_aula on public.aulas;
create trigger trg_proteger_aula before insert or update on public.aulas for each row execute function public.proteger_aula();

-- Presença: o aluno responde por esta função (insere ou troca a resposta)
create or replace function public.responder_presenca(p_aula uuid, p_data date, p_resposta text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare a uuid;
begin
  select aa.aluno_id into a from aula_alunos aa join alunos al on al.id = aa.aluno_id
  where aa.aula_id = p_aula and al.user_id = auth.uid() limit 1;
  if a is null or p_resposta not in ('vou','nao_vou') then raise exception 'sem permissão'; end if;
  if p_data < hoje_br() or p_data > hoje_br() + 60 or not aula_ocorre(p_aula, p_data) then raise exception 'data fora da agenda'; end if;
  insert into presencas(aula_id, aluno_id, data, resposta) values (p_aula, a, p_data, p_resposta)
  on conflict (aula_id, aluno_id, data) do update set resposta = excluded.resposta, respondido_em = now();
end $$;

-- ---------- Diário do aluno ----------
create table if not exists public.diario_aluno (
  id        uuid primary key default gen_random_uuid(),
  org_id    uuid not null references public.organizacoes(id) on delete cascade,
  aluno_id  uuid not null references public.alunos(id) on delete cascade,
  data      date not null default current_date,
  peso      numeric(5,2) check (peso is null or peso between 25 and 300),
  sono      text check (sono is null or sono in ('bom','regular','ruim')),
  dor       smallint check (dor is null or dor between 0 and 10),
  dor_local text[] check (dor_local is null or dor_local <@ array['ombro','cotovelo','punho','coluna_cervical','coluna_lombar','quadril','joelho','tornozelo','outro']),
  cansaco   text check (cansaco is null or cansaco in ('baixo','moderado','alto')),
  treino    text check (treino is null or treino in ('nao','leve','moderado','intenso')),
  criado_em timestamptz not null default now(),
  unique (aluno_id, data)
);

create or replace function public.salvar_diario(p_aluno uuid, p_peso numeric, p_sono text, p_dor smallint, p_dor_local text[], p_cansaco text, p_treino text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (sou_o_aluno(p_aluno) and tem_consentimento(p_aluno)) then raise exception 'sem permissão'; end if;
  insert into diario_aluno(org_id, aluno_id, data, peso, sono, dor, dor_local, cansaco, treino)
  values ((select org_id from alunos where id = p_aluno), p_aluno, hoje_br(), p_peso, p_sono, p_dor, p_dor_local, p_cansaco, p_treino)
  on conflict (aluno_id, data) do update set peso = excluded.peso, sono = excluded.sono, dor = excluded.dor,
    dor_local = excluded.dor_local, cansaco = excluded.cansaco, treino = excluded.treino;
end $$;

-- ---------- Anamnese que o aluno atualiza quando quiser ----------
drop function if exists public.atualizar_pre(jsonb, jsonb);
create or replace function public.atualizar_pre(p_aluno uuid, p_anamnese jsonb, p_parq jsonb)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; r uuid; an jsonb; pq jsonb;
  chaves text[] := array['nivel','tabSit','tabCig','tabTempo','tabParou','afAtual','refeicoes','alimObs','riscoPes','riscoFam','sono','estresse','objetivo','afPret','tempo','sessoes','intens','condicoes','dores','cirurgia','medic'];
begin
  if not (sou_o_aluno(p_aluno) and tem_consentimento(p_aluno)) then raise exception 'sem permissão'; end if;
  select org_id into o from alunos where id = p_aluno;
  select coalesce(jsonb_object_agg(key, value), '{}') into an from jsonb_each(coalesce(p_anamnese,'{}'))
    where key = any(chaves) and ((jsonb_typeof(value) = 'string' and length(value #>> '{}') <= 300)
                                 or (jsonb_typeof(value) = 'array' and jsonb_array_length(value) <= 15));
  select coalesce(jsonb_object_agg(key, value), '{}') into pq from jsonb_each(coalesce(p_parq,'{}'))
    where key ~ '^q[0-6]$' and value #>> '{}' in ('Sim','Não');
  update pre_avaliacoes set anamnese = an, parq = pq, criado_em = now()
  where aluno_id = p_aluno and usada_em is null returning id into r;
  if r is null then
    insert into pre_avaliacoes(aluno_id, org_id, anamnese, parq) values (p_aluno, o, an, pq) returning id into r;
  end if;
  return r;
end $$;

-- ---------- Revogação: termo geral e fotos ----------
-- O app apaga os arquivos do Storage antes de chamar estas funções.
create or replace function public.revogar_fotos(a uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (sou_o_aluno(a) or gerencio_aluno(a)) then raise exception 'sem permissão'; end if;
  update consentimentos_fotos set revogado_em = now() where aluno_id = a and revogado_em is null;
  delete from fotos where aluno_id = a;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values ((select org_id from alunos where id = a), auth.uid(), 'revogar_fotos', 'alunos', a);
end $$;

create or replace function public.revogar_consentimento(a uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid;
begin
  if not (sou_o_aluno(a) or gerencio_aluno(a)) then raise exception 'sem permissão'; end if;
  update consentimentos set revogado_em = now() where aluno_id = a and revogado_em is null;
  update consentimentos_fotos set revogado_em = now() where aluno_id = a and revogado_em is null;
  delete from pre_avaliacoes where aluno_id = a and usada_em is null;
  delete from fotos where aluno_id = a;
  delete from envios_pdf where aluno_id = a;
  select org_id into o from alunos where id = a;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values (o, auth.uid(), 'revogar_consentimento', 'alunos', a);
end $$;

-- Registro de visualização de fotos e PDFs
create or replace function public.registrar_acesso(p_acao text, p_tabela text, p_registro uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o uuid; a uuid;
begin
  if p_acao not in ('ver_relatorio','ver_aluno','exportar_dados','ver_fotos','ver_pdf') or p_tabela not in ('avaliacoes','alunos') then return; end if;
  if p_tabela = 'avaliacoes' then select org_id, aluno_id into o, a from avaliacoes where id = p_registro;
  else select org_id, id into o, a from alunos where id = p_registro; end if;
  if a is null or not (gerencio_aluno(a) or sou_o_aluno(a)) then return; end if;
  insert into log_acesso(org_id, user_id, acao, tabela, registro) values (o, auth.uid(), p_acao, p_tabela, p_registro);
end $$;

-- ---------- Auditoria das tabelas novas ----------
create or replace function public.auditar_simples() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into log_acesso(org_id, user_id, acao, tabela, registro)
  values (coalesce(new.org_id, old.org_id), auth.uid(), lower(tg_op), tg_table_name, coalesce(new.id, old.id));
  return coalesce(new, old);
end $$;
drop trigger if exists trg_aud_fotos on public.fotos;
create trigger trg_aud_fotos after insert or update or delete on public.fotos for each row execute function public.auditar_simples();
drop trigger if exists trg_aud_envios on public.envios_pdf;
create trigger trg_aud_envios after insert or update or delete on public.envios_pdf for each row execute function public.auditar_simples();
drop trigger if exists trg_aud_aulas on public.aulas;
create trigger trg_aud_aulas after insert or update or delete on public.aulas for each row execute function public.auditar_simples();
drop trigger if exists trg_aud_diario on public.diario_aluno;
create trigger trg_aud_diario after insert or update or delete on public.diario_aluno for each row execute function public.auditar_simples();

-- ---------- Regras de acesso ----------
alter table public.consentimentos_fotos enable row level security;
alter table public.envios_pdf   enable row level security;
alter table public.fotos        enable row level security;
alter table public.aulas        enable row level security;
alter table public.aula_alunos  enable row level security;
alter table public.avisos_aula  enable row level security;
alter table public.presencas    enable row level security;
alter table public.diario_aluno enable row level security;

drop policy if exists cf_ler on public.consentimentos_fotos;
drop policy if exists cf_incluir on public.consentimentos_fotos;
create policy cf_ler on public.consentimentos_fotos for select using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));
create policy cf_incluir on public.consentimentos_fotos for insert with check (
  registrado_por = auth.uid() and tem_consentimento(aluno_id) and (
    (meio = 'eletronico' and sou_o_aluno(aluno_id) and maior_de_idade(aluno_id)) or (meio = 'papel' and gerencio_aluno(aluno_id))));

drop policy if exists pdf_ler on public.envios_pdf;
drop policy if exists pdf_incluir on public.envios_pdf;
drop policy if exists pdf_alterar on public.envios_pdf;
drop policy if exists pdf_remover on public.envios_pdf;
create policy pdf_ler on public.envios_pdf for select using ((gerencio_aluno(aluno_id) and tem_consentimento(aluno_id)) or sou_o_aluno(aluno_id));
create policy pdf_incluir on public.envios_pdf for insert with check (
  org_id = org_do_aluno(aluno_id) and tem_consentimento(aluno_id) and (sou_o_aluno(aluno_id) or gerencio_aluno(aluno_id))
  and caminho ~ ('^' || aluno_id::text || '/pdf/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$'));
create policy pdf_alterar on public.envios_pdf for update using (gerencio_aluno(aluno_id) and tem_consentimento(aluno_id)) with check (gerencio_aluno(aluno_id));
create policy pdf_remover on public.envios_pdf for delete using (gerencio_aluno(aluno_id) or (sou_o_aluno(aluno_id) and status = 'pendente'));

drop policy if exists foto_ler on public.fotos;
drop policy if exists foto_incluir on public.fotos;
drop policy if exists foto_alterar on public.fotos;
drop policy if exists foto_remover on public.fotos;
create policy foto_ler on public.fotos for select using ((gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id)) or sou_o_aluno(aluno_id));
create policy foto_incluir on public.fotos for insert with check (
  org_id = org_do_aluno(aluno_id) and gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id)
  and caminho ~ ('^' || aluno_id::text || '/foto/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'));
create policy foto_alterar on public.fotos for update using (gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id)) with check (gerencio_aluno(aluno_id));
create policy foto_remover on public.fotos for delete using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));

drop policy if exists aula_ler on public.aulas;
drop policy if exists aula_incluir on public.aulas;
drop policy if exists aula_alterar on public.aulas;
drop policy if exists aula_remover on public.aulas;
create policy aula_ler on public.aulas for select using (gerencio_linha(org_id, professor_id) or participo_aula(id));
create policy aula_incluir on public.aulas for insert with check (gerencio_linha(org_id, professor_id));
create policy aula_alterar on public.aulas for update using (gerencio_linha(org_id, professor_id)) with check (gerencio_linha(org_id, professor_id));
create policy aula_remover on public.aulas for delete using (gerencio_linha(org_id, professor_id));

drop policy if exists aa_ler on public.aula_alunos;
drop policy if exists aa_incluir on public.aula_alunos;
drop policy if exists aa_remover on public.aula_alunos;
create policy aa_ler on public.aula_alunos for select using (gerencio_aula(aula_id) or sou_o_aluno(aluno_id));
create policy aa_incluir on public.aula_alunos for insert with check (
  gerencio_aula(aula_id) and gerencio_aluno(aluno_id)
  and org_do_aluno(aluno_id) = (select org_id from public.aulas where id = aula_id));
create policy aa_remover on public.aula_alunos for delete using (gerencio_aula(aula_id));

drop policy if exists av_ler on public.avisos_aula;
drop policy if exists av_incluir on public.avisos_aula;
drop policy if exists av_remover on public.avisos_aula;
create policy av_ler on public.avisos_aula for select using (gerencio_aula(aula_id) or participo_aula(aula_id));
create policy av_incluir on public.avisos_aula for insert with check (gerencio_aula(aula_id));
create policy av_remover on public.avisos_aula for delete using (gerencio_aula(aula_id));

drop policy if exists pr_ler on public.presencas;
drop policy if exists pr_incluir on public.presencas;
drop policy if exists pr_alterar on public.presencas;
create policy pr_ler on public.presencas for select using (gerencio_aula(aula_id) or sou_o_aluno(aluno_id));
-- escrita só pela função responder_presenca

drop policy if exists di_ler on public.diario_aluno;
drop policy if exists di_incluir on public.diario_aluno;
drop policy if exists di_alterar on public.diario_aluno;
drop policy if exists di_remover on public.diario_aluno;
create policy di_ler on public.diario_aluno for select using ((gerencio_aluno(aluno_id) and tem_consentimento(aluno_id)) or sou_o_aluno(aluno_id));
create policy di_remover on public.diario_aluno for delete using (sou_o_aluno(aluno_id));
-- escrita só pela função salvar_diario

-- ---------- Permissões das tabelas ----------
revoke all on public.consentimentos_fotos, public.envios_pdf, public.fotos, public.aulas, public.aula_alunos,
  public.avisos_aula, public.presencas, public.diario_aluno from anon, authenticated;
grant select, insert on public.consentimentos_fotos to authenticated;
grant select, insert, delete on public.envios_pdf to authenticated;
grant update (status) on public.envios_pdf to authenticated;
grant select, insert, delete on public.fotos to authenticated;
grant update (posicao, data) on public.fotos to authenticated;
grant select, insert, update, delete on public.aulas to authenticated;
grant select, insert, delete on public.aula_alunos to authenticated;
grant select, insert, delete on public.avisos_aula to authenticated;
grant select on public.presencas to authenticated;
grant select, delete on public.diario_aluno to authenticated;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('hoje_br','posso_ver_aluno','org_do_aluno','tem_consentimento_fotos','pdfs_pendentes','gerencio_aula','participo_aula','aula_ocorre','responder_presenca','salvar_diario','atualizar_pre','revogar_fotos','revogar_consentimento')
  loop execute format('revoke all on function %s from public, anon', f); execute format('grant execute on function %s to authenticated', f); end loop;
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('carimbar_envio','carimbar_aviso','proteger_aula','carimbar_cons_fotos','limitar_envios','auditar_simples')
  loop execute format('revoke all on function %s from public, anon, authenticated', f); end loop;
end $$;

-- ---------- Storage: bucket privado e regras dos arquivos ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avaliacao', 'avaliacao', false, 10485760, array['application/pdf','image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- O arquivo só entra se a linha correspondente já existe e o nome segue o padrão
create or replace function public.arquivo_registrado(nome text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when nome ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/pdf/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$'
      then exists(select 1 from envios_pdf e where e.caminho = nome and e.status = 'pendente'
                  and (sou_o_aluno(e.aluno_id) or gerencio_aluno(e.aluno_id)) and tem_consentimento(e.aluno_id))
    when nome ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/foto/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$'
      then exists(select 1 from fotos f where f.caminho = nome and gerencio_aluno(f.aluno_id) and tem_consentimento_fotos(f.aluno_id))
    else false end
$$;
revoke all on function public.arquivo_registrado(text) from public, anon;
grant execute on function public.arquivo_registrado(text) to authenticated;

drop policy if exists setia_arq_ler on storage.objects;
drop policy if exists setia_arq_incluir on storage.objects;
drop policy if exists setia_arq_remover on storage.objects;
create policy setia_arq_ler on storage.objects for select to authenticated using (
  bucket_id = 'avaliacao' and (
    ((storage.foldername(name))[2] = 'pdf' and ((gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1])) and tem_consentimento(public.uuid_ou_nulo((storage.foldername(name))[1])))
                                                  or sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))))
    or ((storage.foldername(name))[2] = 'foto' and (tem_consentimento_fotos(public.uuid_ou_nulo((storage.foldername(name))[1]))
                                                     or sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))))));
create policy setia_arq_incluir on storage.objects for insert to authenticated with check (
  bucket_id = 'avaliacao' and public.arquivo_registrado(name));
create policy setia_arq_remover on storage.objects for delete to authenticated using (
  bucket_id = 'avaliacao' and (gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))
                               or sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))));
