-- Correção: dá às contas logadas acesso às tabelas (o RLS continua filtrando as linhas).
-- Rode uma vez no SQL Editor se aparecer "permission denied for table".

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
