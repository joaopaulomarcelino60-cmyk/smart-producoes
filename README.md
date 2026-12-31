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

- v85 (local): 12 regras de animação — entra freando, sai acelerando e mais curto pelo mesmo lado, cascata em listas/menu, recuo no toque, onda laranja, spinner só após 300ms; splash logo para cima preservada. Sem SQL/termos.
