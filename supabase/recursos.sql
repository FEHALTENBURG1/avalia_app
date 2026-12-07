-- =====================================================================
-- PDFs enviados pelos alunos, fotos, agenda de aulas e diário do aluno.
-- Pode rodar mais de uma vez. Já está incluído no fim do schema.sql.
-- Arquivos no Storage do Supabase, bucket privado "avaliacao", com nomes
-- fixos: <id do aluno>/pdf/<uuid>.pdf e <id do aluno>/foto/<uuid>.jpg.
-- O registro na tabela vem antes do arquivo: o Storage só aceita um
-- arquivo que já tenha a linha correspondente em envios_pdf ou fotos.
-- =====================================================================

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
