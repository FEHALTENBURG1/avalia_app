-- =====================================================================
-- PDFs enviados pelos alunos, fotos e agenda de aulas.
-- Pode rodar mais de uma vez. Já está incluído no fim do schema.sql.
-- Os arquivos ficam no Storage do Supabase, no bucket privado "avaliacao",
-- no caminho <id do aluno>/pdf/<arquivo> ou <id do aluno>/foto/<arquivo>.
-- =====================================================================

-- ---------- Auxiliares ----------
create or replace function public.uuid_ou_nulo(t text) returns uuid
language sql immutable set search_path = public, pg_temp as $$
  select case when t ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then t::uuid end
$$;

create or replace function public.org_do_aluno(a uuid) returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select org_id from alunos where id = a
$$;

-- ---------- Consentimento para fotos ----------
alter table public.consentimentos add column if not exists fotos boolean not null default false;

create or replace function public.tem_consentimento_fotos(a uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from consentimentos where aluno_id = a and revogado_em is null and fotos)
$$;

-- ---------- PDFs enviados pelo aluno ----------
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
  select count(*)::int from envios_pdf where aluno_id = a and status = 'pendente'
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

-- ---------- Fotos ----------
create table if not exists public.fotos (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.organizacoes(id) on delete cascade,
  aluno_id   uuid not null references public.alunos(id) on delete cascade,
  caminho    text not null unique,
  posicao    text not null default 'frente' check (posicao in ('frente','costas','lado_d','lado_e','outra')),
  data       date not null default current_date check (data <= current_date + 1),
  criado_em  timestamptz not null default now(),
  criado_por uuid default auth.uid()
);
create index if not exists fotos_aluno on public.fotos (aluno_id, data desc);

-- ---------- Agenda ----------
create table if not exists public.aulas (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizacoes(id) on delete cascade,
  professor_id uuid not null references public.membros(id) on delete cascade,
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
  select exists(select 1 from aulas where id = a and ativa and d >= inicio and (fim is null or d <= fim)
                and extract(dow from d)::smallint = any(dias_semana))
$$;

create or replace function public.carimbar_presenca() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then
    new.respondido_em := now();
    if tg_op = 'UPDATE' then new.aula_id := old.aula_id; new.aluno_id := old.aluno_id; new.data := old.data; end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_carimbar_presenca on public.presencas;
create trigger trg_carimbar_presenca before insert or update on public.presencas for each row execute function public.carimbar_presenca();

create or replace function public.carimbar_aviso() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') then new.criado_em := now(); new.criado_por := auth.uid(); end if;
  return new;
end $$;
drop trigger if exists trg_carimbar_aviso on public.avisos_aula;
create trigger trg_carimbar_aviso before insert on public.avisos_aula for each row execute function public.carimbar_aviso();

create or replace function public.proteger_aula() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') and tg_op = 'UPDATE' then
    new.org_id := old.org_id; new.criado_em := old.criado_em;
  end if;
  return new;
end $$;
drop trigger if exists trg_proteger_aula on public.aulas;
create trigger trg_proteger_aula before update on public.aulas for each row execute function public.proteger_aula();

-- ---------- Regras de acesso ----------
alter table public.envios_pdf  enable row level security;
alter table public.fotos       enable row level security;
alter table public.aulas       enable row level security;
alter table public.aula_alunos enable row level security;
alter table public.avisos_aula enable row level security;
alter table public.presencas   enable row level security;

drop policy if exists pdf_ler on public.envios_pdf;
drop policy if exists pdf_incluir on public.envios_pdf;
drop policy if exists pdf_alterar on public.envios_pdf;
drop policy if exists pdf_remover on public.envios_pdf;
create policy pdf_ler on public.envios_pdf for select using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));
create policy pdf_incluir on public.envios_pdf for insert with check (
  org_id = org_do_aluno(aluno_id) and caminho like aluno_id::text || '/pdf/%' and pdfs_pendentes(aluno_id) < 10
  and ((sou_o_aluno(aluno_id) and tem_consentimento(aluno_id)) or gerencio_aluno(aluno_id)));
create policy pdf_alterar on public.envios_pdf for update using (gerencio_aluno(aluno_id)) with check (gerencio_aluno(aluno_id));
create policy pdf_remover on public.envios_pdf for delete using (gerencio_aluno(aluno_id));

drop policy if exists foto_ler on public.fotos;
drop policy if exists foto_incluir on public.fotos;
drop policy if exists foto_alterar on public.fotos;
drop policy if exists foto_remover on public.fotos;
create policy foto_ler on public.fotos for select using ((gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id)) or sou_o_aluno(aluno_id));
create policy foto_incluir on public.fotos for insert with check (
  org_id = org_do_aluno(aluno_id) and caminho like aluno_id::text || '/foto/%'
  and gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id));
create policy foto_alterar on public.fotos for update using (gerencio_aluno(aluno_id) and tem_consentimento_fotos(aluno_id)) with check (gerencio_aluno(aluno_id));
create policy foto_remover on public.fotos for delete using (gerencio_aluno(aluno_id));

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
create policy pr_incluir on public.presencas for insert with check (
  sou_o_aluno(aluno_id) and exists(select 1 from public.aula_alunos aa where aa.aula_id = presencas.aula_id and aa.aluno_id = presencas.aluno_id)
  and data between current_date and current_date + 60 and aula_ocorre(aula_id, data));
create policy pr_alterar on public.presencas for update using (sou_o_aluno(aluno_id) and data >= current_date)
  with check (sou_o_aluno(aluno_id) and data >= current_date);

-- ---------- Permissões das tabelas ----------
revoke all on public.envios_pdf, public.fotos, public.aulas, public.aula_alunos, public.avisos_aula, public.presencas from anon;
grant select, insert, delete on public.envios_pdf to authenticated;
grant update (status) on public.envios_pdf to authenticated;
grant select, insert, delete on public.fotos to authenticated;
grant update (posicao, data) on public.fotos to authenticated;
grant select, insert, update, delete on public.aulas to authenticated;
grant select, insert, delete on public.aula_alunos to authenticated;
grant select, insert, delete on public.avisos_aula to authenticated;
grant select, insert on public.presencas to authenticated;
grant update (resposta) on public.presencas to authenticated;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('org_do_aluno','tem_consentimento_fotos','pdfs_pendentes','gerencio_aula','participo_aula','aula_ocorre')
  loop execute format('revoke all on function %s from public, anon', f); execute format('grant execute on function %s to authenticated', f); end loop;
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('carimbar_envio','carimbar_presenca','carimbar_aviso','proteger_aula')
  loop execute format('revoke all on function %s from public, anon, authenticated', f); end loop;
end $$;


-- ---------- Diário do aluno e anamnese atualizável ----------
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
alter table public.diario_aluno enable row level security;
drop policy if exists di_ler on public.diario_aluno;
drop policy if exists di_incluir on public.diario_aluno;
drop policy if exists di_alterar on public.diario_aluno;
drop policy if exists di_remover on public.diario_aluno;
create policy di_ler on public.diario_aluno for select using (gerencio_aluno(aluno_id) or sou_o_aluno(aluno_id));
create policy di_incluir on public.diario_aluno for insert with check (
  sou_o_aluno(aluno_id) and tem_consentimento(aluno_id) and org_id = org_do_aluno(aluno_id)
  and data between current_date - 7 and current_date);
create policy di_alterar on public.diario_aluno for update using (sou_o_aluno(aluno_id) and data >= current_date - 7)
  with check (sou_o_aluno(aluno_id) and tem_consentimento(aluno_id) and data between current_date - 7 and current_date);
create policy di_remover on public.diario_aluno for delete using (sou_o_aluno(aluno_id));
revoke all on public.diario_aluno from anon;
grant select, insert, delete on public.diario_aluno to authenticated;
grant update (peso, sono, dor, dor_local, cansaco, treino) on public.diario_aluno to authenticated;

-- O aluno atualiza a própria anamnese quando quiser (substitui o envio pendente)
create or replace function public.atualizar_pre(p_anamnese jsonb, p_parq jsonb)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare a uuid; o uuid; r uuid;
begin
  select id, org_id into a, o from alunos where user_id = auth.uid() order by criado_em limit 1;
  if a is null then raise exception 'sem permissão'; end if;
  if not tem_consentimento(a) then raise exception 'sem permissão'; end if;
  update pre_avaliacoes set anamnese = coalesce(p_anamnese,'{}'), parq = coalesce(p_parq,'{}'), criado_em = now()
  where aluno_id = a and usada_em is null returning id into r;
  if r is null then
    insert into pre_avaliacoes(aluno_id, org_id, anamnese, parq) values (a, o, coalesce(p_anamnese,'{}'), coalesce(p_parq,'{}')) returning id into r;
  end if;
  return r;
end $$;
revoke all on function public.atualizar_pre(jsonb, jsonb) from public, anon;
grant execute on function public.atualizar_pre(jsonb, jsonb) to authenticated;

-- ---------- Storage: bucket privado e regras dos arquivos ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avaliacao', 'avaliacao', false, 10485760, array['application/pdf','image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists setia_arq_ler on storage.objects;
drop policy if exists setia_arq_incluir on storage.objects;
drop policy if exists setia_arq_remover on storage.objects;
create policy setia_arq_ler on storage.objects for select to authenticated using (
  bucket_id = 'avaliacao' and (
    ((storage.foldername(name))[2] = 'pdf' and (gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1])) or sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))))
    or ((storage.foldername(name))[2] = 'foto' and ((gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1])) and tem_consentimento_fotos(public.uuid_ou_nulo((storage.foldername(name))[1])))
                                                     or sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))))));
create policy setia_arq_incluir on storage.objects for insert to authenticated with check (
  bucket_id = 'avaliacao' and (
    ((storage.foldername(name))[2] = 'pdf' and lower(name) like '%.pdf'
      and ((sou_o_aluno(public.uuid_ou_nulo((storage.foldername(name))[1])) and tem_consentimento(public.uuid_ou_nulo((storage.foldername(name))[1])))
           or gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))))
    or ((storage.foldername(name))[2] = 'foto' and gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1]))
        and tem_consentimento_fotos(public.uuid_ou_nulo((storage.foldername(name))[1])))));
create policy setia_arq_remover on storage.objects for delete to authenticated using (
  bucket_id = 'avaliacao' and gerencio_aluno(public.uuid_ou_nulo((storage.foldername(name))[1])));
