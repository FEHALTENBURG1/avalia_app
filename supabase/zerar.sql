-- =====================================================================
-- Apaga as tabelas e funções do app (versão antiga) para rodar o schema.sql de novo.
-- APAGA TODOS OS DADOS DO APP. As contas de login (auth.users) continuam.
-- Uso: rode este arquivo no SQL Editor e, em seguida, o schema.sql.
-- =====================================================================
drop trigger if exists trg_vincular_conta on auth.users;

drop table if exists public.consentimentos_fotos, public.diario_aluno, public.presencas, public.avisos_aula, public.aula_alunos, public.aulas, public.fotos, public.envios_pdf, public.solicitacoes, public.admins_plataforma, public.pre_avaliacoes, public.notas_avaliacao, public.log_acesso,
  public.avaliacoes, public.consentimentos, public.alunos, public.membros,
  public.organizacoes cascade;

do $$ declare f record; begin
  for f in
    select p.oid::regprocedure as assinatura
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'minhas_orgs','sou_dono','gerencio_aluno','gerencio_linha','maior_de_idade',
      'sou_o_aluno','tem_consentimento','vincular_conta','criar_organizacao',
      'registrar_acesso','revogar_consentimento','marcar_pre_usada',
      'excluir_aluno_definitivo','auditar','proteger_aluno','proteger_membro',
      'carimbar_consentimento','carimbar_avaliacao','proteger_org','carimbar_pre',
      'checar_limite','sou_admin','solicitar_estudio','aprovar_solicitacao','recusar_solicitacao','admin_estudios','admin_alterar_estudio','validar_avaliacao','uuid_ou_nulo','org_do_aluno','tem_consentimento_fotos','pdfs_pendentes','carimbar_envio','gerencio_aula','participo_aula','aula_ocorre','carimbar_presenca','carimbar_aviso','proteger_aula','atualizar_pre','hoje_br','posso_ver_aluno','carimbar_cons_fotos','limitar_envios','responder_presenca','salvar_diario','revogar_fotos','auditar_simples','arquivo_registrado')
  loop
    execute 'drop function ' || f.assinatura || ' cascade';
  end loop;
end $$;
alter table if exists public.consentimentos drop column if exists fotos;
drop policy if exists setia_arq_ler on storage.objects;
drop policy if exists setia_arq_incluir on storage.objects;
drop policy if exists setia_arq_remover on storage.objects;
-- O bucket "avaliacao" e os arquivos ficam; apague-os pelo painel Storage se quiser começar do zero.
