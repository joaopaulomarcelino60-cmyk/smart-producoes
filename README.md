# Smart Produções — versão online (Supabase + Vercel)

<p align="center"><img src="logo-sp-v67.webp" alt="Logo SP do Smart Produções" width="180"></p>

Site sem build: `index.html` + logo/ícones SP v67 (`logo-sp-v67.webp`, `icon-192-v67.png`, `icon-512-v67.png`, `icon-maskable-512-v67.png`, `apple-touch-icon-v67.png`, favicons v67) + `manifest.json`. Sem IA externa e sem chave: a leitura da notinha roda no celular. O arquivo local `api/ia.js` ficou guardado, mas o aplicativo não usa.
Banco e contas no Supabase (projeto Smart Produções, São Paulo, plano gratuito).
A chave no código é a publishable (pública). Nunca colocar a service_role no site.

## Publicar (ordem certa)

1. **Supabase — tabelas:** Dashboard > projeto Smart Produções > **SQL Editor** >
   New query > colar todo o `schema.sql` > **Run**. Pode rodar de novo sem apagar dados.
2. **Supabase — email:** Authentication > Providers > Email > **desligar "Confirm email"**
   (senão a pessoa não completa o cadastro logo após criar a conta).
3. **Vercel — site:** publicar esta pasta como projeto estático (sem comando de build,
   pasta de saída = raiz). Um link só para toda a equipe.
4. **João entra primeiro:** abrir o link, Criar conta com nome real completo, foto do
   rosto, `joaopaulomarcelino60@gmail.com` e uma senha nova (não a falada na ligação).
   O dono entra aprovado automaticamente e vê a aba Usuários.
5. **Equipe:** mandar o link. Cada pessoa cria a própria conta; o João aprova e
   escolhe a categoria (gerente de produção, costureiro ou auxiliar) em Usuários.

## Republicar atualização

- Subir o número do `<meta name="app-version">` no `index.html` a cada republicação.
- Quem está dentro do aplicativo verifica a versão a cada 1 minuto (e ao voltar
  para a tela): recarrega sozinho se não estiver digitando/editando; se estiver,
  aparece "Nova versão disponível. Toque para atualizar". Ninguém sai da conta:
  o login fica guardado no aparelho e os dados ficam no Supabase.

## Teste no aparelho (João + um colega)

- João lança um corte com foto da notinha e pacotes; colega aprovado vê o corte
  aparecer sem atualizar a página, e o aviso de corte novo com o aplicativo aberto.
- "Ver foto" abre a foto; tamanhos só pares 34–48; selecionar pacotes muda soma e resto.
- Colega costureiro vê bônus na tesoura e não consegue editar corte/bônus.
- Auxiliar vê corte, Quadro e Sugestão; bônus bloqueado; lança diária própria.
- Valor por peça de um não aparece para o outro, nem para o João.
- Quadro mostra só selecionados; compartilhar no WhatsApp sem ganho (ganho só marcando).
- Bloquear um usuário: ele passa a ver só "Esse aplicativo foi bloqueado pelo administrador."
- Adicionar à tela inicial pelo navegador (sem pop-up automático).

## Limites conhecidos

- Notificação só com o aplicativo aberto (sem push com ele fechado).
- Leitura da notinha no celular, tentando até 3 jeitos de preparar a foto; se não identificar, dá para completar na mão.
- Foto do rosto é obrigatória e o João confere na aprovação; não há checagem
  automática de rosto/nome fictício nesta versão.
- Fotos ficam comprimidas no banco (limite no schema); plano gratuito do Supabase
  pode pausar após cerca de 1 semana sem uso — basta abrir o projeto para reativar.

## Apagar teste/erro (dono e gerente de produção)

- Corte de qualquer pessoa/semana: botão no corte da semana atual, ou
  Histórico > "Ver cortes" na semana desejada. Semana travada: só o dono apaga.
- Pacote individual, recado (atual e anteriores) e sugestão recebida
  (sugestão só o dono vê/apaga) têm botão de apagar com confirmação.
- Conta de usuário não se apaga por aqui: bloquear em Usuários é o caminho.
- Para o gerente/dono apagar recado de outra pessoa, rodar uma vez no
  Supabase SQL Editor o trecho `msg_insert`/`msg_delete` do `schema.sql`
  (ou o schema inteiro de novo, sem apagar dados). Sem isso, o aplicativo
  avisa que não apagou em vez de fingir que apagou.

## Status do corte (Em andamento / Próximo da fila / Finalizado)

- No lançamento, o gerente/dono escolhe como o corte entra; depois troca pelos
  botões no cartão do corte. Selo visível para todos aprovados no corte, no
  Quadro e no resumo. Ao finalizar um corte, o aplicativo oferece passar o
  próximo da fila para Em andamento. A Parte 2 do "Passar resto" entra como
  Próximo da fila.
- Banco que já existe: rodar uma vez no Supabase SQL Editor o trecho
  `alter table public.cuts add column if not exists status ...` do
  `schema.sql` (ou o schema inteiro de novo, sem apagar dados).
- Antes desse SQL o aplicativo continua funcionando: lançar corte não trava
  (repete sem a coluna) e tentar trocar o status avisa que falta liberar.

## Ordem dos cortes na fila

- Dono/gerente de produção usa "↑ Subir" e "↓ Descer" no cartão do corte para
  reajustar a ordem (ex.: mandaram fazer outro corte primeiro). A ordem fica
  salva no banco, igual para todos, e aparece numerada na lista, no Quadro e
  no resumo. Corte novo e Parte 2 do "Passar resto" entram no fim da fila.
  Semana travada: só o dono muda a ordem. Status, pacotes, bônus e meta não
  mudam com a troca de ordem.
- Banco que já existe: rodar uma vez no Supabase SQL Editor o trecho
  `alter table public.cuts add column if not exists ordem ...` do
  `schema.sql` (ou o schema inteiro de novo, sem apagar dados). Cortes
  antigos ganham a ordem de lançamento.
- Antes desse SQL o aplicativo continua funcionando: lançar corte não trava
  (repete sem a coluna) e tentar subir/descer avisa que falta liberar.

## Cadastro/login sem loop (correção 2026-12-30)

- Se o email já tem conta no Supabase Auth mas o perfil não foi criado
  (cadastro parcial), o aplicativo não bloqueia no "já tem conta": entra com a
  mesma senha e cria/recupera o perfil com nome e foto informados. Quem entra
  sem perfil vê "Terminar cadastro e entrar" (sem criar conta de novo).
- Dono `joaopaulomarcelino60@gmail.com` entra direto aprovado, mesmo se o
  perfil nasceu pendente. Banco que já existe: rodar uma vez no SQL Editor o
  trecho `update public.profiles set status='approved'...` do `schema.sql`
  (ou o schema inteiro de novo, sem apagar dados).
- Olhinho 👁️ mostra/oculta a senha em Entrar e Criar conta.
- Foto do cadastro: qualquer foto da galeria, qualquer formato/tamanho; o
  aplicativo comprime sozinho (HEIC que o navegador não lê entra original se
  couber no limite do banco).

## Zerar contas antigas, deixando só o dono (UMA VEZ, 2026-12-30)

Pedido do João: apagar todas as contas que tentaram antes da nova
formatação, deixando só `joaopaulomarcelino60@gmail.com`. Cortes, semanas,
pacotes e bônus NÃO são apagados; corte lançado por outra pessoa só perde
o `created_by` (fica sem autor). Rodar uma vez no Supabase SQL Editor.
NÃO está no `schema.sql` de propósito: rodar o schema de novo não pode
apagar contas novas. Se o dono não existir no Auth, o bloco para com erro
e não apaga nada (transação).

```sql
-- Conferência ANTES (opcional, rodar separado): quem existe hoje
select email, created_at from auth.users order by created_at;
select email, status, category from public.profiles order by created_at;

-- Limpeza (colar tudo e Run uma vez)
begin;
do $$
begin
  if not exists (select 1 from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com') then
    raise exception 'Conta do dono nao encontrada no Auth. Nada foi apagado.';
  end if;
end $$;

-- Cortes ficam: só desliga o autor que vai sair
update public.cuts set created_by = null
where created_by is not null
  and created_by not in (select id from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com');

-- Dados ligados às outras pessoas (também cairiam por cascade)
delete from public.suggestions where user_id not in (select id from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com');
delete from public.messages where author_id not in (select id from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com');
delete from public.private_settings where user_id not in (select id from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com');
delete from public.user_week_state where user_id not in (select id from auth.users where lower(email) = 'joaopaulomarcelino60@gmail.com');
delete from public.profiles where lower(email) <> 'joaopaulomarcelino60@gmail.com';

-- Usuários de autenticação: todos exceto o dono
delete from auth.users where lower(email) <> 'joaopaulomarcelino60@gmail.com';

-- Dono garantido aprovado
update public.profiles
  set status = 'approved', category = coalesce(category, 'gerente')
  where lower(email) = 'joaopaulomarcelino60@gmail.com';
commit;

-- Conferência DEPOIS: deve sobrar só o dono; cortes/semanas intactos
select email from auth.users;
select email, status, category from public.profiles;
select (select count(*) from public.cuts) as cortes,
       (select count(*) from public.weeks) as semanas,
       (select count(*) from public.packages) as pacotes;
```

Depois disso, quem for usar cria conta nova pelo link e o João aprova e
escolhe a categoria em Usuários.


## Leitura da notinha (sem IA externa)

Decisão do João em 2026-12-30: não precisa IA externa nem chave. O aplicativo lê a foto da notinha no próprio celular, tentando até 3 preparações da foto (contraste forte, preto e branco pelo limiar da foto, foto maior com contraste suave), corrige confusões comuns de número e preenche pacotes/tamanhos/peças para conferir. Se não identificar, completar na mão. O arquivo local `api/ia.js` não é usado pelo aplicativo.

## Completação 2026-12-30-21 (igual ao aplicativo daqui, sem IA externa)
Rodar uma vez no Supabase SQL Editor o bloco final de `schema.sql`
("Completação igual ao aplicativo daqui"): `cuts.photos_data`,
`cuts.cut_date`, `private_settings.piece_values` e tabela `app_settings`
(bônus padrão). Idempotente, não apaga contas/cortes. Sem esse SQL o
aplicativo continua lançando (foto principal e data/bônus padrão só
salvam depois do SQL).

## Teste de carga e velocidade (reel k6, 2026-12-30)

Aplicado: índices nas consultas reais (bloco final do `schema.sql`, rodar uma
vez no Supabase SQL Editor), cache de pedidos iguais no aplicativo
(realtime + polling juntos viram uma consulta; repetição em menos de 5s
reaproveita a tela) e medição de tempo: resposta acima de 1 segundo gera
aviso interno (console) e aviso na tela quando a pessoa pediu a ação.

Rodar teste (k6 instalado): primeiro 100, depois 1000, **só em cópia,
preview ou local — nunca 1000 contra produção** (plano gratuito pode
limitar/pausar e atrapalha a equipe):

    k6 run -e BASE_URL=http://localhost:8000 -e VUS=100 testes/carga-k6.js
    k6 run -e BASE_URL=https://SEU-PREVIEW -e VUS=1000 testes/carga-k6.js

O script só lê página e manifest, sem login e sem escrever. Meta: p95
abaixo de 1 segundo. Gargalo achado: consulta sem índice — corrigido pelos
índices acima; pedidos iguais repetidos — corrigido pelo cache.

## IA em todo o aplicativo (2026-12-30)

- Servidor: `api/ia.js` (função da Vercel). Lê `GEMINI_API_KEY` só do ambiente; nenhuma chave no código/chat. Modelo padrão `gemini-2.5-flash-lite`, trocável por `GEMINI_MODEL`.
- Só usuário logado e aprovado usa; limites de tamanho (até 6 fotos), 12 chamadas/minuto e 150/dia por pessoa.
- Ações: `notinha` (1 a 6 fotos, pacotes tamanhos pares 34–48, título/data), `quadro` (conferir foto), `ajuda` (produção/meta/bônus só com dados da própria pessoa; auxiliar sem bônus/ganho de costureiro) e `organizacao` (sugestão de fila/meta, nada muda sozinho).
- Aplicativo tenta a IA primeiro; sem chave, cota acabada ou falha, mostra o motivo e cai para o leitor do celular/manual.
- Ligar: João pega chave gratuita em https://aistudio.google.com/apikey, cola na Vercel em Settings → Environment Variables como `GEMINI_API_KEY` (Production, Secret), salva e faz Redeploy. Nunca mandar a chave no chat.
- Sirene: recado novo de outra pessoa com o aplicativo aberto toca sirene (WebAudio) e vibra, com Parar sirene e Silenciar por 10 minutos; para sozinha em 30s. Se o navegador bloquear som antes de toque, aparece "Toque para ouvir a sirene" e nada trava.

## Revisão BLINDAR — privacidade/LGPD e assinatura futura (2026-12-30, versão 44)

Sem consultoria jurídica. Corrigido no aplicativo: aviso de privacidade e
regras de uso legível antes do cadastro e na aba Sugestão; aceite obrigatório
no cadastro com registro de versão/data quando o SQL abaixo rodar; transparência
da Smart Jeans (foto/pergunta/resumo vão ao Google Gemini, plano gratuito pode
usar conteúdo para melhorar produtos do Google); baixar meus dados; apagar
valores privados; pedir exclusão da conta (pedido chega ao dono em Sugestões
recebidas); cadastro pendente no aparelho expira em 7 dias; email de aprovado
fora da leitura comum após o SQL (lista com email só do dono via
`owner_profiles()`); sugestão própria legível/apagável pela própria pessoa após
o SQL; `vercel.json` novo com CSP/headers de segurança; `api/ia.js` só aceita
POST JSON da própria origem, pergunta até 2.000 caracteres, headers nosniff/
no-referrer. Hoje é gratuito: texto no aplicativo diz que plano pago/créditos/
assinatura só com preço, renovação e cancelamento mostrados antes e nada
cobrado sem aceite/pagamento oficial.

SQL exato: bloco final de `schema.sql` ("Revisão BLINDAR"). Aplicativo tolera
antes (cadastro sem coluna de aceite, lista do dono pelo caminho antigo) e
depois (aceite registrado, email fechado). Publicar junto: `index.html`,
`api/ia.js` e o novo `vercel.json` na raiz do repositório.

Pendências do João antes de lançar para fora/cobrar: confirmar responsável
pelo aplicativo e canal oficial de privacidade (não inventado no texto);
definir prazo de guarda de foto/recado/sugestão e rotina de exclusão no
Supabase Auth; se cobrar, definir preço/renovação/cancelamento/reembolso,
meio de pagamento oficial, nota/imposto com contador e termos de assinatura;
avaliar plano pago do Gemini ou outra IA se não quiser conteúdo no gratuito;
confirmar idade mínima da equipe. Multa LGPD/CDC não foi calculada: risco cai
com transparência, aceite, minimização e direitos funcionando, mas lançamento
pago pede revisão de advogado/contador.

## Correções de segurança aprovadas pelo João (2026-12-30, app-version 45)

Não publicado por esta etapa. Publicar junto: `index.html`, `api/ia.js`,
`api/alerta.js`, `vercel.json` e rodar o bloco final de `schema.sql`
("Correções de segurança aprovadas") no SQL Editor do Supabase.

O que o banco passa a decidir (não a tela):

- Perfil: trigger preserva id/email/criação; não-dono não muda status nem
  categoria; consentimento só grava uma vez; grants de insert/update só nas
  colunas necessárias. Dono continua aprovando/categorizando em Usuários.
- Semana: gerente/dono cria semana válida aberta; aprovado comum só cria a
  semana atual de America/Sao_Paulo, meta 2000, nunca fechada/travada.
- Corte: `created_by` é sobrescrito para `auth.uid()` no insert e não muda
  no update; escrita só gerente/dono, semana travada só dono.
- Sugestão: `user_id` e nome vêm da conta/perfil no servidor.
- IA: limite durável em `ai_rate_events` via `consume_ai_quota` — usuário
  12/min e 150/dia, rede/IP hasheado 30/min e 300/dia, global 60/min e
  1000/dia. Tabela ilegível para usuário; eventos antigos apagam em 2 dias.
  Antes do SQL, `api/ia.js` usa freio em memória com os mesmos tetos.
  Definir na Vercel `AI_IP_HASH_SALT` com valor longo aleatório (secreto).
- Alerta de erro: `api/alerta.js` + erros 5xx da IA. Definir na Vercel
  `ERROR_ALERT_WEBHOOK_URL` e, se o destino pedir, `ERROR_ALERT_TOKEN`.
  Vai só código/mensagem limpa/versão/tela; sem email, foto, ganho ou texto.
  Sem webhook configurado, nada é enviado (pendência de escolha do destino).
- Cadastro/captcha: app aceita Cloudflare Turnstile quando houver chave
  pública no meta `turnstile-site-key` do `index.html`. Pendência que exige
  chaves do João: criar Turnstile, ligar captcha no Supabase Auth com a
  chave secreta lá (nunca no app/chat) e colar só a chave pública no meta.
  Também conferir no Supabase Auth os limites de cadastro/email/recuperação
  e SMTP próprio antes de abrir ao público; isso não dá para ligar por SQL.

Backup restaurável:

```bash
DATABASE_URL='postgresql://...' ./scripts/backup-supabase.sh backups
CONFIRMAR=RESTAURAR TARGET_DATABASE_URL='postgresql://...teste...' \
  ./scripts/restaurar-backup.sh backups/arquivo.dump
```

A URL/senha fica só na variável da sessão, nunca em arquivo/Git/chat.
Backup gera `.dump` custom (public+auth), confere com `pg_restore --list`
e grava `.sha256`. Testar restauração em projeto separado e guardar cópia
fora do computador; frequência/rotação ainda dependem de onde o João quer
guardar. Plano gratuito do Supabase não substitui esse teste.

Teste A x B: `testes/matriz-ab.mjs`, só em projeto separado com duas contas
de teste aprovadas; ele recusa o projeto de produção. Local:
`node testes/seguranca-local.test.js`.

## Versão 53 — Patrões, semana destino, editar corte, passkey e auditoria (2026-12-31)

**Não publicar antes do SQL.** Ordem certa:

1. Supabase > SQL Editor > rodar a seção final inteira de `schema.sql`, do
   marcador `-- ---------- Versão 53: Patrões, semana destino, editar corte, passkey e auditoria (2026-12-31) ----------`
   até `-- Fim da seção da versão 53.` (ou o `schema.sql` inteiro de novo;
   é idempotente e não apaga dados).
2. Supabase > **Authentication > Passkeys**: ligar **Enable Passkey
   authentication** e preencher exatamente:
   - Relying Party Display Name: `Smart Produções`
   - Relying Party ID: `smart-producoes.vercel.app`
   - Relying Party Origins: `https://smart-producoes.vercel.app`
   Passkey do Supabase é experimental/beta. O app usa
   `@supabase/supabase-js@2.105.0` com opt-in e só mostra os botões depois de
   testar contexto seguro + WebAuthn + autenticador do aparelho. Ativar uma
   vez no perfil; depois entrar com biometria/PIN. Email/senha continua como
   reserva em qualquer falha. Não mudar o Relying Party ID depois: invalida
   passkeys já ativadas. Se o Dashboard não estiver habilitado, o app mostra
   mensagem clara e o login por senha não quebra.
3. Publicar juntos `index.html` (app-version `2026-12-30-53`), `schema.sql`
   (referência) e `api/ia.js`. Ninguém precisa sair da conta.

O que entra:

- **Sininho:** arrastar o cartão para qualquer lado, seguindo o dedo; pouco
  volta, longe apaga só a própria notificação. Abrir marca lidas e o número
  some; histórico continua.
- **Semana destino:** ao lançar foto/manual, 4 botões no tema (Semana 1–4
  MÊS), virando mês/ano; padrão é a semana atual pré-selecionada. Corte de
  semana futura aparece para gerente/dono em Notinha e pode voltar para a
  semana atual sem relançar.
- **Editar corte:** gerente/dono muda nome/código, pacotes tamanho par 34–48,
  quantidade, marcar/desmarcar sem apagar, adicionar/remover pacote, salvar
  transacional. Semana travada só o dono. Meta continua só andamento/finalizado.
- **Patrões:** só João atribui em Usuários (botão dourado; gerente azul
  escuro; costureiro laranja; auxiliar verde-azulado; bloquear vermelho;
  desbloquear verde; histórico azul claro; selo do perfil na cor do cargo).
  Veem Quadro inteiro, meta (podem alterar só a meta), peças semana/mês,
  histórico/gráfico e Costureiro só leitura, sem bônus/ganho privado alheio.
  Notinha mostra popup com fundo borrado: “Você não é gerente de produção.
  Não pode editar essa parte. Muito obrigado.” Recado liberado, com botão
  rápido “O corte já está a caminho” (alerta de 2 segundos + sininho).
  Cortes em andamento/próximo da fila: sugerem pacotes inteiro, metade
  (arredonda para baixo; ex. 167 = 83 sugeridas + 84 de resto) ou quantidade
  escolhida, sem mudar a seleção real. Gerente/dono aceita (aplica e preserva
  o resto) ou recusa. Sem usuários, sem sugestões recebidas (podem enviar
  sugestão), sem editar corte/pacote/bônus no servidor (RLS/RPC).
- **Termos aceitos ✓:** só João em Usuários e a própria pessoa no perfil;
  equipe não lê consentimento pela API comum.
- **Histórico/auditoria:** só João, em Usuários, por pessoa e por data
  (hoje/7/30 dias/tudo), com antes/depois de meta, corte, pacote, bônus,
  recado, sugestão de pacotes, perfil/categoria/bloqueio/aprovação e aceite.
  Gatilhos no servidor; usuário não insere/edita/apaga; retenção de 180 dias;
  ganho privado/valor por peça não entra.

Testes no aparelho ainda necessários: passkey ativar/entrar no celular do
João e em outro navegador; arrastar sininho; lançar para semana futura e
trazer de volta; editar corte; conta Patrões de teste (Quadro/meta/histórico/
Costureiro/Notinha/recado rápido/sugestão inteiro-metade-quantidade aceita e
recusada); recado selecionado não vazando; auditoria com duas contas.


## Versão 72 — pagamento por corte, salários dos Patrões/dono e prioridade (2026-12-31)

**Não publicar antes do SQL.** Ordem certa:

1. Supabase > SQL Editor > rodar a seção final inteira de `schema.sql`, do
   marcador `-- ---------- Versão 72: pagamento por corte + salários dos Patrões/dono + histórico claro (2026-12-31) ----------`
   até `-- Fim da seção da versão 72.` É idempotente, não apaga dados e
   recupera registros reais antigos do histórico sem duplicar.
2. Publicar juntos `index.html` (app-version `2026-12-30-72`), `api/ia.js`
   e `schema.sql` como referência. Ninguém precisa sair da conta; as regras
   novas de privacidade pedem aceite uma vez.

O que entra:

- **Pagamento:** Patrões e dono veem todos os cortes da semana, selecionam
  um, dois, vários ou todos a receber, veem total da equipe selecionado, já
  pago e falta pagar, e confirmam com data/quem. Gerente organiza, corrige
  e desfaz sem ver salário/total da equipe. Equipe vê cada corte Pago ou
  A receber e o próprio recebido/falta receber. Quadro, Notinha, Gráfico/
  histórico, WhatsApp e Smart Jeans respeitam o status. Diária/semana fica
  separada: marcar corte pago não marca diária/semana como paga.
- **Salários:** só Patrões e o dono veem valor por peça/diária/semana,
  bônus, ganho por corte/semana, recebido e falta de costureiro, auxiliar e
  gerente. Só Patrões e o dono editam esses valores e o bônus. A pessoa
  afetada recebe aviso no sininho e na aba Costureiro/tesoura, no local do
  valor, com anterior, atual, quem editou e quando. Dono vê a edição no
  histórico. Outros não veem salário alheio; auxiliar continua sem bônus.
- **Dono:** João tem todas as funções de todos os cargos, incluindo
  Patrões, gerente, costureiro e auxiliar, sem liberar salário para os
  outros.
- **Prioridade dos Patrões:** recado e sugestão deles sobem com destaque
  dourado e aviso no sininho conforme o destino. Recado selecionado continua
  só para quem foi marcado; sugestão de pacotes avisa dono/gerentes;
  sugestão geral continua só do dono.
- **Histórico do dono:** lista real de pessoas, padrão Tudo, entradas em
  português claro com quem fez, antes, depois e quando, sem termos
  técnicos. Inclui pagamento e edição de salário/bônus.

Configuração da Smart Jeans conferida no código, sem expor chave:
`GEMINI_API_KEY` só na Vercel; modelos com reserva; foto da notinha vai
para `/api/ia`, e se a IA falhar o leitor do celular tenta como reserva,
sem inventar pacote. Pendências de configuração já conhecidas:
`AI_IP_HASH_SALT`, alerta de erro, captcha/Auth/email e backup restaurável
testado em projeto separado.

Testes no aparelho/contas ainda necessários: Patrões selecionar 1, 2,
vários e todos; pagar um corte e deixar outro a receber; desfazer; gerente
corrigir sem ver salário; costureiro/auxiliar verem Pago/A receber e aviso
de valor no sininho e no Costureiro; dono usar função de Patrões e gerente
na mesma conta; histórico com pessoas/filtros; recado/sugestão prioridade;
Smart Jeans perguntando pagamento/salário como Patrões, dono, gerente,
costureiro e auxiliar; notinha real com IA e com fallback.


## Versão 73 — contas explicadas nos salários (2026-12-31)

**Não publicar antes do SQL.** Rodar no Supabase só a seção final de
`schema.sql`, de `-- ---------- Versão 73: contas explicadas nos salários dos Patrões/dono (2026-12-31) ----------`
até `-- Fim da seção da versão 73.` (idempotente, não apaga dados; exige a
v72 já rodada). Depois publicar `index.html` (app-version `2026-12-30-73`)
e `schema.sql` como referência; `api/ia.js` não muda.

Em **Salários da equipe · Patrões**, cada pessoa mostra a conta, não só o
saldo: por corte, peças × valor da peça = base; peças × bônus ÷
participantes = parte do bônus; extra de quem faltou quando houver;
pré-total; Pago/A receber; semana com base + bônus + extra = total,
recebido e falta. Diária mostra valor × 6 dias; semana mostra o valor da
semana, separados dos cortes. Auxiliar continua sem bônus de costureiro.
Só Patrões e o dono veem (mesma trava no servidor).


## Versão 74 — Pix CNPJ no perfil (2026-12-31)

**Não publicar antes do SQL.** Rodar no Supabase só a seção final de
`schema.sql`, de `-- ---------- Versão 74: Pix CNPJ no perfil + copiar na folha (2026-12-31) ----------`
até `-- Fim da seção da versão 74.` (idempotente, não apaga dados; exige a
v73 já rodada). Depois publicar `index.html` (app-version `2026-12-30-74`)
e `schema.sql` como referência; `api/ia.js` não muda. Regras novas pedem
aceite uma vez: versão `2026-12-31-v74`.

Cada pessoa cadastra na aba **Conta** a própria chave Pix, sempre **CNPJ**
(valida formato e dígitos verificadores na tela e no servidor; Pix de CPF
não funciona aqui). Na folha **Salários da equipe · Patrões**, cada pessoa
mostra o Pix CNPJ (ou "ainda não colocou") e o botão **Copiar Pix** copia
só os dígitos, com aviso "Pix copiado ✓". Privacidade no servidor (RLS +
funções): só a própria pessoa, Patrões e dono leem; gerente, costureiro e
auxiliar não leem o Pix de outra pessoa. Pix não vai para a Smart Jeans,
entra no "Baixar meus dados" e sai no "Apagar meus valores privados".
Histórico do dono registra cadastro/remoção sem guardar o número.

Aviso para todos colocarem antes do pagamento: popup na entrada
(dispensável por sessão), item no sininho e aviso na Conta enquanto não
preencher, com botão **Ir para Conta**. Texto: colocar antes do dia
**4 de janeiro de 2027**; depois disso o pagamento **não será feito por
CPF**. A partir de 4 jan 2027, quem está aprovado e sem Pix CNPJ precisa
cadastrar no popup obrigatório para continuar (com Sair da conta). O dono
não fica travado (vê aviso dispensável, para administrar/recuperar) e erro
do servidor/sem SQL v74 não trava ninguém.

Ao lado do **Copiar Pix**, cada pessoa tem **Copiar valor total**: soma a
falta receber dos cortes + diária/semana separada (quando aplicável), com a
composição escrita na folha, e copia no formato de colar no banco
(ex.: `1234,56`), com aviso mostrando a conta.

## v75 — sininho alinhado e rolagem até a última (local, não publicada)

Sem SQL. Publicar `index.html` app-version `2026-12-30-75` depois das
versões anteriores. Cards de notificação com largura simétrica (sem
`100dvw`), primeiro cartão inteiro ao abrir (`scrollTop=0` + respiro no
topo) e lista rolável com respiro final real de `100dvh`, para puxar sem
limite até a última notificação encostar no topo da lista, abaixo do
cabeçalho, inteira. Swipe para apagar e tema preservados.

## v76 — botões só depois da vinheta (local, não publicada)

Sem SQL. Publicar `index.html` app-version `2026-12-30-76` depois das
versões anteriores. Durante a animação de abertura, menu flutuante,
Smart Jeans, sininho e toast ficam totalmente escondidos (antes o menu
e a Smart Jeans apareciam por cima da vinheta). Eles só são liberados
com a vinheta terminada (ou pulada no toque) **e** a entrada pronta:
login, completar cadastro, tela de espera/bloqueado ou aplicativo.
Ao liberar, entram dos lados/baixo com animação elástica magnética,
overshoot curto e stagger suave (menu, Smart Jeans, sininho; total
abaixo de 600ms). Toast chamado durante a vinheta fica guardado e
aparece depois. Movimento reduzido encurta a vinheta e tira a animação.
Sair da conta recarrega a página e a regra vale de novo.


## v77 — cargo Administrador (local, não publicada)

Rodar no Supabase só a seção final de `schema.sql`, de
`-- ---------- Versão 77: cargo visível Administrador (2026-12-31) ----------`
até `-- Fim da seção da versão 77.` (idempotente, não apaga dados; exige a
v74 já rodada). Depois publicar `index.html` app-version `2026-12-30-77`,
`api/ia.js` e `schema.sql` como referência no mesmo link.

O cargo visível do João passa a ser **Administrador** no selo, Conta, topo,
recados, folha de salários, lista de faltas, privacidade/regras, histórico,
notificações e Smart Jeans. Textos antigos vindos do servidor com "dono"
são mostrados como administrador. Permissões, email master e categorias
gravadas não mudam. A coluna gerada `profiles.administrador` só marca quem
é o administrador para a equipe ver o selo sem ler o email de outra pessoa.

## Versão 78 — conferência antes de pagar + push no celular + sininho

Publicada (SQL Success, Vercel Ready); push ficou sem configurar e a v79 resolve sem segredo no chat. Registro:

1. **Supabase SQL:** seção final `Versão 78` do `schema.sql`
   (do cabeçalho da v78 até `Fim da seção da versão 78`). Idempotente.
   Cria `push_subscriptions` (RLS: só a própria pessoa), `push_config`
   privada, `notifications.push_sent_at`, `claim_push` (dedupe),
   gatilho `notifications_push` via pg_net, consentimento v78 e folha
   dos Patrões com `cortes_detalhe` restaurado.
2. **Segredos:** substituído pela v79 — não criar variável na Vercel;
   segredo nasce no banco e VAPID é ativado pelo administrador na Conta.
3. **GitHub/Vercel:** subir `index.html`, `schema.sql`, `sw.js`,
   `api/push.js`, `package.json`, `manifest.json`, `vercel.json`
   (dependência `web-push` instala no deploy). Conferir Ready + login.
4. **Teste no aparelho:** João instala/abre, permite no pop-up, testa em
   Conta → Enviar notificação de teste; outra conta manda recado com o
   app fechado e confere barra do celular + contador no ícone; recado
   selecionado só chega a quem foi marcado; iPhone só instalado na
   tela inicial. Conferência: Patrões/administrador veem pessoas,
   valores, falta, bônus, ausência e total antes de confirmar; gerente
   confirma sem ver valores. Sininho: puxar até a última encostar
   inteira abaixo do cabeçalho, primeira inteira, swipe apagar.
5. Regras v78: aceite uma vez de novo (push/assinatura do aparelho).
   Pix CNPJ salvo some do pop-up/sininho/Conta e não volta; só volta
   se a pessoa apagar os valores privados.

## Versão 79 — meta diferenciada + push sem segredo no chat + termos uma vez

Local, ainda NÃO publicada nesta nota. Ordem de publicação:

1. **Supabase SQL:** rodar só a seção final `Versão 79` do `schema.sql`
   (do cabeçalho da v79 até `Fim da seção da versão 79`). Idempotente.
   Gera o segredo do gatilho no banco se vazio, cria colunas VAPID
   privadas em `push_config`, RPCs `push_public_config` (só pública),
   `push_setup_vapid` (só administrador), `push_criar_teste`,
   `aceitar_termos`, e meta batida só com finalizadas no servidor.
2. **Sem variável na Vercel:** não criar `VAPID_*`/`PUSH_WEBHOOK_SECRET`.
   Depois de publicar, João entra, aba Conta → **Ativar notificações
   do servidor (administrador)** uma vez (o servidor gera o par VAPID e
   grava no banco; chave privada nunca aparece na tela/chat), depois
   **Permitir notificações neste aparelho** e **Enviar notificação de
   teste**. Equipe: pop-up ao entrar só aparece depois disso.
3. **GitHub/Vercel:** subir `index.html`, `schema.sql`, `api/push.js`
   (e `sw.js`/`package.json` se ainda não estiverem na v78 publicada).
   Conferir Ready + login + versão 79.
4. **Meta:** laranja = finalizadas (parte firme); azul listrado = em
   andamento (ainda não terminou). Meta batida/confete só com
   finalizadas; aviso de 200 pelo total andamento+finalizado;
   próximo da fila fora. Exemplo 1.162 + 354, meta 2.000: faltam 838
   finalizadas (484 contando o andamento), meta ainda não batida.
5. **Termos:** quem aceitou 2026-12-30/v72/v74/v78 não vê de novo;
   só quem nunca aceitou vê uma vez. Não concordo bloqueia com aviso
   de segurança e regras de novo. Sem novo aceite na v79.
6. **Teste no aparelho:** aceitar→sair→entrar sem pop-up de termos;
   conta sem aceite negar→bloqueado; João ativa servidor+aparelho+
   teste; outra conta recado com app fechado; contador no ícone;
   barra da meta laranja/azul com legenda.

## Versão 80 — aba Funções do patrão só do João (local)

- Menu ganha **👑 Funções do patrão** visível somente na conta do João
  Administrador (não gerente/costureiro/auxiliar nem Patrões). Página
  própria centraliza pagamento/conferência, salários explicados, edição
  de valores/bônus com aviso, Pix copiar pessoa/total, prioridade,
  sugestões de pacotes, sugestões recebidas e corte a caminho.
- Na conta do João, essas funções saem das outras abas (Costureiro,
  Quadro, Recado, Sugestão) e ficam só atalhos para a aba nova.
  Patrões reais continuam nos locais atuais; permissões do servidor
  inalteradas; gerente sem salário/total/conferência.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html`
  (+ README/testes fora do site). Versão de tela 2026-12-30-80.

## Versão 81 — aba Funções do patrão também para o cargo Patrões (local)

- Correção da v80: **👑 Funções do patrão** aparece para o João
  Administrador **e** para quem ele colocar no cargo **Patrões**.
  Gerente, costureiro e auxiliar não veem a aba.
- Para João e Patrões, pagamento/conferência, salários, bônus, Pix,
  corte a caminho e sugestões de pacotes ficam só nessa aba; nas
  outras (Costureiro, Quadro, Recado) ficam atalhos, sem duplicar.
- Sugestões recebidas e Usuários continuam só do João. Permissões do
  servidor inalteradas; gerente organiza pagamento sem salário, total
  da equipe nem conferência.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html`
  (+ README/testes fora do site). Versão de tela 2026-12-30-81.

## Versão 82 — corte pago travado (local)

- Confirmar pagamento trava **só os cortes selecionados** como
  **🔒 Pago/travado**. Corte fora da seleção continua A receber e
  editável; não trava a semana inteira.
- Corte travado não edita nome, pacotes, status/fila, bônus, faltas,
  passar resto nem apaga — na tela, nas funções do servidor e por API
  direta (gatilhos no banco).
- **Desbloquear, reconfirmar e desfazer pagamento: só Patrões ou João
  Administrador**, na aba Funções do patrão. Gerente pode marcar pago
  organizando, mas não desbloqueia, não reconfirma e não desfaz.
- Desbloquear **não apaga o pagamento**: fica 🔓 Pago desbloqueado.
  Editar pacote, bônus, falta, semana ou valor por peça depois disso
  marca **⚠ Pago · conferir diferença** até Patrões/João reconfirmarem
  e travarem de novo, ou desfazerem o pagamento. Apagar corte pago
  exige desfazer o pagamento antes.
- Desbloquear, reconfirmar, desfazer e conferir diferença avisam no
  sininho sem valores e ficam no histórico do administrador.
- SQL v82 idempotente no fim do `schema.sql`, sem novo aceite de
  termos. Publicar depois: rodar só a seção v82 no Supabase e subir
  `index.html` (+ README). Versão de tela 2026-12-30-82.


## Versão 83 — abertura só com a logozinha (local)

- Splash no método Pinterest: somente a logo SP aprovada no centro,
  sobre fundo jeans limpo. A logo surge, assenta e expande revelando
  login/app; toque pula e movimento reduzido encurta a vinheta.
- Na abertura não aparece o nome Smart Produções, nem quadro de giz,
  coração ou linha. Login, menu e identidade do aplicativo continuam
  com o nome normalmente.
- Botões flutuantes continuam escondidos durante a abertura e só
  entram depois dela e da tela de entrada pronta.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html`
  (+ README/testes fora do site). Versão de tela 2026-12-30-83.


## Versão 84 — abertura Pinterest para cima (local)

- Correção da abertura: somente a logo SP no centro, sem o nome
  Smart Produções. A logo sobe junto com a cortina inteira
  (`translateY(-100%)`), revelando login/app de baixo para cima,
  em vez de apenas expandir no centro.
- Duração total aproximada de 1,4 segundo; toque pula a espera e
  acelera a subida. Movimento reduzido mantém vinheta curta, sem
  deslocamento. Botões flutuantes só entram depois da revelação.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html`
  (+ README/testes fora do site). Versão de tela 2026-12-30-85.

- v85 (local): 12 regras de animação — entra freando, sai acelerando e mais curto pelo mesmo lado, cascata em listas/menu, recuo no toque, onda laranja, spinner só após 300ms; splash então logo para cima. Sem SQL/termos.

## Versão 86 — abertura 6: zoom atravessa a logo (local)

- Abertura somente com a logo SP no centro, sem o nome Smart
  Produções. O zoom avança atravessando a logo: ela cresce até
  passar da tela, a máscara circular abre no centro e login/app
  aparece por dentro, assentando de 1.08 para 1.
- Duração total aproximada de 1,4 segundo; toque pula a espera e
  acelera o zoom. Movimento reduzido mantém vinheta curta, sem
  zoom. Botões flutuantes só entram depois da revelação e as
  12 regras de animação da v85 continuam no restante do app.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html`
  (+ README/testes fora do site). Versão de tela 2026-12-30-87.

## v87 — salários Patrões + botão Voltar
- Corrige `patroes_payroll`: a v78 omitiu `title/status/created_at` da CTE `cortes_semana`, mas o detalhe continuou usando essas colunas; SQL criava a função e o erro só surgia ao executar. Rodar só a seção v87 do `schema.sql` antes de publicar `index.html`.
- Erro da folha agora é específico (cargo, função ausente, coluna incompatível, conexão ou código), com tentar de novo; totais não fingem R$ 0,00 e confirmar pagamento fica bloqueado até carregar.
- Botão **Voltar** visível usa pilha interna de abas/modais/subtelas, sincronizada com botão do aparelho/Esc, sem abrir menu e sem desfazer dados. Login/splash fora da pilha.

## v88 — Patrões na Notinha + destinatários da sugestão (local)
- Patrões veem todos os cortes lançados da semana atual e da seguinte, em qualquer status, com semana/status/posição na fila, e podem sugerir pacotes neles. Corte pago/travado continua visível, mas precisa desbloquear antes de sugerir mudança.
- Notinha liberada para Patrões lançarem e editarem como gerente na semana atual/seguinte: destino atual/seguinte, status/fila, pacotes, passar resto, corte pronto, editar e remover. Semana travada continua só do João Administrador; corte pago travado continua protegido. Trava/fechamento de semana, usuários, sugestões recebidas e salários não foram ampliados.
- Ao enviar sugestão de pacotes, Patrões escolhem um gerente, vários ou todos. Só os escolhidos veem, decidem e recebem notificação no sininho; João Administrador recebe cópia e também pode decidir. Sugestões antigas sem destinatário continuam para todos os gerentes.
- Rodar só a seção v88 do `schema.sql` no Supabase antes de publicar `index.html` (+ README). Sem novo aceite de termos. Versão de tela 2026-12-30-88.

## v89 — cards de pagamento dos Patrões (local)
- Corte pago/travado fica com a caixinha **marcada como já pago**, desabilitada para não pagar de novo, e soma no card **Já pago** pelo total da equipe (valores de cada pessoa na folha dos Patrões).
- **Falta pagar** soma só cortes não pagos **em andamento ou finalizados** da semana (ex.: 2146 em andamento). Próximo da fila entra quando estiver em andamento ou finalizado.
- **Selecionado agora** só soma corte em andamento/finalizado selecionado para pagar; sem seleção fica R$ 0,00 e corte pago nunca entra nele.
- Se a folha de salários não carregar ou faltar total de um corte, Já pago/Falta pagar mostram **indisponível**, não R$ 0,00 fingido; confirmar pagamento fica bloqueado até carregar. Desbloquear mantém pago/marcado; desfazer volta para Falta pagar e desmarca; reconfirmar mantém pago/travado.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html` (+ README). Versão de tela 2026-12-30-89.

## v90 — salários de todos os cargos + ficha da pessoa (local)
- Dentro de **Funções do patrão** há o botão/subaba **👥 Funcionários**. Ao abrir, Patrões e o João Administrador veem todos os funcionários aprovados dos três cargos: **costureiros, gerentes de produção e auxiliares**, agrupados por cargo com filtro **Todos/Costureiros/Gerentes de produção/Auxiliares**.
- Resumo geral e de cada cargo: quantidade, total a pagar, recebido dos cortes, falta dos cortes e diária/semana. Cada linha mostra total a pagar, recebido, falta, diária/semana e Pix CNPJ ou aviso de que ainda não colocou.
- Tocar numa pessoa abre a **ficha completa** com salário/contas explicadas, ganho, recebido, falta, diária/semana, Pix CNPJ junto, **Copiar Pix** e **Copiar valor total**, além de editar valores. **← Voltar para Funcionários** retorna à lista agrupada; em Funcionários, **← Voltar para Funções do patrão** retorna à tela principal.
- Auxiliar continua sem bônus de costureiro; se a diária/semana estiver cadastrada, ela entra no total a pagar mesmo se o tipo salvo vier por peça (semana cadastrada ou diária × 6).
- Privacidade preservada: folha continua vindo de `patroes_payroll`, que o servidor só entrega para Patrões/administrador; gerente comum, costureiro e auxiliar não veem salário/Pix de outra pessoa.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html` (+ README). Versão de tela 2026-12-30-91.


## v91 — todas as contas em Funcionários + editar salário (local)
- Navegação exata: **Funções do patrão** continua página normal e o botão **👥 Funcionários** fica **embaixo, no fim dela**. Clicar abre **outra tela só de funcionários/perfis** (não rola a mesma página); tocar num aprovado abre a **ficha em outra tela**. **Voltar** faz ficha → Funcionários → Funções do patrão, também pelo botão do aparelho/Esc.
- Todas as contas criadas aparecem para Patrões e João Administrador. Aprovados (costureiro/gerente/auxiliar) mostram salário/ficha/Pix; **aguardando aprovação, bloqueado ou recusado** aparece identificado, **sem salário, sem Pix e sem edição** até aprovar. Conta de Patrões aparece identificada, sem virar salário de funcionário. A lista de contas do servidor não devolve email, salário nem Pix.
- Patrões/João podem **aumentar ou baixar** valor por peça, diária e semana para **qualquer valor válido a partir de R$ 0,00** (sem o teto antigo de R$ 100/peça; R$ 0,00 salvo é respeitado, só conta sem registro usa R$ 0,40). Salvar sem mudança não avisa ninguém.
- Mudança de salário avisa a pessoa no **sininho** e no valor na aba Costureiro, com **anterior, atual, quem editou e quando**.
- Rodar só a seção v91 do `schema.sql` no Supabase antes de publicar `index.html` (+ README). Sem novo aceite de termos. Versão de tela 2026-12-30-91.

## v92 — remover notificação externa (local)
- João removeu a função de notificação que não funcionou: sem aviso na barra do celular, sem pop-up de permissão ao entrar, sem ativar/testar no servidor, sem assinatura do aparelho e sem contador no ícone.
- Na aba Conta, o card **🔔 Notificações no celular**, que ficava acima de **Privacidade e seus dados**, foi removido.
- **Sininho interno preservado**, com histórico/contador dentro do aplicativo; recado continua com **plim** quando o aplicativo está aberto.
- Tela não chama `/api/push`; a rota ficou inerte (410) para chamadas antigas e `web-push` saiu das dependências. Service worker antigo é desregistrado e contador antigo do ícone é apagado ao abrir.
- Privacidade atualizada sem novo aceite de termos: avisos só no sininho dentro do aplicativo.
- Rodar só a seção v92 do `schema.sql` (ou `sql-v92.sql`) no Supabase antes de publicar: remove gatilho/tabelas/RPCs de push e `notifications.push_sent_at`, **sem apagar `public.notifications`**.
- Publicar depois `index.html`, `schema.sql`, `api/push.js`, `sw.js`, `package.json` (+ README), sem testes. Versão de tela 2026-12-30-92.


## v93 — popup Pix CNPJ no máximo 1 vez a cada 24 horas (local)
- Causa corrigida: a trava antiga era só memória da página (`_avisoPixSessaoMostrado`); sair/fechar e entrar de novo zerava a trava e o popup voltava, mesmo com `carregarTudo()` chamado por realtime/polling.
- **Patrões e João Administrador nunca veem popup de Pix CNPJ**, antes ou depois do prazo.
- Para os demais aprovados sem Pix, antes de 4 de janeiro de 2027 o popup aparece **no máximo 1 vez a cada 24 horas por conta neste aparelho**: o horário fica guardado no aparelho separado por conta, então entrar/sair/reabrir não repete. Outra conta no mesmo aparelho tem lembrete próprio; outro aparelho tem o dele.
- Botão **Lembrar daqui 24 horas** fecha o popup e só volta depois de 24 horas. Fechar no X/fora/Esc ou ir para a Conta também conta como aviso mostrado e não repete antes de 24 horas.
- A partir de **4 de janeiro de 2027**, para aprovado comum sem Pix continua obrigatório cadastrar para continuar, sem botão de lembrar.
- **Pix CNPJ válido salvo nunca gera popup, item no sininho/badge nem aviso na Conta**; salvar limpa o lembrete. Se apagar os valores privados, o aviso não volta na hora e respeita as 24 horas.
- Erro ao ler o Pix no servidor não é tratado como Pix faltando: não mostra popup repetido nem trava ninguém; quando a leitura voltar, vale a regra das 24 horas.
- Sem SQL novo e sem novo aceite de termos. Publicar só `index.html` (+ README e `package.json` se forem juntos), sem testes. Versão de tela 2026-12-30-93.


## v94 — Patrões/João sem Pix CNPJ no perfil (local)
- **Patrões e João Administrador não precisam colocar Pix CNPJ no próprio perfil**: o card **Meu Pix (CNPJ)** não aparece na Conta deles, e também não há popup, item/badge no sininho nem aviso na Conta. O aplicativo nem busca o Pix próprio dessas contas ao carregar/baixar dados.
- Patrões e o administrador **só veem e copiam o Pix CNPJ dos funcionários** em Funções do patrão/Funcionários/ficha. Na lista de contas, Patrões aparecem identificados sem Pix próprio; na ficha/lista, o administrador aparece como “não precisa colocar no perfil”, sem aviso de Pix faltando nem botão de copiar o próprio Pix.
- Quem precisa cadastrar continua sendo funcionário aprovado: **costureiro, gerente de produção ou auxiliar**. Para eles valem o popup no máximo 1 vez a cada 24 horas antes do prazo, o botão **Lembrar daqui 24 horas** e o cadastro obrigatório a partir de 4 de janeiro de 2027.
- **Funcionário salvou Pix válido: popup, sininho/badge e aviso da Conta param na hora** e não voltam nos próximos acessos; só voltam se apagar/invalidar. Erro de leitura continua sem virar aviso nem travar ninguém.
- Privacidade esclarecida sem novo aceite de termos. Sem SQL novo: o servidor já não exigia Pix de Patrões/administrador; a exigência da tela agora é só por cargo de funcionário aprovado.
- Publicar depois só `index.html` (+ README e `package.json` se forem juntos), sem testes. Versão de tela 2026-12-30-94.


## v95 — Funcionários logo abaixo do título (local)
- João não achou a subaba porque ela ficava no fim de **Funções do patrão**. Agora o card/botão **👥 Funcionários** fica **logo abaixo do título**, visível sem rolar, com **Abrir Funcionários ›** antes do resumo.
- Removido o duplicado do fim da página: só há uma subaba/botão Funcionários, no topo.
- Preservado: clicar abre **outra tela** só de funcionários/perfis; tocar num aprovado abre a **ficha em outra tela**; **Voltar** continua ficha → Funcionários → Funções do patrão.
- Sem SQL novo e sem novo aceite de termos. Publicar depois só `index.html` (+ README e `package.json` se forem juntos), sem testes. Versão de tela 2026-12-30-95.


## v96 — Subaba Funcionários dentro do menu (local)
- Referência da foto Nuvio (Vendas expande Pedidos/Clientes/Relatórios): no menu, **Funções do patrão** tem setinha que expande a subaba **👥 Funcionários** recuada dentro do menu, com linha vertical ligando ao item pai.
- Tocar em **Funções do patrão** abre a página do patrão e deixa a subaba expandida; tocar na setinha só expande/recolhe sem navegar; tocar em **Funcionários** fecha o menu e abre a tela de funcionários.
- Removido o card/botão Funcionários do topo da página (v95), sem duplicado. Preservado: tela separada de funcionários/perfis, ficha em outra tela, **Voltar** ficha → Funcionários → Funções do patrão, salários/Pix/edição e privacidade.
- Só João Administrador e cargo Patrões veem o grupo/subaba; gerente, costureiro e auxiliar não veem.
- Sem SQL novo e sem novo aceite de termos. Publicar depois só `index.html` (+ README e `package.json` se forem juntos), sem testes. Versão de tela 2026-12-30-96.


## v97 — Cards de resumo de Funcionários funcionam (local)
- Causa: os cards **Contas/Aprovados/Aguardando/Bloqueados/Total a pagar/Recebido/Falta dos cortes** eram só texto (`div`), sem toque — parecia congelado. Os filtros de cargo já funcionavam.
- Agora cada card é **botão de verdade**: **Contas** mostra todas as contas; **Aprovados** só aprovados com salário; **Aguardando** só aguardando aprovação; **Bloqueados** só bloqueados (sem salário/Pix/edição, como antes); **Total a pagar/Recebido/Falta dos cortes** mostram os aprovados **ordenados do maior para o menor** naquele valor, respeitando o filtro de cargo. Tocar rola até a lista e o card tocado fica marcado.
- Toque no celular garantido: área de toque grande, `touch-action:manipulation`, e menu/fundo fechados nunca ficam por cima bloqueando (`pointer-events:none`); abrir Funcionários fecha menu/fundo.
- Preservado: subaba **Funcionários** dentro do menu, ficha em outra tela, **Voltar** ficha → Funcionários → Funções do patrão, salários/Pix/edição e privacidade (só Patrões/João).
- Sem SQL novo e sem novo aceite de termos. Publicar depois só `index.html` (+ README e `package.json` se forem juntos), sem testes. Versão de tela 2026-12-30-97.


## v98 — Performance, reel dos 31 pontos (local, não publicada)
- **Aplicado agora:** debounce de 120ms na busca de Cortes/Usuários; imagens com `loading="lazy"` + `decoding="async"` (logo da abertura/login com prioridade); logo SP em WebP menor (`logo-sp-v98.webp`, 384px, ~71KB contra ~160KB); `preconnect` para Supabase/CDN; dedupe de chamadas simultâneas de notificações; cache de perfil (nome/foto/cargo) por 60s sem reconsultar foto de quem não tem; limites generosos nas consultas que cresciam sem teto (pacotes 20.000 mais novos, cortes/bônus/pagamentos/faltas 3.000, semanas 160 ≈ 40 meses, sugestões 100, usuários 500) mantendo a semana atual completa e pacotes exibidos por tamanho; timeout de 90s no cliente da Smart Jeans e 8s nas chamadas de autenticação/perfil do servidor (modelo Gemini já tinha 45s); cache do navegador na Vercel (imagens com versão no nome por 1 ano `immutable`, página/service worker revalidando sempre para a atualização chegar); listas longas de histórico/auditoria com `content-visibility` (fora da tela não desenha); índices novos no banco em `sql-v98.sql` (arquivo separado, idempotente, só índices).
- **Já tinha:** skeleton de troca de aba e spinner após 300ms; foto da notinha fora da lista (só ao tocar Ver foto) e foto de perfil sob demanda; consultas em paralelo (`Promise.all`) e só colunas necessárias; render só da aba ativa; realtime agrupado em 350ms + polling de reserva de 60s sem duplicar carga em andamento; aviso quando atualizar passa de 1s; fonte do sistema (sem baixar fonte); logo já era WebP; Tesseract e Turnstile só carregam quando usados; limites em notificações (50), recados (20), avisos de salário (20), sugestões de pacotes (50) e auditoria (300); índices principais já existiam; compressão Brotli/Gzip e CDN são da Vercel (automático); servidor perto do banco (Supabase sa-east-1 São Paulo); foto comprimida no celular antes de enviar.
- **Não aplicável / não fingir:** Redis, balanceamento, pool de conexões próprio, SSR/build, dividir o JS em módulos, virtualização completa de listas, fila de tarefas, streaming da Smart Jeans (resposta é JSON estruturado com troca de modelo em falha; streaming quebraria esse contrato), OpenTelemetry/monitoramento de usuários reais e teste em celular/rede lenta — dependem de plataforma/configuração ou do aparelho do João; não foram inventados. Otimista já existe onde é seguro (ex.: marcar pacote); pagamento/salário continuam esperando o servidor confirmar.
- Sem novo aceite de termos. Publicar depois: `index.html`, `api/ia.js`, `vercel.json`, `logo-sp-v98.webp` (+ README e `package.json`), sem testes; rodar `sql-v98.sql` no Supabase para os índices (sem rodar, o app funciona igual, só sem o ganho no banco). Versão de tela 2026-12-30-98.
- Teste no aparelho pendente: abertura/logo, busca de corte/usuário digitando rápido, sininho, Smart Jeans respondendo, histórico/auditoria rolando, segunda abertura mais rápida pelo cache.


## v99 — Semana de produção segunda–sábado, histórico editável e virada (local, não publicada)
- **Semana de produção:** segunda a sábado, ancorada na segunda-feira; mês/ano são os da segunda. Sábado no mês seguinte mostra os dois meses no rótulo (**Semana 4 DEZ/JAN**). Domingo já abre a semana seguinte. Sex 01/01/2027 e sáb 02/01/2027 ainda são **2026/12/4**; seg 04/01/2027 é **Semana 1 JAN**. Segunda nos dias 29–31 gera **semana 5**. Tela e SQL (`semana_atual`, `proxima_semana_info`, notificações de meta/fechamento) usam America/Sao_Paulo.
- **Histórico dinâmico:** mostra as semanas que existem (1 a 5, com DEZ/JAN), sem ficar preso em 1–4. **Ver cortes** abre semanas passadas carregadas (160 semanas): ver foto da notinha/corte pronto e, para João/gerente/Patrões em semana destravada, editar nome/pacotes, mudar status, apagar e trazer para a semana atual. Costureiro/auxiliar só veem. Semana travada só João edita; corte pago travado só Patrões/João desbloqueiam antes. No banco, Patrões lançam só na atual/seguinte, mas editam/apagam/movem no passado destravado sem passar da semana seguinte.
- **Virada de semana:** no encerramento e na primeira entrada da semana nova, corte **Em andamento** ou **Próximo da fila** sem decisão abre popup com a lista: **Sim, jogar** move o mesmo corte para a próxima semana (pacotes, bônus, faltas, foto e pagamento vão junto, sem duplicar); **Não, fica** deixa na semana anterior, grava a decisão no banco (`cut_carryover_decisions`) e não pergunta de novo. Pelo Histórico (**Ver cortes → Trazer para a semana atual**) dá para mudar de ideia. Pago travado não move; semana travada só João decide; gerente/João/Patrões decidem.
- **Migração segura (`sql-v99.sql`, idempotente com marcador):** cortes criados em 01–02/01/2027 (SP) que estão em 2027/1/1 vão para 2026/12/4. Corte criado antes de 01/01 em 2027/1/1 era lançamento futuro intencional e não move. Rodar o SQL inteiro no Supabase antes de publicar; sem ele, popup/decisão e edição de Patrões no passado não funcionam no banco.
- Sem novo aceite de termos. Publicar depois: `index.html` (+ README e `package.json`), sem testes; rodar `sql-v99.sql`. Versão de tela 2026-12-30-99.1.
- Teste no aparelho pendente: topo mostrando Semana 4 DEZ/JAN em 01–02/01, histórico abrindo semana passada e editando, popup da virada Sim/Não sem repetir, trazer pelo Histórico depois do Não.

## v100 — Pagamento individual por funcionário (local, não publicada)
- **Funcionários:** cards **Aguardando/Bloqueados** saíram daqui e foram para **Usuários**, só para João Administrador, clicáveis filtrando contas aguardando/bloqueadas (com Todas as contas para voltar). Não-João continua vendo só a mensagem de não-administrador borrada.
- **Paga cada funcionário separado (pessoa x corte):** cada funcionário, incluindo João Administrador, mostra devendo/faltando, cortes pagos, cortes faltando e caixinha **Pago na semana**. Marcar abre conferência individual e seleciona só os cortes pagáveis (em andamento/finalizados) ainda não pagos daquela pessoa na semana de produção segunda–sábado (DEZ/JAN). Marcar um não marca os outros; parcial aparece como parcial. Pagamento grava no servidor (`cut_person_payments`), recebido/falta da pessoa atualizam, sininho avisa a pessoa e o histórico do administrador registra.
- **Corte novo / fila:** corte novo em andamento/finalizado reabre a falta de quem ainda não recebeu aquele corte. Próximo da fila aparece como ainda não pagável e só entra na falta quando andar/concluir.
- **Equipe sem duplicar:** confirmar pela equipe paga quem falta (quem já recebeu individual mantém data/quem pagou); desfazer pela equipe limpa todos. Corte só aparece pago para a equipe quando todos os elegíveis por peça receberam; antes é **pago parcial**. Qualquer pagamento trava edição de corte/valor até Patrões/João desbloquearem; editar depois marca conferir diferença. Desfazer individual/diária só Patrões/João, sempre com confirmação.
- **Diária/semana:** auxiliar (e quem recebe por diária/semana) tem caixinha própria separada (`week_person_payments`), sem marcar cortes.
- **Privacidade:** gerente não vê salário nem pagamento individual dos outros (RLS só entrega o próprio; folha continua só Patrões/João). Funcionário vê o próprio recebido/falta/cortes pagos. Patrões/João veem e editam.
- **Pix do administrador:** João também é gerente/costureiro funcionário e cadastra o próprio Pix CNPJ em Conta, com popup no máximo 1 vez a cada 24 horas até salvar (salvou, para na hora). Patrões veem/copiam o Pix dele em Funcionários/ficha como os outros. Patrões continuam sem Pix próprio, sem popup e sem card.
- **SQL:** rodar `sql-v100.sql` inteiro no Supabase antes de publicar (idempotente, RLS/RPCs, migração dos pagamentos de equipe para individuais sem duplicar). Sem ele, a tela cai para o pagamento de equipe antigo e as caixinhas individuais avisam que falta o SQL. Sem novo aceite de termos. Versão de tela 2026-12-30-100.
- **Teste no aparelho pendente:** caixinha de cada funcionário (incluindo João), conferência individual, parcial, desfazer com confirmação, diária separada, cards em Usuários filtrando, Pix do João em Conta/popup 24h e Patrões copiando.


## v101 — Smart Jeans reconhece funcionário, foto no chat e notinha do aplicativo (local, não publicada)
- **Contexto autoritativo no servidor:** a tela manda só pergunta, fotos do chat e conversa recente. Nome/cargo, semana segunda–sábado (DEZ/JAN), cortes atual/próxima/histórico, pacotes, meta, próprio ganho e pagamento individual v100 são buscados em `api/ia.js` no Supabase com o token da própria pessoa; a RLS decide e contexto forjado da tela é ignorado.
- **Matriz:** João Administrador pergunta tudo, incluindo folha e auditoria; Patrões veem produção, salários, devendo/faltando e pagamento individual da equipe, sem auditoria; gerente e costureiro só o próprio ganho/pagamento; auxiliar vê produção/peças/meta e a própria diária/semana, nunca bônus nem salário de costureiro (o servidor nem busca `cut_bonus` para auxiliar).
- **Foto no chat para todo aprovado:** botão 📷, 1–3 fotos com prévia/remover e legenda opcional. Analisa máquina de confecção, notinha, tecido/corte e defeito, com segurança e sem inventar número. Foto do chat vai ao Google Gemini na hora e **não fica guardada** no aplicativo; guardar só pelo fluxo da Notinha. Privacidade atualizada, sem novo aceite de termos.
- **Notinha do corte no chat:** “manda/mostra a notinha do corte…”, pelo nome/número, em andamento, próximo da fila, finalizado, semana atual, próxima ou passada. Busca atual/próxima/histórico carregado; ambíguo mostra botões para tocar; único mostra a(s) foto(s) puxada(s) do próprio Smart Produções na bolha, com título/semana/status/peças, **Ampliar**, **Compartilhar** e **Analisar essa notinha**. Sem foto guardada, avisa. Auxiliar incluído; sem URL pública/assinada.
- **Pix nunca vai ao Gemini:** contexto só leva `pix_cadastrado` sim/não; pergunta direta de Pix responde sem IA, orientando Conta ou Funcionários/ficha para ver/copiar. João também funcionário: Patrões copiam o Pix dele em Funcionários/ficha. Pix/CNPJ digitado na pergunta/conversa é redigido antes do Gemini.
- **Sem SQL novo** e sem novo aceite de termos. Publicar depois `index.html`, `api/ia.js` (+ README e `package.json`), sem testes/schema/SQL. Versão de tela 2026-12-30-101.
- **Teste no aparelho pendente:** cada cargo perguntando salário/Pix/bônus de outro; foto de máquina/notinha/tecido/defeito em cada cargo; pedir notinha única, ambígua, sem foto, semana passada e como auxiliar; ampliar/compartilhar; João auditoria/folha e Patrões folha sem auditoria.


## v102 — Menu elástico, câmera/galeria e lançar notinha pela Smart Jeans (local, não publicada)
- **Menu fora do caminho:** abrir a Smart Jeans fecha o menu e o botão de três risquinhos sai elástico para a esquerda, junto do botão Smart Jeans para a direita; fechar o chat traz os dois de volta com elástico. Campo de digitar, câmera, galeria e enviar ficam livres, sem botão flutuante por cima. Movimento reduzido desliga a animação.
- **Câmera e galeria separadas no chat:** 📷 tira foto (`capture="environment"`) e 🖼️ escolhe até 3 da galeria, com prévia/remover e legenda opcional, para todo aprovado analisar máquina, notinha, tecido ou defeito.
- **Lançar pela IA:** João Administrador, gerente de produção e Patrões podem escrever na legenda “lança essa notinha” (ou equivalente) e recebem direto o **cartão único de confirmação**; sem legenda de lançamento, foto que parece notinha oferece **Lançar essa notinha** ou **Só analisar**. Cartão novo substitui/desativa o anterior.
- **Cartão editável antes de lançar:** nome, data, semana (Patrões atual/seguinte; gerente/João atual até +3), status, pacotes com tamanho par 34–48, peças, vai-fazer, tirar/adicionar pacote, total selecionado e bônus por peça (padrão atual, pessoas do padrão). Nada entra sem tocar **Lançar corte**; cancelar não guarda foto.
- **Servidor transacional/idempotente (`sql-v102.sql`):** RPC `launch_cut_from_ai` cria semana se faltar e grava corte + pacotes + bônus + foto guardada juntos ou nada; `ai_launch_key` única faz repetir a confirmação devolver o mesmo corte. Hash SHA-256 da foto avisa duplicidade com nome/semana do corte já lançado e botões **Ver corte já lançado** / **Lançar mesmo assim**. Semana travada só João; Patrões só atual/seguinte.
- **Depois de lançar:** cartão mostra sucesso com **Ver corte** (abre Notinha e foto) e **Desfazer lançamento** (RPC `undo_ai_cut_launch`, mesma chave, sem pagamento; semana travada só João).
- **Privacidade:** costureiro e auxiliar só analisam foto no chat, não lançam; auxiliar não vê bônus no cartão nem na análise. Foto do chat só fica guardada se o lançamento for confirmado; aí fica no corte para a equipe aprovada, atrás de Ver foto e no chat. Pix continua fora da IA. Privacidade atualizada sem novo aceite de termos.
- **SQL:** rodar `sql-v102.sql` inteiro no Supabase antes de publicar; sem ele, o cartão avisa e nada lança pela IA (sem lançamento parcial). Publicar depois `index.html`, `api/ia.js` (+ README e `package.json`), sem testes/schema/SQL no GitHub. Versão de tela 2026-12-30-102.
- **Teste no aparelho pendente:** menu saindo/voltando sem tampar campo; câmera e galeria separadas; legenda “lança essa notinha”; oferta lançar/só analisar; editar cartão; duplicidade; desfazer/ver; costureiro/auxiliar sem lançar e auxiliar sem bônus; semana travada e Patrões atual/seguinte.


## v103 — Patrões sugerem corte em Próximo da fila, com posição e selo
- **Pedido de João (2027-01-02):** Patrões podem lançar/adicionar notinha normalmente, como sugestão — “eu sugiro que vocês façam esse corte aqui”. Não colocam em **Em andamento** nem **Finalizado/concluído**, para não confundir/bagunçar; quem organiza a vez é o **gerente de produção** (ou João Administrador).
- **Notinha dos Patrões:** título/botões viram linguagem de sugestão (**Sugerir este corte**, foto/galeria/mão). Status mostra só **Próximo da fila**, com explicação. Semana atual/seguinte preservada. João/gerente mantêm lançamento e escolha de status atuais.
- **Posição na fila:** Patrões escolhem a posição dentro de **Próximo da fila** da semana escolhida, na Notinha e no cartão da Smart Jeans, vendo a fila atual (1ª antes de…, posição do meio depois/antes de…, última depois de…). Padrão seguro: última posição. Fila vazia: primeira/única. Não escolhe posição de andamento/finalizado nem muda status de outro corte; gerente/João reorganiza depois.
- **Selo de origem:** corte de Patrões mostra **💡 Sugerido pelo patrão · nome** no Quadro Agora/Próximo, lista da Notinha, semanas futuras, histórico/Ver cortes, pop-up/cartão de corte novo, resumo/WhatsApp e Smart Jeans. Origem é gravada no servidor no lançamento (`suggested_by_patroes`, nome e posição escolhida), continua depois que gerente/João mover para andamento/finalizado e não é marcada em corte antigo nem de gerente/João.
- **Smart Jeans:** Patrões veem **Sugerir esse corte** e cartão **Confirmar sugestão** só com Próximo da fila + posição; confirmar grava foto/corte/pacotes/bônus pela RPC transacional. Costureiro/auxiliar continuam só analisando; auxiliar sem bônus. Contexto do servidor reconhece a origem sem Pix/salário.
- **Trava de servidor (`sql-v103.sql`, Fiscal):** trigger em `cuts` força insert de Patrões para `proximo`, grava origem/nome, limpa foto de pronto e aplica a posição só entre cortes da fila sob trava por semana (ordem fracionária, sem renumerar andamento/finalizado/pago travado e sem duplicar ordem em lançamentos simultâneos). Update de Patrões não transiciona para andamento/finalizado, não mexe em foto de corte pronto e ninguém autenticado altera/remove a origem. Editar nome/pacotes/semana permitida e voltar para Próximo da fila continua permitido, sem resetar corte já andamento/finalizado. RPC `launch_cut_from_ai` ganha `p_queue_position`, força `proximo` para Patrões e devolve status/origem/posição. Passar resto/Parte 2 de Patrões entra como sugestão na última posição da fila.
- **Aviso:** sininho/pop-up existente avisa equipe/gerente/João como **Sugestão do patrão**, sem push de celular e sem duplicar para quem sugeriu. Próximo da fila continua fora da meta e não pagável até gerente/João andar/concluir. Pagamento travado, semana travada, carryover, pagamento individual, Pix, termos uma vez só e demais permissões dos Patrões preservados.
- **SQL/publicação:** rodar `sql-v103.sql` inteiro no Supabase e confirmar **Success** antes de publicar; depois publicar `index.html`, `api/ia.js` (+ README e `package.json`), sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link. Sem novo aceite de termos. Versão de tela 2026-12-30-103.
- **Teste no aparelho/conta real pendente:** Patrões sugerir na Notinha escolhendo posição no meio da fila; Patrões sugerir pela Smart Jeans escolhendo posição; selo no Quadro/Notinha/futura/histórico/pop-up/Smart Jeans; Patrões sem andamento/finalizado/Corte pronto; gerente mover a sugestão para Em andamento; João/gerente lançando com escolha de status normal.

## v104 — Foto do corte concluído obrigatória, sem IA; Patrões conferem
- **Pedidos de João (2027-01-02):** tirar a inteligência artificial da foto de corte concluído (“só tirar a inteligência”), porque a IA não sabe se o corte está pronto — a equipe tem vários jeitos de deixar o corte concluído. Foto do concluído vira **item obrigatório**: “para poder apertar concluído, a gente tem que tirar uma foto”. Ao concluir, Patrões são notificados com **foto e pacotes detalhados**. Ideia aprovada por João: botão **Recebi e conferi** para Patrões.
- **Sem IA no Corte pronto:** o modal não mostra “parece feito/faltar”, sinais nem erro de IA, e a foto **não vai ao Gemini** nesse fluxo. O modo servidor `corte_pronto` foi removido de `api/ia.js`; Smart Jeans continua no chat, leitura de notinha e foto de máquina/tecido/defeito. Privacidade/regras atualizadas, sem novo aceite de termos. Fotos e resumos históricos preservados.
- **Foto obrigatória sem desvio:** João/gerente conclui só pelo **📷 Corte pronto** — câmera, prévia, tirar outra, Ainda não, Faltou costureiro e **Confirmar corte concluído**; sem foto, não conclui. Tocar **Finalizado** na lista/histórico abre a câmera. Lançar já Finalizado pela Notinha ou Smart Jeans é bloqueado com explicação (foto da notinha não conta). Servidor reforça (`sql-v104.sql`): transição nova para Finalizado exige foto nova desta conclusão, diferente da histórica e da notinha; Patrões continuam bloqueados; corte finalizado antes da v104 continua válido/editável sem foto retroativa; reabrir preserva a foto histórica e concluir de novo pede foto nova. Falha ao salvar a foto não conclui nem avisa.
- **Aviso aos Patrões:** conclusão salva avisa no **sininho interno** todos os aprovados, incluindo Patrões (quem concluiu sem duplicado; João com cópia geral), e pop-up se o app estiver aberto — **sem push na barra do celular**. O aviso traz quem confirmou, pacotes selecionados por tamanho, total selecionado e total da notinha quando diferente, e abre detalhe completo: foto ampliável, nome/código, semana, data/hora, quem confirmou, pacotes selecionados e resto detalhados, status Finalizado, corte agora em Em andamento e selo **Sugerido pelo patrão** quando houver. Sem salário, Pix ou ganho individual; foto atrás de login/RLS. Próximo da fila continua promovendo para Em andamento.
- **Recebi e conferi:** no detalhe do corte concluído com foto, cada patrão toca uma vez; o servidor grava quem e data/hora de forma idempotente por patrão/corte (toque repetido não duplica). O patrão vê **Você conferiu em [data/hora]**; João e gerente de produção veem os dois patrões separadamente no detalhe e recebem aviso no sininho de quem conferiu e quando. É só conferência do aviso/foto/pacotes — não é pagamento, recebimento físico nem aceite de salário, e não libera Patrões a mudar status.
- **SQL/publicação:** rodar `sql-v104.sql` inteiro no Supabase e confirmar **Success** antes de publicar; depois publicar `index.html`, `api/ia.js` (+ README e `package.json`), sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link. Versão de tela 2026-12-30-104.
- **Teste no aparelho/contas reais pendente:** concluir corte real deixado do jeito da equipe, sem opinião da IA; cancelar foto sem concluir; Finalizado abrindo câmera na lista/histórico; lançamento direto Finalizado bloqueado; próximo promovido; gerente concluindo e os dois Patrões recebendo sininho/pop-up, abrindo foto/pacotes e tocando **Recebi e conferi** (repetido sem duplicar); João/gerente vendo quem/hora; corte antigo finalizado sem foto e sem conferência não quebrando; corte sugerido mantendo selo.


## v105 — Cardzinho da meta mais para cima na Notinha
- **Pedido de João (2027-01-02):** o negócio de definir a meta / botão de meta / cardzinho da meta estava “bem no finalzão”; como ele usa de vez em quando, pediu para trazer mais para cima um pouco.
- **Posição nova (Fiscal):** na **Notinha**, as ações principais continuam no topo (**Tirar foto da notinha**, **Várias notinhas da galeria**, **Lançar na mão**); logo abaixo delas fica o **cardzinho da meta** com barra, falta/passou e botão **Mudar meta**, antes do formulário detalhado longo de lançamento e antes de **Cortes lançados**. Para costureiro/auxiliar, que não veem o bloco de lançar, o card da meta é o primeiro item da Notinha.
- **Sem duplicar:** a entrada antiga de meta dentro de **Resumo, meta e ferramentas** no Quadro foi removida; a área virou **Resumo e ferramentas** e o card **Semana** mantém **Travar/Destravar** e **Fechar/Reabrir semana** no mesmo lugar. Fica um só caminho para definir/mudar a meta.
- **Preservado:** só João Administrador, gerente de produção e Patrões mudam a meta; costureiro/auxiliar só veem meta/barra/falta. Valor digitado continua guardado durante realtime/polling, salvar meta usa a mesma função/RPC, barra laranja de finalizado e azul listrada de andamento, Próximo da fila fora da meta, próxima semana e etiquetas de semana fechada/travada seguem iguais. Sem SQL novo e sem novo aceite de termos.
- **Publicação:** publicar `index.html` (+ README e `package.json`), sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link. Versão de tela 2026-12-30-105.
- **Teste no aparelho pendente:** abrir a Notinha e ver o card da meta logo abaixo dos botões de lançar, sem rolar até o final; tocar **Mudar meta**, salvar e conferir a barra; costureiro/auxiliar sem botão de mudar; Quadro sem entrada duplicada de meta e com travar/fechar semana funcionando.


## v106 — Pop-up de corte concluído para Patrões, capa, Aguardando conferência e partes juntas
- **Pedidos de João (2027-01-02):** Patrões não devem precisar entrar no sininho para ver corte concluído; ao entrar no app já aparece pop-up completo. Foto obrigatória do corte pronto vira capa/miniatura do finalizado no Quadro e histórico. Card **Aguardando conferência** para João Administrador, gerente de produção e Patrões. **Basta um dos dois Patrões tocar Recebi e conferi e vale para os dois** — o outro não precisa marcar. No pop-up/detalhe, **Ver foto da notinha**; Parte 1 e Parte 2 guardam a mesma foto da notinha e mostram resumo das partes juntas. Etiqueta impressa recusada (não têm impressora), não incluída.
- **Pop-up completo (só Patrões):** ao entrar (mesmo com aviso já lido) e quando conclui com app aberto, sem abrir sininho: título **✅ Corte concluído: [nome]**, foto grande ampliável do corte pronto, pacotes detalhados por tamanho, total selecionado e total da notinha se diferente, quem concluiu e data/hora, semana/status, próximo corte em Em andamento se houver, selo **Sugerido pelo patrão** quando houver. Sem salário/Pix/ganho individual, foto atrás de login/RLS, sem IA, sem push de celular, sem novo aceite de termos. Vários concluídos: um pop-up por vez, mais antigo primeiro, sem duplicar por realtime/polling/reabertura. Quem concluiu não recebe duplicado; João/gerente mantêm aviso/detalhe sem botão dos Patrões; sininho continua como histórico.
- **Recebi e conferi vale para os dois:** botão verde registra o primeiro patrão com nome/hora, fecha o pop-up e tira o corte do aguardando para todo mundo; o outro patrão não recebe pop-up pendente desse corte. Detalhe mostra **Conferido por [nome] em [data/hora]**, sem cobrar o outro. Servidor (`sql-v106.sql`) mantém só o primeiro registro (índice único por corte, trava na linha, tentativa simultânea devolve o registro existente sem duplicar/trocar quem conferiu nem repetir sininho); registros antigos da v104 de qualquer patrão já contam como conferido. Só categoria Patrões marca; João/gerente veem aguardando/conferido e recebem sininho com nome/hora de quem conferiu. **Ver depois** fecha só naquela entrada/sessão e volta na próxima entrada se ninguém conferiu.
- **Card Aguardando conferência:** no Quadro, só João/gerente/Patrões, mostra quantos concluídos aguardam; tocar abre lista com capa/foto, nome, pacotes/total, quem concluiu/quando, **Ver corte concluído** e, para Patrões, **Recebi e conferi** dali também. Conferir remove o item e atualiza o card.
- **Capa do finalizado:** foto pequena ao lado do nome no Quadro verde (centro e linhas), resumo da semana, histórico e **Ver cortes**; tocar abre foto grande com nome do corte e Ampliar. Só Finalizado com foto do pronto; Em andamento/Próximo da fila sem capa de concluído; antigo finalizado sem foto do pronto sem capa quebrada e sem usar foto da notinha como capa. Lista não baixa foto grande: miniatura guardada (`finished_photo_thumb_data`, RPC `save_finished_photo_thumb` só João/gerente/Patrões, só preenche se vazia), carregamento lazy/perto da tela com cache; sem SQL, miniatura de sessão e conclusão não trava.
- **Foto da notinha e partes juntas:** pop-up/detalhe do concluído tem **📝 Ver foto da notinha** (ampliar e voltar ao corte concluído sem perder fila/conferência); sem foto, diz que não tem foto da notinha guardada, sem inventar. Passar resto sempre busca a foto original e copia `photo_data`/`photos_data` para a Parte 2, mantendo na Parte 1 — mesma notinha nas duas. Novo `part_group_id` liga partes novas; partes antigas são reconhecidas pelo nome Parte 1/Parte 2. Abrir qualquer parte (pop-up/detalhe e card da Notinha) mostra resumo juntas: total original/selecionado somando pacotes movidos sem duplicar, já concluído, ainda falta, resto sem selecionar, status e semana de cada parte. Parte única sem resumo. Pagamento e meta continuam por parte/semana, sem misturar.
- **Preservado:** v105 card da meta no alto da Notinha, v104 foto obrigatória sem IA, v103 sugestão dos Patrões em Próximo da fila com posição/selo, pagamento individual, Pix CNPJ, termos uma vez só e demais permissões.
- **SQL/publicação:** rodar `sql-v106.sql` inteiro no Supabase e confirmar **Success** antes de publicar (miniatura, um-patrão-vale-para-os-dois e grupo das partes); depois publicar `index.html` (+ README e `package.json`), sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link https://smart-producoes.vercel.app/. Versão de tela 2026-12-30-106.
- **Teste no aparelho/contas reais pendente:** Patrões entrando com concluído não conferido vendo pop-up completo sem sininho; foto do pronto e foto da notinha ampliando e voltando; Ver depois voltando na próxima entrada; um patrão conferindo e o outro sem pop-up/card pendente; João/gerente vendo Conferido por nome/hora e sininho; card/lista Aguardando conferência conferindo dali; vários concluídos em fila sem duplicar; conclusão com app aberto; não patrão sem botão; capa no Quadro/resumo/histórico/Ver cortes e toque ampliando; antigo sem foto sem capa; andamento/próximo sem capa; Parte 1 finalizada + Parte 2 próxima/semana seguinte com resumo somando sem duplicar e mesma notinha nas duas.

## v107 — Identificador da notinha, catálogo de modelos e código tipo Discord
- **Pedidos de João (2027-01-02):** a foto da notinha continua sendo tirada toda vez; o nome/número no topo da notinha é o **identificador** do corte — às vezes número, às vezes outro nome, pode mudar, é só um identificador editável. Ao lançar, o aplicativo **sempre pergunta o nome do modelo**, inclusive jogando a notinha no Smart Jeans. Como os modelos repetem muito, a primeira vez escreve/cadastra (ex.: Calça flare, Bermuda Joker) e eles ficam **salvos num catálogo persistente da equipe aprovada** (`cut_models`), com **botões dos modelos salvos** (mais usados/recentes primeiro) para tocar em vez de digitar; modelo salvo não some se o corte que o cadastrou for apagado, e maiúsculas/acentos/espaços não duplicam (Calça flare = calca flare, nome salvo é o oficial). Nada é escolhido automaticamente sem a pessoa tocar/confirmar. Dois cortes do mesmo modelo na mesma semana são numerados em sequência para não confundir.
- **Campos separados:** lançamento manual/foto/galeria e cartão de confirmação do Smart Jeans têm **Identificador da notinha** e **Nome do modelo**. A IA tenta ler o identificador do topo da notinha e preenche para a pessoa conferir/corrigir; **a IA nunca inventa o modelo**. Se a legenda já trouxer o modelo (ex.: “lança essa notinha, modelo Calça flare” ou modelo já conhecido citado), o campo vem preenchido e visível para confirmar. Sem modelo preenchido/tocado, não lança nem sugere — nem na Notinha, nem no Smart Jeans (servidor também exige no RPC da IA). Patrões seguem o mesmo fluxo, sempre sugestão em **Próximo da fila** com posição escolhida e selo.
- **Título final e código (padrão 2, visual tipo Discord):** modelo em destaque e código apagado/menor ao lado — **Calça flare** forte, **2146 · JAN1-001** em cinza claro (2146 = identificador da notinha; JAN1 = Semana 1 de janeiro; 001 = ordem daquele modelo na semana). Segundo flare **JAN1-002**; semana cruzando mês gera código coerente, ex. **DEZJAN4-001** na Semana 4 DEZ/JAN, e semana 5 idem (**MARABR5-001**). Na tela (Quadro, Notinha, histórico, detalhe/pop-up dos Patrões, capa, pagamento) o modelo fica forte e identificador+código apagados para não poluir; título gravado, busca, notificações, WhatsApp/texto puro e Smart Jeans mantêm modelo + código completo (**Calça flare · 2146 · JAN1-001**), sem duplicar. A sequência é gerada **no servidor** (`sql-v107.sql`, trava por semana+modelo e índice único), sem duplicar em lançamentos simultâneos; tela/cartão mostra o **código previsto** e o lançamento confirma o título gravado. Smart Jeans também recebe identificador/modelo/número/código separados e entende pergunta por identificador, modelo ou código, inclusive pedir a notinha por um deles.
- **Editar e partes:** editar corte permite corrigir identificador/modelo e recompõe o título; mudar modelo/semana recalcula a sequência na semana/modelo novos com trava, sem duplicar outro corte. Cortes antigos sem identificador/modelo continuam como estão, sem renomear retroativamente (editar mantendo os campos vazios preserva o nome atual). **Passar resto/Parte 2** copia identificador, modelo, **o mesmo código** (mesma sequência e mesma semana do código, mesmo indo para a semana seguinte) e a mesma foto da notinha — Parte 1 e Parte 2 não ganham código novo. Desfazer exclusão restaura identificador/modelo/sequência/grupo.
- **Preservado:** v106 pop-up/capa/Aguardando conferência/um patrão confere vale para os dois, v105 meta no alto, v104 foto obrigatória sem IA, v103 sugestão dos Patrões, pagamento individual, Pix CNPJ, termos uma vez só, sem push e sem novo aceite de termos (identificador/modelo são dado de produção do corte, como o nome já era).
- **SQL/publicação:** rodar `sql-v107.sql` inteiro no Supabase e confirmar **Success** antes de publicar (colunas `note_identifier`/`model_name`/`model_sequence`, catálogo `cut_models` com RLS de aprovados e registro automático ao lançar/editar, código da semana, trava/sequência, RPCs `launch_cut_from_ai` e `update_cut_with_packages` com os campos novos); depois publicar `index.html`, `api/ia.js`, README e `package.json`, sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link https://smart-producoes.vercel.app/. Versão de tela 2026-12-30-107.
- **Teste no aparelho/contas reais pendente:** lançar com foto e identificador número e com identificador nome conferindo/corrigindo; modelo sempre perguntado na Notinha e no Smart Jeans, tocando botão de modelo já usado e digitando modelo novo (e ele aparecendo depois); legenda com modelo vindo preenchido para confirmar; dois Calça flare na mesma semana virando JAN1-001/JAN1-002, semana DEZ/JAN com DEZJAN4-001, modelo forte e código apagado no Quadro/Notinha/histórico/pop-up sem poluir, catálogo mantendo Bermuda Joker depois de apagar o corte que o cadastrou e sem duplicar calca flare, código previsto no cartão e título confirmado no lançamento; Patrões sugerindo com identificador/modelo em Próximo da fila; editar identificador/modelo e mudar de semana sem duplicar sequência; Parte 2 mantendo identificador/modelo/sequência/foto; corte antigo intacto; Smart Jeans achando corte por identificador e por modelo.

## v108 — Smart Jeans bonita no tema e lançar notinha conversando só no chat
- **Pedidos de João (2027-01-02):** o chat da Smart Jeans estava simples; deixar mais bonito e no tema do aplicativo, com fundo azul jeans e efeito vidro, botões/atalhos mais bonitos. Lançar notinha **conversando só no chat**, sem abrir segunda tela nem layout da Notinha: manda a foto, a IA lê, pergunta o nome/modelo do corte com **caixinhas de resposta pronta embaixo da pergunta** (igual opções do Muse), tocar já envia/escolhe; se não for nenhum, escreve um novo. Depois a IA resume “esse corte é desse jeito... confere por favor” com botões **OK** e **Editar**. Editar pergunta qual pacote/campo quer editar, com caixinhas; a pessoa também pode explicar do jeito dela no chat e a IA entende, edita só aquilo e mostra o resumo de novo. Fiscal confere todas as funções novas.
- **Visual:** fundo azul jeans com trama diagonal e brilho de vidro, topo vidro com costura laranja tracejada, balões dela em vidro branco e balões da pessoa em laranja, atalhos de vidro com costura laranja (“Quanto falta para a meta?”, “Quanto vou ganhar esta semana?”, “Peças e pacotes dos cortes”, “Notinha do corte”) que enviam a pergunta ao tocar, câmera/galeria/enviar e campo de digitar no mesmo tema. Letra de forma, nenhuma lista nativa preta/branca no chat. Preservado: menu desliza para fora ao abrir o chat (não cobre campo/câmera/galeria/enviar), câmera e galeria separados, reconhecimento de funcionário/cargo e matriz de permissões, foto de análise 1–3 sem armazenar, pedir notinha do corte, sininho, sem push de celular, termos uma vez só.
- **Conversa de lançamento (sem cartão-formulário):** foto + “lança essa notinha” (ou tocar **Lançar essa notinha** depois da análise) inicia a conversa no próprio chat. A IA lê identificador do topo e pacotes (tamanhos pares 34–48, sem inventar número; ilegível vira aviso/pergunta, foto que não é notinha pede outra foto). Em seguida pergunta **“Qual é o nome/modelo desse corte?”** com caixinhas dos modelos salvos do catálogo v107 — tocar já envia a resposta como mensagem da pessoa e segue; modelo novo escrito fica salvo no catálogo ao lançar. Modelo sempre perguntado, IA nunca inventa modelo; modelo vindo na legenda aparece nas caixinhas marcado para confirmar. Resumo conversando mostra modelo em destaque com código apagado previsto (ex.: **Calça flare** forte, **2146 · JAN1-001** apagado), identificador, pacotes/tamanhos/total, semana, status (Em andamento/Próximo da fila; Patrões só Próximo da fila com posição escolhida e selo **Sugerido pelo patrão**), bônus e data quando houver, com botões **OK**, **Editar** e **Cancelar**.
- **OK/Editar:** nada lança antes do OK; OK usa o mesmo RPC v107 `launch_cut_from_ai` (sequência do servidor, catálogo, duplicidade por foto avisa com **Lançar mesmo assim**/**Ver corte já lançado**, **Ver corte**/**Desfazer** depois, Finalizado direto proibido, toque repetido não duplica). **Editar** pergunta “Qual pacote você quer editar? O que você quer editar?” com caixinhas de cada pacote, identificador, modelo, semana, status/posição e bônus; tocar pergunta só aquele campo (quantidade, vai/não vai fazer, tirar pacote, caixinhas de modelo/semana/status/posição). Também entende texto livre validado — “o pacote 42 é 180, não 166”, “adiciona pacote 46 com 90”, “tira o pacote 38”, “modelo é Calça Joker”, “identificador é 2147”, “semana seguinte”, “próximo da fila”, “posição 2”, “bônus 1,40 para 6 pessoas” — edita só aquilo e volta ao resumo OK/Editar, quantas vezes precisar. Tamanho ímpar, quantidade inválida, modelo vazio e Finalizado direto são recusados com explicação; frase ambígua (ex.: “pacote 42 para 44”) pergunta com caixinhas em vez de chutar. Costureiro/auxiliar continuam só analisando; Pix nunca vai para o Gemini.
- **Preservado:** v107 identificador/modelo/catálogo/código, v106 pop-up dos Patrões/capa/Aguardando conferência/um patrão confere pelos dois/Parte 1+2, v105 meta em cima, v104 foto de corte pronto obrigatória sem IA julgar, v103 Patrões só sugerem na fila, pagamento individual, Pix CNPJ, semana segunda–sábado, sem novo aceite de termos. Sem SQL novo (reaproveita `launch_cut_from_ai` da v107).
- **Publicação:** publicar `index.html`, `api/ia.js`, README e `package.json`, sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link https://smart-producoes.vercel.app/. Versão de tela 2026-12-30-108.
- **Teste no aparelho/contas reais pendente:** abrir o Smart Jeans e ver fundo jeans/vidro, balões, atalhos e campo livres no aparelho; mandar notinha real e dizer “lança”, tocar caixinha de modelo já usado e escrever modelo novo (e ele aparecer depois); conferir resumo com código apagado; Editar por caixinha e falando “o pacote 42 é 180”; OK lançando uma vez só e Desfazer; foto duplicada avisando; patrão sugerindo na fila com posição pela conversa; costureiro/auxiliar só analisando.

## v109 — Auxiliar com diária e hora extra, ícones do Quadro e meta batida para os Patrões
- **Pedidos de João (2027-01-02):** cargo auxiliar troca a interface na hora — aba Costureiro vira **Auxiliar** (mesma tesoura), com setinha ao lado no menu expandindo a subaba indentada **Hora extra** dentro do menu (não card na página); tocar em Auxiliar abre diária/salário. Auxiliar recebe por diária e hora extra se ficar além das **17:30** (início padrão editável, fim editável, duração automática, ex. 17:30–18:30 = 1h), segunda a sábado com alavanca elástica por dia, lançando dia a dia ou a semana toda depois; sábado com função própria **meio período ou dia inteiro**. Diária/hora extra veem o próprio auxiliar, o **gerente de produção** (exceção nova: ele cuida dos auxiliares), os Patrões e João Administrador; gerente continua sem ver salário/bônus de costureiro e costureiro não vê diária/hora extra de auxiliar. Gerente toca no **✓** verificando as horas (nome/dia/hora registrados) e os Patrões veem **“Verificadas pelo gerente de produção”** no pagamento. Valor da hora extra quem coloca são os Patrões: ao pagar e clicar no auxiliar, se nunca colocaram, pop-up **“Qual o valor da hora extra desse auxiliar?”** e depois **“Esse valor é padrão para todos os auxiliares?”** — Sim vale para todos e nunca mais pergunta; Não fica só daquele. Tela do auxiliar é olhar rápido: topo com no máximo dois cortes (Em andamento e Próximo da fila) com posição, pacotes e foto da notinha; Quadro embaixo sem dinheiro, só peças; sem marcar pacote separado. Ícones no Quadro para todo mundo: concluído **✓**, em andamento **⏳** mesmo Parte 2, dividido **(1/2)**/**(2/2)**. Meta batida chega no sininho dos Patrões (sem push), uma vez só.
- **Banco/RLS (`sql-v109.sql`, idempotente):** tabelas `auxiliar_overtime_entries`/`auxiliar_overtime_weeks` com RLS (próprio auxiliar, gerente, Patrões, administrador; sem escrita direta), RPCs `auxiliar_overtime`, `save_my_overtime` (só o próprio auxiliar; editar derruba a verificação e avisa no sininho), `verify_overtime` (só gerente, só verifica), `set_overtime_value` (só Patrões/João; padrão preenche quem falta e auxiliar novo herda). Hora extra (por hora, minutos proporcionais) e ajuste de sábado entram em `person_week_amount(pessoa, semana)` somados à diária na caixinha Diária/semana existente, sem duplicar; folha dos Patrões e status próprio usam a semana consultada. Meta batida: gatilhos ao finalizar corte, mexer em pacotes ou mudar a meta chamam `check_meta_batida`, que avisa toda a equipe aprovada (Patrões e administrador incluídos) com dedupe por semana/meta; `notify_my_goal` da tela usa o mesmo dedupe.
- **Pontos assumidos pelo Fiscal (confirmar com João):** sábado meio período = metade da diária; “Não fui” no sábado tira uma diária; minutos proporcionais; editar horas depois da verificação derruba a verificação; gerente só verifica, não edita horas; diária definida por Patrões/João (auxiliar não edita mais o próprio valor).
- **Smart Jeans:** gerente/Patrões/João podem perguntar diária/hora extra dos auxiliares; auxiliar só a própria; costureiro nada disso; Pix nunca vai ao Gemini.
- **Preservado:** termos uma vez só, sininho interno sem push, Patrões só sugerem Próximo da fila, foto de corte pronto obrigatória, modelo/identificador v107, Smart Jeans conversando v108, pagamento individual, Pix CNPJ, semana segunda–sábado, privacidade de salários.
- **SQL/publicação:** rodar `sql-v109.sql` inteiro no Supabase e confirmar **Success** antes de publicar; depois publicar `index.html`, `api/ia.js`, README e `package.json`, sem testes/schema/SQL no GitHub, e confirmar Vercel Production Ready no mesmo link https://smart-producoes.vercel.app/. Versão de tela 2026-12-30-109.
- **Teste no aparelho/equipe pendente:** auxiliar real vendo aba Auxiliar/setinha/subaba e os dois cortes com notinha; lançar hora extra dia a dia e semana toda; sábado meio/inteiro; gerente verificando com ✓ e edição derrubando; Patrões recebendo pop-up do valor (padrão e só dele), conferência com detalhe e pagamento somado; ícones ✓/⏳/(1/2)/(2/2) no Quadro; meta batida chegando no sininho dos Patrões uma vez só; Smart Jeans por cargo.


## v110 — conta de teste do João + Quadro sem foto de capa (preparada, aguardando v109 no ar)

- Conta de teste (ex. “João teste”, e-mail com marcelino70): João classifica em **Usuários** com o botão **🧪 Classificar como teste** (selo **🧪 Teste** só para ele). Ele troca a categoria dela e vê a interface daquela visão.
- Fora da folha: não entra em pagamento individual, conferência, Funcionários dos Patrões nem divisão de bônus/falta. Equipe não vê a conta; só João e ela mesma.
- Corte/recado lançado pela conta teste nasce marcado teste: só João e a própria conta veem, não conta meta nem folha, não avisa a equipe.
- SQL `sql-v110.sql` marca automaticamente a conta certa só se houver exatamente uma correspondência (marcelino70 ou nome João teste); ambíguo, não marca.
- Quadro negro/verde de giz, **Arial 14 (13 onde aperta), sem foto** (foto tirava o estilo do quadro). Foto do corte pronto só no **pop-up de quando o corte acaba (Patrões)** e no **histórico**: na lista, miniatura pequena ao lado; clicando no corte abre o **detalhe do corte** com a foto em tamanho médio no **carrossel corte pronto ↔ notinha** (arrasta para o lado, setinhas, pontinhos) — foto em tela cheia só clicando de novo, na foto (não aparece na cara ao clicar no corte). Ícones ✓/⏳/(1/2) continuam.
- Publicar só depois da v109 confirmada no ar: SQL v110 uma vez (Success), depois index/api/README/package.

## v111 — concluir corte pelo chat Smart Jeans (foto + nome + quantidade)

- **Pedido de João (2027-01-02):** no chat do Smart Jeans, mandar a foto do corte concluído e falar o nome do corte; a Smart identifica, mostra resumo/confirmação no chat e, com **OK**, conclui usando a foto como foto de corte pronto, promove o próximo da fila e avisa os Patrões (pop-up/sininho existentes). **Refino dele:** na confirmação, a Smart pergunta o nome do corte **e a quantidade de peças** para ter mais certeza.
- **Fluxo:** foto + nome → identifica o corte (ambíguo: caixinhas no tema para escolher; não achou: diz e lista os Em andamento; sem nome: pergunta com caixinhas dos Em andamento) → pergunta/confirma a quantidade mostrando a quantidade esperada (peças selecionadas da parte) com caixinha **“É X peças ✓”**, **Outra quantidade** para informar digitando, **Escolher outro corte** e **Cancelar** → quantidade informada divergente avisa a divergência e **não conclui** até corrigir ou escolher outro → resumo com foto, nome/parte/semana/status, quantidade batendo e pacotes → só conclui no **OK**. Quantidade já vinda na legenda (“354 peças”) é conferida do mesmo jeito.
- **Regras:** só João/gerente concluem (Patrões, costureiro e auxiliar recebem explicação e nada conclui); foto obrigatória é a enviada (1 foto); **sem opinião de IA** — a foto do concluído pelo chat **não vai ao Gemini**, igual ao botão Corte pronto; nada conclui antes do OK e OK repetido não duplica; corte já Finalizado ou pago/travado não conclui de novo; Parte 1/2 conclui a parte em andamento identificada, com rótulo da parte; foto salva igual ao Corte pronto (mesmo núcleo `concluirCorteComFoto`, miniatura do histórico, RLS/triggers existentes) e falha ao salvar não conclui; Pix nunca vai ao Gemini; tema jeans/vidro v108, letra de forma, sem lista nativa. Texto sem foto pedindo concluir orienta mandar foto + nome.
- **SQL:** nenhum novo — reaproveita update de `cuts` com foto obrigatória, triggers de conclusão/notificação e promoção do próximo já existentes. Publicar `index.html`, README e `package.json` (api/ia.js sem mudança), sem testes/schema/SQL no GitHub. Versão de tela 2026-12-30-111.
- **Teste no aparelho/equipe pendente:** foto real + nome concluindo com quantidade batendo; quantidade divergente travando; nome ambíguo com caixinhas; nome não achado listando Em andamento; cancelar; OK repetido; Patrões/costureiro/auxiliar recusados; Parte 1/2; pop-up dos Patrões com a foto; próximo da fila promovido.

## v112 — encerrar a semana abre a seguinte na hora

- **Bug (João, 2027-01-02):** apertar Travar/Fechar semana no Quadro > Resumo e ferramentas > Semana não mudava a semana e o corte da próxima semana não vinha. Causa: tela e servidor sempre recarregavam a semana do calendário, mesmo depois de encerrada.
- **Correção:** semana ativa/exibida avança pelas semanas encerradas. Gerente de produção ou administrador encerrar (sexta, sábado ou qualquer dia) fecha a semana atual, ela fica no histórico sem perder corte/pagamento, e a tela abre a semana seguinte imediatamente, reutilizando a linha e os cortes já lançados para ela (sem duplicar semana). Corte não finalizado segue a virada: pergunta Sim joga para a seguinte / Não fica na encerrada, sem sumir nem duplicar; pago/travado continua protegido. Reabrir a encerrada (card Semana ou Histórico > Ver cortes) volta a tela para ela.
- **Travar ≠ encerrar:** botão virou **Travar edição (não muda a semana)**, com confirmação dizendo que só bloqueia edição e os cortes continuam ali; encerrar é o botão **Encerrar semana e abrir a seguinte**, com modal explicando histórico, semana seguinte e pergunta dos não finalizados. Patrões, costureiro e auxiliar continuam sem fechar/travar (card só gerente/administrador; servidor `weeks_update` só gerente/dono).
- **SQL `sql-v112.sql` necessário, rodar antes do código:** cria `semana_calendario()` e `semana_ativa()` e faz `semana_atual()` devolver a ativa, para próxima semana, limite dos Patrões, lançamento pela Smart Jeans, destino da virada, meta e contexto da IA acompanharem a tela; aviso de semana encerrando continua só da semana do calendário aberta. Idempotente. Publicar SQL v112 (Success), depois `index.html`, README e `package.json` (api/ia.js sem mudança), sem testes/schema/SQL no GitHub. Versão de tela 2026-12-30-112.
- **Teste no aparelho/equipe pendente:** encerrar sexta/sábado e ver a seguinte com corte futuro; Sim/Não da virada; reabrir e voltar; travar sem mudar semana; Patrões/costureiro/auxiliar sem card e sem fechar; folha/meta/hora extra na semana seguinte.
- **Foto anexada no Smart Jeans (pedido de João, também v112):** foto escolhida e ainda não enviada (lançar notinha/concluir/analisar) sai arrastando para o lado (swipe seguindo o dedo, volta se arrastar pouco), sem precisar enviar foto errada; botão **X** visível continua como reserva. Só a prévia tem arraste: foto já enviada no histórico do chat não apaga por swipe acidental. Aviso na prévia ensina o gesto.

## v113 — cards AGORA e PRÓXIMO clicáveis

- **Pedido de João (print 2027-01-02):** os cards **AGORA** e **PRÓXIMO** do Quadro são botões inteiros no tema, com “Toque para abrir o corte ›”, e levam direto àquele corte pelo id (Parte 1/2 e posição da fila corretas), sem procurar no Quadro.
- Administrador/gerente/Patrões (regra `podeEditarCortes`) caem na configuração completa do corte na Notinha, card já aberto (status, pacotes, editar); costureiro/auxiliar veem o detalhe permitido, sem editar. Card vazio continua só texto. Aguardando conferência já era clicável e foi preservado.
- **Sem SQL novo.** Publicar só `index.html`, README e `package.json` (api/ia.js sem mudança), sem testes/schema/SQL no GitHub. Versão de tela 2026-12-30-113.
