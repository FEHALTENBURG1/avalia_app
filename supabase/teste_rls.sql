-- Testes das regras de acesso num Postgres local. NÃO rodar no Supabase de produção.
-- 1) mock de autenticação
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$; do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
create schema auth;
create table auth.users(id uuid primary key default gen_random_uuid(), email text, email_confirmed_at timestamptz);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
grant usage on schema auth to authenticated; grant execute on function auth.uid() to authenticated, anon; create schema if not exists storage; create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]); create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id), name text, owner uuid default auth.uid(), created_at timestamptz default now(), unique(bucket_id,name)); alter table storage.objects enable row level security; create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name,'/'))[1:array_length(string_to_array(name,'/'),1)-1] $$; grant usage on schema storage to authenticated; grant select, insert, delete on storage.objects to authenticated; grant execute on function storage.foldername(text) to authenticated;

-- 2) rode supabase/schema.sql, depois:
-- (as permissões das tabelas já vêm no schema.sql, como num projeto novo do Supabase)
-- 3) roteiro de ataques (use um banco novo para cada roteiro)
\set ON_ERROR_STOP 0
\pset footer off
insert into auth.users(id,email,email_confirmed_at) values
('00000000-0000-0000-0000-000000000001','robson@x.com',now()),
('00000000-0000-0000-0000-000000000002','prof2@x.com',null),
('00000000-0000-0000-0000-000000000003','outro@x.com',now()),
('00000000-0000-0000-0000-000000000004','aluno@x.com',null),
('00000000-0000-0000-0000-000000000005','menor@x.com',now());
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003'); -- quem abre estúdio nos testes é administrador
create or replace function pg_temp.u(x text) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-00000000000'||x,false); end $$;
set role authenticated;
select pg_temp.u('3'); select criar_organizacao('Org B','Outro') is not null as orgB;
select pg_temp.u('1'); select criar_organizacao('Estúdio Robson','Robson') is not null as orgA;
\echo A1 segunda org para a mesma conta deve falhar
select criar_organizacao('Outra','Robson');
insert into membros(org_id,email,nome) select id,'prof2@x.com','Prof 2' from organizacoes;
\echo A2 insert aluno COM returning (dono) deve funcionar
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select m.org_id,m.id,'Aluno 1','M','1969-01-01','aluno@x.com' from membros m where m.papel='dono' returning nome;
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select m.org_id,m.id,'Menor','F','2012-01-01','menor@x.com' from membros m where m.papel='dono' returning nome;
reset role; update auth.users set email_confirmed_at=now() where email in ('aluno@x.com','prof2@x.com'); 
-- menor confirmado ja na criacao: vincular manualmente simulando confirmação posterior
update auth.users set email_confirmed_at=null where email='menor@x.com'; update auth.users set email_confirmed_at=now() where email='menor@x.com';
select nome, user_id is not null as vinculado from alunos order by nome;
set role authenticated;
select pg_temp.u('2');
\echo A3 prof2 insere aluno proprio com returning
insert into alunos(org_id,professor_id,nome,sexo,nascimento) select org_id,id,'Aluno do Prof2','F','1990-01-01' from membros where user_id=auth.uid() returning nome;
\echo A4 prof2 tenta colocar professor de outra org
insert into alunos(org_id,professor_id,nome,sexo,nascimento) select (select org_id from membros where user_id=auth.uid()),(select id from membros where nome='Outro'),'X','F','1990-01-01';
\echo A5 prof2 tenta setar user_id no insert para si mesmo
insert into alunos(org_id,professor_id,nome,sexo,nascimento,user_id) select org_id,id,'Forjado','F','1990-01-01',auth.uid() from membros where user_id=auth.uid();
select nome, user_id is null as user_id_nulo from alunos where nome in ('Forjado');
\echo A6 prof2 tenta consentimento eletronico forjado
update alunos set user_id=auth.uid() where nome='Forjado';
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','eletronico' from alunos where nome='Forjado';
select count(*) as cons_forjado_0 from consentimentos c join alunos a on a.id=c.aluno_id where a.nome='Forjado';
select pg_temp.u('1');
insert into consentimentos(aluno_id,versao_termo,meio,aceito_em) select id,'v1','papel','2001-01-01' from alunos where nome='Aluno 1';
select aceito_em::date = current_date as aceito_hoje from consentimentos;
\echo A7 avaliacao com avaliador_id e criado_em forjados
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura,avaliador_id,criado_em) select org_id,id,current_date,'R',91,173,null,'2001-01-01' from alunos where nome='Aluno 1' returning avaliador_id is not null as carimbado, criado_em::date=current_date as criado_hoje;
select pg_temp.u('4');
\echo A8 aluno revoga
select revogar_consentimento((select id from alunos));
select pg_temp.u('1');
\echo A9 dono tenta desfazer revogacao (UPDATE direto)
update consentimentos set revogado_em=null;
select count(*) filter (where revogado_em is null) as ativos_0 from consentimentos;
\echo A10 alterar avaliacao apos revogacao deve falhar
update avaliacoes set peso=81 returning peso;
\echo A11 menor tenta aceitar termo eletronico
select pg_temp.u('5');
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','eletronico' from alunos;
\echo A12 org B forja log em A
select pg_temp.u('3');
select registrar_acesso('ver_relatorio','alunos',(select id from alunos where nome='Aluno 1' limit 1));
reset role; select count(*) as log_orgB_em_A_0 from log_acesso where user_id='00000000-0000-0000-0000-000000000003';
set role authenticated; select pg_temp.u('1');
\echo A13 dono tenta mudar o proprio papel/desativar e roubar user_id
update membros set user_id='00000000-0000-0000-0000-000000000003' where nome='Prof 2';
reset role; select nome, user_id from membros order by nome;

-- 4) roteiro básico (banco novo)
\set ON_ERROR_STOP 0
insert into auth.users(id,email,email_confirmed_at) values
('00000000-0000-0000-0000-000000000001','robson@x.com',now()),
('00000000-0000-0000-0000-000000000002','prof2@x.com',null),
('00000000-0000-0000-0000-000000000003','outro@x.com',now()),
('00000000-0000-0000-0000-000000000004','aluno@x.com',null);
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003'); -- quem abre estúdio nos testes é administrador
create or replace function pg_temp.as_user(u text) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub',u,false); end $$;

set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-000000000001');
select criar_organizacao('Estúdio Robson','Robson') is not null as "1_org_criada";
insert into membros(org_id,email,nome) select id,'prof2@x.com','Prof 2' from organizacoes;
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select m.org_id,m.id,'Aluno 1','M','1969-01-01','aluno@x.com' from membros m where m.papel='dono';
\echo 4a_sem_consentimento_deve_falhar
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura) select org_id,id,current_date,'Robson',91,173 from alunos;
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','papel' from alunos;
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura) select org_id,id,current_date,'Robson',91,173 from alunos;
select count(*) as "4b_avaliacoes_robson (1)" from avaliacoes;
reset role;
-- prof2 e aluno confirmam e-mail
update auth.users set email_confirmed_at=now() where email in ('prof2@x.com');
select (select user_id from alunos) is null as "3a_aluno_nao_vinculado_sem_confirmar";
update auth.users set email_confirmed_at=now() where email='aluno@x.com';
select (select user_id from alunos) is not null as "3b_aluno_vinculado", (select count(*) from membros where user_id is not null) as "2_membros_vinculados (2)";

set role authenticated;
select pg_temp.as_user('00000000-0000-0000-0000-000000000004');
select count(*) as "5a_aluno_ve_propria (1)" from avaliacoes;
select count(*) as "5b_aluno_ve_org (1)" from organizacoes;
select count(*) as "5c_aluno_ve_membros (0)" from membros;
\echo 5d_aluno_insere_deve_falhar
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura) select org_id,id,current_date,'x',80,170 from alunos;
update avaliacoes set peso=50;
select peso as "5e_peso_inalterado (91)" from avaliacoes;

select pg_temp.as_user('00000000-0000-0000-0000-000000000002');
select count(*) as "6a_prof2_ve_aluno_alheio (0)" from alunos;
select count(*) as "6b_prof2_ve_avaliacoes (0)" from avaliacoes;
\echo 6c_prof2_excluir_deve_falhar
select excluir_aluno_definitivo((select id from alunos limit 1));
\echo 6d_prof2_incluir_membro_deve_falhar
insert into membros(org_id,email,nome) select org_id,'z@x.com','Z' from membros limit 1;

select pg_temp.as_user('00000000-0000-0000-0000-000000000003');
select count(*) as "7a_outra_org_alunos (0)" from alunos, (select 1) x;
select count(*) as "7b_outra_org_aval (0)" from avaliacoes;
select count(*) as "7c_outra_org_log (0)" from log_acesso;

select pg_temp.as_user('00000000-0000-0000-0000-000000000001');
select count(*) > 0 as "8_dono_le_log" from log_acesso;
\echo 9_limite_de_alunos

-- 5) roteiro das funções novas (banco novo)
\set ON_ERROR_STOP 0
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-0000-0000-000000000001','r@x.com',now()),('00000000-0000-0000-0000-000000000004','a@x.com',null),('00000000-0000-0000-0000-000000000003','b@x.com',now());
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003'); -- quem abre estúdio nos testes é administrador
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false); select criar_organizacao('Outro estudio','Beto') is not null;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select criar_organizacao('Estudio','Robson') is not null;
\echo N1 dono salva logo e tenta mudar plano/limite
update organizacoes set logo='data:image/png;base64,AAAA' returning logo is not null;
update organizacoes set plano='academia', limite_alunos=9999;
\echo N2 logo invalida
update organizacoes set logo='javascript:alert(1)';
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email,telefone,metas,reaval_dias) select org_id,id,'Aluno A','M','1969-01-01','a@x.com','(61) 99999-9999','{"fat":22}',90 from membros where user_id=auth.uid() returning telefone, reaval_dias;
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','papel' from alunos;
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura,protocolo,dobras_medidas) select org_id,id,current_date,'R',91,173,'jp3','{"tr":[13,14,13]}' from alunos returning protocolo;
reset role; update auth.users set email_confirmed_at=now() where email='a@x.com';
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
\echo N3 aluno envia pre-avaliacao com usada_em forjado
insert into pre_avaliacoes(aluno_id,org_id,anamnese,parq,usada_em) select id,org_id,'{"sono":"Ruim"}','{"q0":"Não"}',now() from alunos returning usada_em is null as usada_nula;
\echo N4 aluno tenta marcar como usada / apagar
select marcar_pre_usada((select id from pre_avaliacoes));
delete from pre_avaliacoes;
select 'aluno ve org e logo', count(*) from organizacoes where logo is not null;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
\echo N5 outro estudio nao ve pre nem logo alheia
select 'pre alheia', count(*) from pre_avaliacoes; select 'org alheia', count(*) from organizacoes where nome='Estudio';
\echo N6 outro estudio tenta marcar pre alheia
select marcar_pre_usada((select id from pre_avaliacoes limit 1));
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
\echo N7 professor le e marca pre
select 'pre visivel', count(*) from pre_avaliacoes where usada_em is null; select marcar_pre_usada((select id from pre_avaliacoes)); select 'pre usada', count(*) from pre_avaliacoes where usada_em is not null;
\echo N8 segunda pre pendente deve falhar
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
insert into pre_avaliacoes(aluno_id,org_id) select id,org_id from alunos;
insert into pre_avaliacoes(aluno_id,org_id) select id,org_id from alunos;
\echo N9 aluno tenta ler plano da org
select plano from organizacoes;
\echo N10 revogar apaga pre pendente
select revogar_consentimento((select id from alunos));
reset role; select 'pendentes apos revogar', count(*) from pre_avaliacoes where usada_em is null;

-- 6) logo do estúdio (banco novo)
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-0000-0000-000000000001','r@x.com',now()),('00000000-0000-0000-0000-000000000004','a@x.com',null);
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003'); -- quem abre estúdio nos testes é administrador
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select criar_organizacao('Estudio','Robson') is not null;
update organizacoes set logo='data:image/png;base64,AAAA' returning id is not null as dono_atualizou;
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select org_id,id,'Aluno A','M','1969-01-01','a@x.com' from membros;
reset role; update auth.users set email_confirmed_at=now() where email='a@x.com';
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select 'aluno ve nome+logo', nome, logo is not null from organizacoes;
select 'aluno via join', a.nome, o.nome from alunos a join organizacoes o on o.id=a.org_id;

-- 7) notas privadas (banco novo)
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-0000-0000-000000000001','r@x.com',now()),('00000000-0000-0000-0000-000000000004','a@x.com',null);
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003'); -- quem abre estúdio nos testes é administrador
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select criar_organizacao('Estudio','Robson');
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select org_id,id,'Aluno A','M','1969-01-01','a@x.com' from membros;
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','papel' from alunos;
insert into avaliacoes(org_id,aluno_id,data,avaliador_nome,peso,altura) select org_id,id,current_date,'R',91,173 from alunos;
insert into notas_avaliacao(avaliacao_id,org_id,texto) select id,org_id,'segredo' from avaliacoes returning texto;
insert into notas_avaliacao(avaliacao_id,org_id,texto) select id,org_id,'novo' from avaliacoes on conflict (avaliacao_id) do update set texto=excluded.texto returning texto;
reset role; update auth.users set email_confirmed_at=now() where email='a@x.com';
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select 'aluno_ve_avaliacao', count(*) from avaliacoes; select 'aluno_ve_notas', count(*) from notas_avaliacao;

-- 8) plataforma: pedido de acesso e aprovação (banco novo)
\set ON_ERROR_STOP 0
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-0000-0000-000000000009','admin@x.com',now()),('00000000-0000-0000-0000-000000000001','r@x.com',now()),('00000000-0000-0000-0000-000000000002','semconf@x.com',null),('00000000-0000-0000-0000-000000000003','b@x.com',now());
insert into public.admins_plataforma values ('00000000-0000-0000-0000-000000000009');
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
\echo P1 professor comum nao abre estudio direto (deve falhar)
select criar_organizacao('Estudio','Robson');
\echo P2 professor pede acesso; segundo pedido pendente falha
select solicitar_estudio('Estudio Robson','Robson','(61) 99999-9999') is not null as pedido;
select solicitar_estudio('Outro','Robson',null);
\echo P3 nao ve admin, nao aprova o proprio pedido, nao le estudios nem admins
select sou_admin() as sou_admin;
select aprovar_solicitacao((select id from solicitacoes limit 1),'academia',9999);
select admin_estudios();
select count(*) from admins_plataforma;
select 've o proprio pedido', count(*) from solicitacoes;
\echo P4 conta sem e-mail confirmado nao pede acesso
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
select solicitar_estudio('X estudio','Y',null);
\echo P5 outro usuario nao ve pedido alheio
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
select 'pedido alheio', count(*) from solicitacoes;
\echo P6 admin ve, aprova com plano e limite
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
select 'admin ve pedidos', count(*) from solicitacoes;
select aprovar_solicitacao((select id from solicitacoes where status='pendente'),'individual',60) is not null as aprovado;
select aprovar_solicitacao((select id from solicitacoes limit 1),'individual',60);
select nome, plano, limite_alunos, dono_email, professores, alunos from admin_estudios();
\echo P7 admin nao ve dados de alunos do estudio
select 'admin ve alunos', count(*) from alunos; select 'admin ve membros', count(*) from membros;
\echo P8 dono aprovado entra, nao muda o proprio plano; admin muda
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select papel from membros where user_id = auth.uid();
update organizacoes set plano='academia', limite_alunos=9999;
select admin_alterar_estudio((select org_id from membros where user_id=auth.uid()),'academia',9999);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
select admin_alterar_estudio((select id from admin_estudios() limit 1),'estudio',200);
select admin_alterar_estudio((select id from admin_estudios() limit 1),'estudio',0);
reset role; select 'plano final', plano, limite_alunos from organizacoes;
\echo P9 recusa
set role authenticated; select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
select solicitar_estudio('Studio B','Beto',null) is not null;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000009',false);
select recusar_solicitacao((select id from solicitacoes where status='pendente'));
select status from solicitacoes order by criado_em;


-- 9) PDFs, fotos, agenda, diário (banco novo)
\set ON_ERROR_STOP 0
insert into auth.users(id,email,email_confirmed_at) values ('00000000-0000-0000-0000-000000000001','r@x.com',now()),('00000000-0000-0000-0000-000000000003','b@x.com',now()),('00000000-0000-0000-0000-000000000004','a@x.com',null),('00000000-0000-0000-0000-000000000006','c@x.com',null);
insert into public.admins_plataforma select id from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003');
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false); select criar_organizacao('Outro','Beto') is not null;
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select org_id,id,'Aluno C','F','1990-01-01','c@x.com' from membros where user_id=auth.uid();
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','papel' from alunos;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false); select criar_organizacao('Estudio','Robson') is not null;
insert into alunos(org_id,professor_id,nome,sexo,nascimento,email) select org_id,id,'Aluno A','M','1980-01-01','a@x.com' from membros where user_id=auth.uid();
insert into consentimentos(aluno_id,versao_termo,meio) select id,'v1','papel' from alunos;
reset role; update auth.users set email_confirmed_at=now() where email in ('a@x.com','c@x.com');
create temp table ids as select (select id from alunos where nome='Aluno A') a, (select id from alunos where nome='Aluno C') c; grant select on ids to authenticated;
set role authenticated;
\echo S1 aluno envia o proprio PDF (ok, status forcado pendente)
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
insert into storage.objects(bucket_id,name) select 'avaliacao', a||'/pdf/r1.pdf' from ids returning name is not null as obj_ok;
insert into envios_pdf(org_id,aluno_id,caminho,nome_arquivo,tamanho,status) select org_do_aluno(a),a,a||'/pdf/r1.pdf','r1.pdf',1000,'importado' from ids returning status;
\echo S2 aluno tenta pasta de outro aluno e tenta foto (devem falhar)
insert into storage.objects(bucket_id,name) select 'avaliacao', c||'/pdf/x.pdf' from ids;
insert into storage.objects(bucket_id,name) select 'avaliacao', a||'/foto/x.jpg' from ids;
insert into envios_pdf(org_id,aluno_id,caminho,nome_arquivo) select org_do_aluno(c),c,c||'/pdf/x.pdf','x.pdf' from ids;
\echo S3 aluno nao muda status nem apaga arquivo
update envios_pdf set status='importado'; select status from envios_pdf;
delete from storage.objects; select 'objs apos delete do aluno', count(*) from storage.objects;
\echo S4 professor: foto sem consentimento de fotos falha; com consentimento passa
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
insert into storage.objects(bucket_id,name) select 'avaliacao', a||'/foto/f1.jpg' from ids;
insert into consentimentos(aluno_id,versao_termo,meio,fotos) select a,'v2','papel',true from ids;
insert into storage.objects(bucket_id,name) select 'avaliacao', a||'/foto/f1.jpg' from ids returning name is not null as foto_obj;
insert into fotos(org_id,aluno_id,caminho,posicao) select org_do_aluno(a),a,a||'/foto/f1.jpg','frente' from ids returning posicao;
select 'prof ve pdf', count(*) from envios_pdf; update envios_pdf set status='importado', caminho='hack' returning status, caminho like '%/pdf/r1.pdf' as caminho_preservado;
\echo S5 outro estudio nao ve nem escreve
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
select 'outro ve objs', count(*) from storage.objects; select 'outro ve fotos', count(*) from fotos; select 'outro ve pdfs', count(*) from envios_pdf;
insert into storage.objects(bucket_id,name) select 'avaliacao', a||'/pdf/y.pdf' from ids;
\echo S6 aluno ve as proprias fotos e pdfs
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select 'aluno ve objs', count(*) from storage.objects; select 'aluno ve fotos', count(*) from fotos;
\echo S7 agenda
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
insert into aulas(org_id,professor_id,titulo,dias_semana,hora) select org_id,id,'Funcional',array[0,1,2,3,4,5,6]::smallint[],'07:00' from membros where user_id=auth.uid() returning titulo;
insert into aula_alunos select (select id from aulas), a from ids;
insert into aula_alunos select (select id from aulas), c from ids;
insert into avisos_aula(aula_id,data,texto) select id,current_date+1,'Amanha no parque' from aulas returning texto;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
select 'outro ve aulas', count(*) from aulas; insert into avisos_aula(aula_id,texto) select id,'x' from aulas;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select 'aluno ve aulas', count(*) from aulas; select 'aluno ve avisos', count(*) from avisos_aula;
insert into avisos_aula(aula_id,texto) select id,'x' from aulas;
\echo S8 presenca
insert into presencas(aula_id,aluno_id,data,resposta) select (select id from aulas),a,current_date+1,'vou' from ids returning resposta;
insert into presencas(aula_id,aluno_id,data,resposta) select (select id from aulas),a,current_date-1,'vou' from ids;
insert into presencas(aula_id,aluno_id,data,resposta) select (select id from aulas),a,current_date+90,'vou' from ids;
update presencas set resposta='nao_vou' returning resposta;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000006',false);
insert into presencas(aula_id,aluno_id,data,resposta) select (select id from aulas),c,current_date+1,'vou' from ids;
\echo S9 diario
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
insert into diario_aluno(org_id,aluno_id,peso,sono,dor,dor_local) select org_do_aluno(a),a,80,'bom',3,array['joelho'] from ids returning peso;
insert into diario_aluno(org_id,aluno_id,data,peso) select org_do_aluno(a),a,current_date-10,80 from ids;
insert into diario_aluno(org_id,aluno_id,dor_local) select org_do_aluno(a),a,array['nariz'] from ids;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select 'prof ve diario', count(*) from diario_aluno;
insert into diario_aluno(org_id,aluno_id,data,peso) select org_do_aluno(a),a,current_date-1,80 from ids;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',false);
select 'outro ve diario', count(*) from diario_aluno;
\echo S10 atualizar_pre
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select atualizar_pre('{"sono":"Ruim"}','{}') is not null; select atualizar_pre('{"sono":"Boa"}','{}') is not null;
select 'pendentes', count(*), max(anamnese->>'sono') from pre_avaliacoes;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select atualizar_pre('{}','{}');
\echo S11 revogar: professor deixa de ver fotos; aluno continua vendo
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',false);
select revogar_consentimento(a) from ids;
select 'aluno ve fotos apos revogar', count(*) from fotos;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);
select 'prof ve fotos apos revogar', count(*) from fotos; select 'prof ve obj foto', count(*) from storage.objects where name like '%/foto/%';
