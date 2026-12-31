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
