# SETia Avaliação Física: como colocar no ar

O app é um único arquivo `index.html`. Sem configuração, ele abre em modo demonstração, com os dados guardados só no navegador. Para usar com professores e alunos de verdade, ligue o app a um projeto Supabase (banco de dados com login) e publique no GitHub Pages. Os dois têm plano gratuito.

## 1. Criar o banco no Supabase

1. Crie uma conta em supabase.com e um projeto novo. Em **Region**, escolha **South America (São Paulo)**.
2. No menu **SQL Editor**, cole todo o conteúdo de `supabase/schema.sql` e clique em **Run**. Isso cria as tabelas, as regras de acesso e o registro de auditoria.
   Se já rodou uma versão anterior, rode antes `supabase/zerar.sql` (apaga as tabelas do app, mantém as contas de login).
3. Em **Authentication > Sign In / Providers > Email**, deixe **Confirm email** ligado. Sem a confirmação, alguém poderia criar conta com o e-mail de um aluno e ver os dados dele.
4. Em **Authentication > URL Configuration**, coloque em **Site URL** o endereço onde o app vai ficar (passo 3), por exemplo `https://seuusuario.github.io/avaliacao/`.
5. Em **Project Settings > API**, copie a **Project URL** e a chave **anon public**.

## 2. Ligar o app ao banco

No `index.html`, procure a linha:

```js
const CFG={url:'',key:''};
```

e preencha com os valores copiados:

```js
const CFG={url:'https://xxxx.supabase.co',key:'eyJhbGciOi...'};
```

A chave anon é pública por desenho. Quem protege os dados são as regras de acesso (RLS) criadas no passo 1. Nunca coloque no arquivo a chave **service_role**.

## 3. Publicar no GitHub Pages

1. Crie um repositório (pode ser privado no plano pago do GitHub, ou público: o arquivo não contém dados de alunos).
2. Envie o `index.html` e a logo oficial com o nome `setia-logo.svg` (no design system SETia, a versão `setia-logo-transparente-fundo-escuro.svg`). Sem esse arquivo, o app mostra uma versão simplificada da marca.
3. Em **Settings > Pages**, escolha a branch `main` e a pasta raiz. O endereço aparece em alguns minutos.

O app não funciona com banco de dados dentro da visualização do claude.ai, porque ali conexões externas são bloqueadas. Lá ele fica sempre em modo demonstração.

## 4. Primeiro uso

1. **Responsável (Robson):** abre o endereço, clica em **Criar conta**, confirma o e-mail, entra e cria o estúdio. Ele vira o responsável da conta.
2. **Outros professores:** o responsável abre **Equipe de professores** e convida pelo e-mail. O professor cria a conta com esse mesmo e-mail e já entra ligado ao estúdio.
3. **Alunos:** o professor cadastra o aluno com o e-mail dele. O aluno cria a conta com esse e-mail, confirma e, no primeiro acesso, aceita o termo de consentimento. A partir daí vê as próprias avaliações.
4. **Termo em papel:** se o aluno não for usar o app, o professor marca no cadastro que o termo foi assinado em papel e guarda o original.

## 5. Quem pode o quê

| Ação | Responsável | Professor | Aluno |
| --- | --- | --- | --- |
| Ver alunos | Todos do estúdio | Só os que cadastrou | Só o próprio cadastro |
| Cadastrar e editar aluno | Sim | Os seus | Não |
| Criar, editar e excluir avaliação | Sim | Dos seus alunos | Não |
| Ver relatório | Sim | Dos seus alunos | Os próprios |
| Convidar professor | Sim | Não | Não |
| Excluir aluno e todos os dados (LGPD) | Sim | Dos seus alunos | Pede ao professor |
| Ler o registro de acessos | Sim | Não | Não |

Uma avaliação só pode ser salva ou alterada se houver termo de consentimento ativo. O banco aplica essa regra, não só a tela. Outras regras do banco:

- Termo eletrônico só para alunos com 18 anos ou mais; para menores, só termo em papel assinado pelo responsável.
- O aluno retira o consentimento e baixa os próprios dados pelo app. Ninguém desfaz a retirada.
- Quem avaliou, datas de criação, vínculo da conta do aluno e data do termo são gravados pelo banco, não pelo aparelho.
- Cada conta de e-mail pertence a um único estúdio.

## 6. Limites do plano gratuito do Supabase

- O projeto pausa depois de 7 dias sem uso. Para evitar, use o app toda semana ou agende um acesso automático (GitHub Actions).
- 500 MB de banco: dá para dezenas de milhares de avaliações.
- O plano gratuito não tem backup automático diário. Exporte as tabelas periodicamente em **Table Editor > Export**, ou passe para o plano Pro.

## 7. Limite de alunos por estúdio

Cada estúdio nasce com limite de 30 alunos (plano "teste"). Para mudar, rode no SQL Editor:

```sql
update organizacoes set plano = 'estudio', limite_alunos = 100 where nome = 'Nome do estúdio';
```

## Arquivos

- `index.html`: o aplicativo, no padrão visual IBM Carbon.
- `LICENSE-carbon-icons.txt`: licença Apache 2.0 dos ícones IBM Carbon embutidos no app. Mantenha no repositório.
- `supabase/schema.sql`: tabelas, regras de acesso (RLS), auditoria e funções.
- `supabase/zerar.sql`: apaga a versão anterior do banco do app, para rodar o `schema.sql` de novo.
- `supabase/teste_rls.sql`: roteiros usados para testar as regras de acesso e 13 tentativas de ataque num Postgres local.

## O que ainda não foi testado

O banco foi testado num Postgres 16 local que imita a autenticação do Supabase. O app foi testado no modo demonstração. A ligação do app com um projeto Supabase real (login, e-mail de confirmação, recuperação de senha) ainda precisa ser conferida no primeiro uso.

## Administração da plataforma

Só quem você aprova abre estúdio. Depois de rodar o `schema.sql` (ou, num banco que já existia, o `supabase/admin.sql`):

1. Crie sua conta pelo app e confirme o e-mail.
2. No SQL Editor, rode (com o seu e-mail):
   `insert into public.admins_plataforma(user_id) select id from auth.users where email = 'seu-email@exemplo.com' on conflict do nothing;`
3. Ao entrar, aparece a tela **Plataforma SETia**: pedidos de acesso (aprovar com plano e limite de alunos, ou recusar) e a lista de estúdios.

O professor que cria conta vê o formulário "Pedir acesso". Depois da aprovação, ele toca em "Verificar de novo" e entra no estúdio dele. A administração vê só contagens, nunca os dados dos alunos.

## PDFs, fotos, agenda e diário

Num banco que já existia, rode `supabase/recursos.sql` no SQL Editor (o `schema.sql` novo já inclui). Ele cria:

- o bucket privado **avaliacao** no Storage (PDFs e fotos, até 10 MB por arquivo);
- as tabelas de PDFs enviados, fotos, aulas, avisos, presença e diário do aluno, com as regras de acesso;
- a autorização de fotos dentro do consentimento.

Limites do plano gratuito do Supabase: 1 GB de arquivos. As fotos são reduzidas no celular antes do envio (cerca de 200 a 400 KB cada).

