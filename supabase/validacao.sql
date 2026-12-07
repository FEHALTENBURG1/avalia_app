-- Rejeita medidas impossíveis direto no banco (o app já confere antes de salvar).
-- Pode rodar mais de uma vez. Já está incluído no fim do schema.sql.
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
