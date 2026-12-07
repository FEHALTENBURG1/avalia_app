-- =====================================================================
-- Aluno de exemplo (dados do relatório do F. S., sem identificação) com 4 avaliações.
-- Troque o e-mail abaixo pelo do RESPONSÁVEL do estúdio que vai receber o exemplo
-- (o estúdio precisa existir: aprovado na Plataforma ou criado por você).
-- Para apagar depois: no app, ou
--   delete from public.alunos where nome = 'Aluno exemplo F. S.';
-- =====================================================================
do $$
declare
  email_dono text := 'seu-email@exemplo.com';  -- <<< troque aqui
  o uuid; m uuid; n text; u uuid; a uuid; v uuid;
begin
  select mb.org_id, mb.id, mb.nome, mb.user_id into o, m, n, u
  from membros mb where mb.email = email_dono and mb.papel = 'dono' limit 1;
  if o is null then raise exception 'Nenhum estúdio tem % como responsável. Aprove ou crie o estúdio antes.', email_dono; end if;
  if exists(select 1 from alunos where org_id = o and nome = 'Aluno exemplo F. S.') then raise exception 'O aluno de exemplo já existe neste estúdio.'; end if;
  insert into alunos(org_id,professor_id,nome,sexo,nascimento,matricula,metas,reaval_dias)
  values (o,m,'Aluno exemplo F. S.','M','1969-01-01','001','{"fat":22,"waist":94}'::jsonb,90) returning id into a;
  insert into consentimentos(aluno_id,versao_termo,meio,registrado_por) values (a,'exemplo','papel',u);
  insert into avaliacoes(org_id,aluno_id,data,avaliador_id,avaliador_nome,peso,altura,anamnese,parq,dobras,diametros,perimetros,importado,protocolo)
  values (o,a,'2026-01-27',m,n,89.5,173,'{"nivel": "Ativo", "tabSit": "Não classificado", "objetivo": "Redução de peso, gordura e ganho de massa", "afPret": "Treino funcional"}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{"ombro": 120.4, "torax": 107, "cintura": 99, "abdomen": 102.6, "quadril": 105.5, "bracoDR": 35.8, "bracoDC": 36, "antebD": 29, "bracoER": 35, "bracoEC": 35.4, "antebE": 28.8, "coxaD": 64.5, "pantD": 40.8, "coxaE": 63.5, "pantE": 40.3}'::jsonb,'{"fatPct": 33.52, "somXY": [-7.96, 5.55]}'::jsonb,'jp7') returning id into v;
  insert into notas_avaliacao(avaliacao_id,org_id,texto) values (v,o,'');
  insert into avaliacoes(org_id,aluno_id,data,avaliador_id,avaliador_nome,peso,altura,anamnese,parq,dobras,diametros,perimetros,importado,protocolo)
  values (o,a,'2026-02-26',m,n,88,173,'{"nivel": "Ativo", "tabSit": "Não classificado", "objetivo": "Redução de peso, gordura e ganho de massa", "afPret": "Treino funcional"}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{"ombro": 118.5, "torax": 105.8, "cintura": 97.8, "abdomen": 101.5, "quadril": 104.7, "bracoDR": 35.4, "bracoDC": 35.8, "antebD": 29, "bracoER": 34.9, "bracoEC": 35.3, "antebE": 28.4, "coxaD": 63.4, "pantD": 40, "coxaE": 63.9, "pantE": 40}'::jsonb,'{"fatPct": 30.93, "somXY": [-7.68, 5.36]}'::jsonb,'jp7') returning id into v;
  insert into notas_avaliacao(avaliacao_id,org_id,texto) values (v,o,'');
  insert into avaliacoes(org_id,aluno_id,data,avaliador_id,avaliador_nome,peso,altura,anamnese,parq,dobras,diametros,perimetros,importado,protocolo)
  values (o,a,'2026-03-24',m,n,86.6,173,'{"nivel": "Ativo", "tabSit": "Não classificado", "objetivo": "Redução de peso, gordura e ganho de massa", "afPret": "Treino funcional"}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{}'::jsonb,'{"ombro": 117.8, "torax": 104.8, "cintura": 98.4, "abdomen": 97.3, "quadril": 103.4, "bracoDR": 33.8, "bracoDC": 35.3, "antebD": 28.8, "bracoER": 32.5, "bracoEC": 34.8, "antebE": 28.4, "coxaD": 62.4, "pantD": 39.8, "coxaE": 61.5, "pantE": 39.9}'::jsonb,'{"fatPct": 28.05, "somXY": [-6.8, 5.78]}'::jsonb,'jp7') returning id into v;
  insert into notas_avaliacao(avaliacao_id,org_id,texto) values (v,o,'');
  insert into avaliacoes(org_id,aluno_id,data,avaliador_id,avaliador_nome,peso,altura,anamnese,parq,dobras,diametros,perimetros,importado,protocolo)
  values (o,a,'2026-04-28',m,n,91,173,'{"nivel": "Ativo", "tabSit": "Não classificado", "objetivo": "Redução de peso, gordura e ganho de massa", "afPret": "Treino funcional"}'::jsonb,'{}'::jsonb,'{"tr": 13, "se": 38.9, "sp": 42.5, "pm": 11.8}'::jsonb,'{"um": 7.0, "fe": 10.5}'::jsonb,'{"ombro": 118, "torax": 106, "cintura": 99.3, "abdomen": 101, "quadril": 106.5, "bracoDR": 35, "bracoDC": 36, "antebD": 26, "bracoER": 35, "bracoEC": 35, "antebE": 28.8, "coxaD": 65, "pantD": 40.8, "coxaE": 63.5, "pantE": 40}'::jsonb,'{"fatPct": 29.0, "somXY": null}'::jsonb,'jp7') returning id into v;
  insert into notas_avaliacao(avaliacao_id,org_id,texto) values (v,o,'Dobras do protocolo de 7 não vieram no relatório de origem; % de gordura importado.');
  raise notice 'Aluno de exemplo criado no estúdio %.', o;
end $$;
