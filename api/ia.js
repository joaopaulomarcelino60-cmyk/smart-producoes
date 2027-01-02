'use strict';

/*
 * Smart Produções — IA de verdade (Gemini) no servidor da Vercel.
 *
 * A chave fica SOMENTE na variável de ambiente GEMINI_API_KEY da Vercel.
 * Nunca coloque a chave neste arquivo, no index.html ou no chat.
 *
 * Segurança:
 * - Só aceita POST de usuário logado no Supabase e aprovado no aplicativo.
 * - Limita tamanho da foto/pergunta e frequência por usuário.
 * - Contexto autoritativo no servidor: nome/cargo, semana, cortes, próprio
 *   ganho/pagamento individual e folha (só Patrões/João) são buscados no
 *   Supabase com o token da própria pessoa (RLS decide). A tela manda só
 *   pergunta, fotos do chat e conversa recente; contexto forjado é ignorado.
 * - Pix nunca vai ao Gemini: só "cadastrado sim/não" e orientação de onde
 *   ver/copiar. Foto do chat é analisada na hora; só fica guardada se
 *   João/gerente/Patrões confirmarem com OK lançar a notinha na conversa do chat.
 * - v103: corte de Patrões é sugestão em Próximo da fila, com origem
 *   protegida no servidor; Smart Jeans reconhece o selo sem Pix/salário.
 * - v104: não existe mais modo de conferir corte pronto. A foto obrigatória do corte
 *   concluído é confirmação humana no aplicativo e não vai ao Gemini.
 */

const SUPABASE_URL = process.env.SUPABASE_URL || 'https://tkkkufntamjtixppxhxi.supabase.co';
// Chave publishable é pública (a mesma do index.html); pode ser trocada por env.
const SUPABASE_KEY = process.env.SUPABASE_PUBLISHABLE_KEY || 'sb_publishable_FeqRZrF_7q_SRETPsjuUSw_c_AeflrR';
const OWNER_EMAIL = 'joaopaulomarcelino60@gmail.com';
// Resposta exata para quem não é o administrador e pergunta de configuração/auditoria.
const RESPOSTA_SEM_ADMIN = 'Permissão não concedida por falta de acesso de administrador.';
function textoAdministrador(txt) {
  return String(txt || '').replace(/\bDono do aplicativo\b/g, 'Administrador')
    .replace(/\bDono\b/g, 'Administrador').replace(/\bdono\b/g, 'administrador');
}
function semAcento(txt) {
  return String(txt || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
}
// Configuração/auditoria = histórico de alterações, quem mexeu, cargos,
// aprovação/bloqueio de usuários e ajustes que só o administrador administra.
// Dúvida geral de uso ("como configuro minha conta?") NÃO entra aqui.
function perguntaConfigOuAuditoria(pergunta) {
  const t = semAcento(pergunta);
  return /auditoria|historico de alterac|historico do perfil|registro de alterac/.test(t)
    || /\bquem\b[^?]{0,40}\b(mudou|alterou|mexeu|apagou|excluiu|bloqueou|desbloqueou|aprovou|recusou|desmarcou|marcou|trocou|colocou|tirou|editou|lancou|fechou|reabriu|travou|destravou)\b/.test(t)
    || /o que (foi )?(mudou|alterado|alteraram|mexeram|mudaram)/.test(t)
    || /\b(alteracoes|mudancas)\b[^?]{0,30}\b(app|aplicativo|meta|corte|semana|bonus|perfil|usuario|equipe|hoje|ontem|semana passada)\b/.test(t)
    || /configurac(ao|oes) (do|da|de|dos|das) (app|aplicativo|usuario|usuarios|cargo|cargos|equipe|bonus|meta|sistema)/.test(t)
    || /como (esta|estao|ficou|ficaram) configurad/.test(t)
    || /quem (esta|estao|foi|foram) (bloquead|aprovad|pendente|aguardando)/.test(t)
    || /(lista|quais|quem sao) (de |dos |as )?(usuarios|cargos da equipe|pessoas aprovadas|pessoas bloqueadas)/.test(t)
    || /cargo (de|da|do) [a-z]/.test(t)
    || /bonus padrao (esta|ficou|configurad|atual)/.test(t)
    || /quantos (usuarios|pessoas|contas|cadastros)/.test(t)
    || /(total|quantidade|numero) de (usuarios|pessoas|contas|cadastros)/.test(t)
    || /termos aceitos|quem aceitou (os )?termos|quantos aceitaram|aceite dos termos|quem nao aceitou/.test(t)
    || /acoes (dos|das|de) (usuarios|pessoas|equipe)|o que [a-z]+ (fez|andou fazendo) (no|na) (app|aplicativo|sistema)/.test(t)
    || /notificacoes (do sistema|da equipe|de todo mundo|enviadas)|quantas notificacoes (foram|o sistema)/.test(t)
    || /configuracao (geral|do sistema)|como (esta|anda) o sistema|resumo do sistema/.test(t);
}

// Pix: número nunca entra no prompt. Pergunta direta de Pix responde sem
// Gemini, só com cadastrado sim/não e onde ver/copiar.
function redigirPixTexto(txt) {
  return String(txt || '')
    .replace(/\b\d{2}\.?\d{3}\.?\d{3}\/?\d{4}-?\d{2}\b/g, '[Pix/CNPJ não enviado]')
    .replace(/\b\d{14}\b/g, '[Pix/CNPJ não enviado]')
    .replace(/[\w.+-]+@[\w-]+\.[\w.]+/g, '[email não enviado]');
}
function perguntaPix(pergunta) {
  const t = semAcento(pergunta);
  if (!/\bpix\b/.test(t)) return false;
  return /(qual|mostra|manda|passa|copia|numero|chave|meu|minha|dele|dela|do joao|da ana|funcionario|cadastrad|coloquei|salvei|tenho|preciso|onde|como (cadastro|coloco|ponho|salvo|vejo|copio)|cadastrar|colocar|salvar)/.test(t);
}
function respostaPix(perfil, ehDono, pixCadastrado) {
  const categoria = perfil && perfil.category;
  if (ehDono) {
    return pixCadastrado
      ? 'Seu Pix CNPJ está cadastrado. O número não passa pela Smart Jeans: você vê na aba Conta e os Patrões veem e copiam em Funcionários, na sua ficha, porque você também é funcionário.'
      : 'Seu Pix CNPJ ainda não está cadastrado. Coloque na aba Conta, em Meu Pix (CNPJ). Depois de salvar, os Patrões veem e copiam em Funcionários, na sua ficha. O número não passa pela Smart Jeans.';
  }
  if (categoria === 'patroes') {
    return 'Patrões não colocam Pix próprio no perfil. Para pagar, abra Funções do patrão > Funcionários, toque no funcionário e use Copiar Pix na ficha. O número não passa pela Smart Jeans.';
  }
  return pixCadastrado
    ? 'Seu Pix CNPJ está cadastrado. O número não passa pela Smart Jeans: você vê e confere na aba Conta, em Meu Pix (CNPJ). Patrões e o administrador copiam em Funcionários para pagar.'
    : 'Seu Pix CNPJ ainda não está cadastrado. Coloque na aba Conta, em Meu Pix (CNPJ), só CNPJ. Depois de salvar, o aplicativo para de pedir e os Patrões copiam em Funcionários para pagar. O número não passa pela Smart Jeans.';
}
function rotuloCategoriaServidor(categoria, ehDono) {
  if (ehDono) return 'Administrador (também gerente/costureiro funcionário)';
  return categoria === 'patroes' ? 'Patrões'
    : categoria === 'gerente' ? 'gerente de produção'
    : categoria === 'costureiro' ? 'costureiro'
    : categoria === 'auxiliar' ? 'auxiliar'
    : 'sem categoria';
}
function segundaDaSemanaInfo(info) {
  if (!info) return null;
  for (let dia = 1; dia <= 31; dia++) {
    const d = new Date(Date.UTC(info.year, info.month - 1, dia));
    if (d.getUTCMonth() !== info.month - 1) break;
    if (d.getUTCDay() === 1 && Math.ceil(dia / 7) === info.week_no) return d;
  }
  return null;
}
function rotuloSemanaServidor(info) {
  if (!info) return '';
  const meses = ['JAN','FEV','MAR','ABR','MAI','JUN','JUL','AGO','SET','OUT','NOV','DEZ'];
  const seg = segundaDaSemanaInfo(info);
  let rotulo = 'Semana ' + info.week_no + ' ' + meses[info.month - 1];
  if (seg) {
    const sab = new Date(seg.getTime() + 5 * 86400000);
    if (sab.getUTCMonth() !== seg.getUTCMonth()) rotulo += '/' + meses[sab.getUTCMonth()];
  }
  return rotulo + ' ' + info.year;
}
function numeroServidor(v) {
  const n = Number(v);
  return Number.isFinite(n) ? Math.round(n * 100) / 100 : 0;
}
// Projeto novo do AI Studio não acessa mais o 2.5 Flash-Lite (só projetos antigos);
// padrão atual gratuito é o 3.5 Flash-Lite, com reservas se o modelo sair do ar.
const MODELOS = [...new Set([process.env.GEMINI_MODEL, 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite', 'gemini-2.5-flash-lite', 'gemini-3.5-flash', 'gemini-2.5-flash'].filter(Boolean))];
const esperar = ms => new Promise(r => setTimeout(r, ms));
const crypto = require('crypto');

const LIMITE_CORPO = 6_500_000;       // bytes do JSON recebido (até 6 fotos comprimidas)
const LIMITE_IMAGEM_B64 = 1_400_000;  // ~1 MB por foto
const MAX_IMAGENS = 6;
const MAX_IMAGENS_AJUDA = 3; // foto do chat Smart Jeans: 1 a 3 por vez
const LIMITE_TEXTO = 12_000;          // pergunta + contexto
const JANELA_MS = 60_000;
const MAX_POR_MINUTO = 12;
const MAX_POR_DIA = 150;
const chamadas = new Map(); // reserva por instância se o SQL do limite durável ainda não rodou
const MAX_GLOBAL_MINUTO = 60;
const MAX_GLOBAL_DIA = 1000;
const MAX_IP_MINUTO = 30;
const MAX_IP_DIA = 300;

function responder(res, status, corpo) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  res.end(JSON.stringify(corpo));
}

function erro(res, status, codigo, mensagem) {
  responder(res, status, { ok: false, codigo, mensagem });
}

function dentroDoLimite(chave, maxMinuto = MAX_POR_MINUTO, maxDia = MAX_POR_DIA) {
  const agora = Date.now();
  const dia = new Date(agora).toISOString().slice(0, 10);
  let r = chamadas.get(chave);
  if (!r || r.dia !== dia) r = { dia, totalDia: 0, recentes: [] };
  r.recentes = r.recentes.filter(t => agora - t < JANELA_MS);
  if (r.recentes.length >= maxMinuto || r.totalDia >= maxDia) {
    chamadas.set(chave, r);
    return false;
  }
  r.recentes.push(agora);
  r.totalDia += 1;
  chamadas.set(chave, r);
  if (chamadas.size > 5000) chamadas.clear();
  return true;
}

async function lerCorpo(req) {
  if (req.body && typeof req.body === 'object') return req.body;
  if (typeof req.body === 'string') {
    if (req.body.length > LIMITE_CORPO) throw Object.assign(new Error('grande'), { codigo: 'MUITO_GRANDE' });
    return JSON.parse(req.body || '{}');
  }
  const partes = [];
  let total = 0;
  for await (const parte of req) {
    total += parte.length;
    if (total > LIMITE_CORPO) throw Object.assign(new Error('grande'), { codigo: 'MUITO_GRANDE' });
    partes.push(parte);
  }
  const texto = Buffer.concat(partes).toString('utf8');
  return texto ? JSON.parse(texto) : {};
}


function ipDaRequisicao(req) {
  const fwd = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return fwd || String(req.headers['x-real-ip'] || req.socket?.remoteAddress || 'sem-ip').trim();
}
function hashIp(ip) {
  // Agrupa IPv4 /24 e IPv6 /64 e hasheia com sal do servidor: limite por rede
  // sem guardar IP puro no banco. Defina AI_IP_HASH_SALT na Vercel.
  let rede = String(ip || 'sem-ip').toLowerCase();
  const v4 = rede.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.\d{1,3}$/);
  if (v4) rede = v4[1] + '.' + v4[2] + '.' + v4[3] + '.0/24';
  else if (rede.includes(':')) rede = rede.split(':').slice(0, 4).join(':') + '::/64';
  const sal = String(process.env.AI_IP_HASH_SALT || 'smart-producoes-defina-AI_IP_HASH_SALT');
  return crypto.createHmac('sha256', sal).update(rede).digest('hex');
}
let ultimoAlerta = {};
async function alertarErro(codigo, mensagem) {
  const url = String(process.env.ERROR_ALERT_WEBHOOK_URL || '').trim();
  if (!url) return false;
  const agora = Date.now();
  if (agora - (ultimoAlerta[codigo] || 0) < 5 * 60_000) return false;
  ultimoAlerta[codigo] = agora;
  const limpa = String(mensagem || '').replace(/[\w.+-]+@[\w-]+\.[\w.]+/g, '[email]')
    .replace(/https?:\/\/\S+/g, '[link]').replace(/\d{6,}/g, '[numero]').slice(0, 240);
  try {
    await fetch(url, { method: 'POST', signal: AbortSignal.timeout(4000),
      headers: { 'Content-Type': 'application/json',
        ...(process.env.ERROR_ALERT_TOKEN ? { Authorization: 'Bearer ' + process.env.ERROR_ALERT_TOKEN } : {}) },
      body: JSON.stringify({ app: 'smart-producoes', origem: 'api/ia', codigo,
        mensagem: limpa, quando: new Date().toISOString() }) });
    return true;
  } catch (e) { return false; }
}
async function limiteDuravel(req, sessao) {
  const token = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
  const ipHash = hashIp(ipDaRequisicao(req));
  try {
    const r = await fetch(SUPABASE_URL + '/rest/v1/rpc/consume_ai_quota', {
      method: 'POST', signal: AbortSignal.timeout(5000),
      headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token,
        'Content-Type': 'application/json' },
      body: JSON.stringify({ p_ip_hash: ipHash }) });
    if (r.ok) return (await r.json()) === true;
    // SQL ainda não rodado/função ausente: cai para freio em memória abaixo.
    if (![400, 404].includes(r.status)) await alertarErro('LIMITE_IA_BANCO', 'RPC de limite da IA respondeu ' + r.status);
  } catch (e) { await alertarErro('LIMITE_IA_BANCO', e.message); }
  return dentroDoLimite('u:' + sessao.user.id)
    && dentroDoLimite('ip:' + ipHash, MAX_IP_MINUTO, MAX_IP_DIA)
    && dentroDoLimite('global', MAX_GLOBAL_MINUTO, MAX_GLOBAL_DIA);
}

async function usuarioAprovado(req) {
  const cab = String(req.headers.authorization || '');
  const token = cab.startsWith('Bearer ') ? cab.slice(7).trim() : '';
  if (!token) return null;

  const cabecalhos = { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token };
  const rUser = await fetch(SUPABASE_URL + '/auth/v1/user', { headers: cabecalhos, signal: AbortSignal.timeout(8000) }); // v98: timeout externo
  if (!rUser.ok) return null;
  const user = await rUser.json();
  if (!user || !user.id) return null;

  let rPerfil = await fetch(SUPABASE_URL +
    '/rest/v1/profiles?select=id,full_name,status,category,administrador&id=eq.' +
    encodeURIComponent(user.id) + '&limit=1',
    { headers: cabecalhos, signal: AbortSignal.timeout(8000) }); // v98: timeout externo
  if (!rPerfil.ok) {
    rPerfil = await fetch(SUPABASE_URL +
      '/rest/v1/profiles?select=id,full_name,status,category&id=eq.' +
      encodeURIComponent(user.id) + '&limit=1',
      { headers: cabecalhos, signal: AbortSignal.timeout(8000) });
  }
  if (!rPerfil.ok) return null;
  const perfis = await rPerfil.json();
  const perfil = Array.isArray(perfis) ? perfis[0] : null;
  const ehDono = String(user.email || '').toLowerCase() === OWNER_EMAIL;
  if (!perfil) {
    // Administrador logado sem linha de perfil ainda entra; os demais precisam do cadastro.
    if (ehDono) return { user, perfil: { id: user.id, full_name: 'João Paulo Marcelino Borges', status: 'approved', category: 'gerente', administrador: true }, ehDono };
    return { semPerfil: true, user };
  }
  if (!ehDono && perfil.status !== 'approved') return { bloqueado: true, user, perfil };
  return { user, perfil, ehDono };
}

function limparContexto(valor, profundidade) {
  if (profundidade > 5) return undefined;
  if (Array.isArray(valor)) return valor.slice(0, 80).map(v => limparContexto(v, profundidade + 1));
  if (valor && typeof valor === 'object') {
    const saida = {};
    for (const [chave, v] of Object.entries(valor).slice(0, 60)) {
      // Nunca repassar identificação/contato/foto/senha/Pix de ninguém.
      if (chave !== 'pix_cadastrado'
          && /email|senha|password|token|foto|photo|telefone|phone|cpf|cnpj|pix|endereco|address/i.test(chave)) continue;
      const limpo = limparContexto(v, profundidade + 1);
      if (limpo !== undefined) saida[chave] = limpo;
    }
    return saida;
  }
  if (typeof valor === 'string') return redigirPixTexto(valor).slice(0, 500);
  if (typeof valor === 'number' || typeof valor === 'boolean' || valor === null) return valor;
  return undefined;
}

function validarImagem(imagem) {
  if (!imagem || typeof imagem !== 'object') return null;
  const mime = String(imagem.mimeType || imagem.mime_type || '').toLowerCase();
  const dados = String(imagem.data || '').replace(/^data:[^;]+;base64,/, '').replace(/\s/g, '');
  if (!['image/jpeg', 'image/png', 'image/webp'].includes(mime)) return null;
  if (!dados || dados.length > LIMITE_IMAGEM_B64) return null;
  if (!/^[A-Za-z0-9+/=]+$/.test(dados)) return null;
  return { mime, dados };
}

const SCHEMA_NOTINHA = {
  type: 'object',
  properties: {
    identificador_notinha: { type: 'string' },
    titulo_sugerido: { type: 'string' },
    data: { type: ['string', 'null'] },
    pacotes: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          tamanho: { type: 'integer', enum: [34, 36, 38, 40, 42, 44, 46, 48] },
          pecas: { type: 'integer', minimum: 1, maximum: 5000 }
        },
        required: ['tamanho', 'pecas']
      }
    },
    texto_lido: { type: 'string' },
    avisos: { type: 'array', items: { type: 'string' } }
  },
  required: ['pacotes', 'avisos']
};

const SCHEMA_QUADRO = {
  type: 'object',
  properties: {
    linhas: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          nome: { type: 'string' },
          pecas: { type: 'integer', minimum: 0, maximum: 100000 }
        },
        required: ['nome', 'pecas']
      }
    },
    total_lido: { type: ['integer', 'null'] },
    bate_com_aplicativo: { type: ['boolean', 'null'] },
    diferenca: { type: ['integer', 'null'] },
    resumo: { type: 'string' },
    avisos: { type: 'array', items: { type: 'string' } }
  },
  required: ['linhas', 'resumo', 'avisos']
};

const SCHEMA_AJUDA = {
  type: 'object',
  properties: {
    resposta: { type: 'string' },
    parece_notinha: { type: 'boolean' },
    notinha: {
      type: ['object', 'null'],
      properties: {
        identificador_notinha: { type: 'string' },
        titulo_sugerido: { type: 'string' },
        data: { type: ['string', 'null'] },
        pacotes: {
          type: 'array',
          items: {
            type: 'object',
            properties: {
              tamanho: { type: 'integer' },
              pecas: { type: 'integer' }
            },
            required: ['tamanho', 'pecas']
          }
        },
        texto_lido: { type: 'string' },
        avisos: { type: 'array', items: { type: 'string' } }
      },
      required: ['identificador_notinha', 'titulo_sugerido', 'data', 'pacotes', 'texto_lido', 'avisos']
    }
  },
  required: ['resposta', 'parece_notinha', 'notinha']
};

const SCHEMA_ORGANIZACAO = {
  type: 'object',
  properties: {
    resumo: { type: 'string' },
    ordem_sugerida: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          titulo: { type: 'string' },
          status_sugerido: { type: 'string', enum: ['andamento', 'proximo', 'finalizado'] },
          motivo: { type: 'string' }
        },
        required: ['titulo', 'status_sugerido', 'motivo']
      }
    },
    meta: { type: 'string' },
    proximos_passos: { type: 'array', items: { type: 'string' } },
    avisos: { type: 'array', items: { type: 'string' } }
  },
  required: ['resumo', 'ordem_sugerida', 'meta', 'proximos_passos', 'avisos']
};


// Contexto autoritativo montado no servidor a partir de dados buscados com
// o token da própria pessoa. Matriz:
// - João Administrador: tudo (produção, próprio ganho, folha, auditoria à parte).
// - Patrões: produção + salários/pagamento individual da equipe, sem auditoria.
// - Gerente/costureiro: produção + só o próprio ganho/pagamento individual.
// - Auxiliar: produção/peças/meta + própria diária/semana; nunca bônus nem
//   salário de costureiro (nem busca cut_bonus).
// Pix entra só como pix_cadastrado sim/não. IDs internos e quem pagou (UUID)
// não vão ao Gemini.
function montarContextoServidor(dados) {
  const d = dados || {};
  const perfil = d.perfil || {};
  const ehDono = !!d.ehDono;
  const categoria = perfil.category || '';
  const podePatroes = ehDono || categoria === 'patroes';
  const ehAuxiliar = categoria === 'auxiliar' && !ehDono;
  const semanas = Array.isArray(d.weeks) ? d.weeks : [];
  const mesmaInfo = (w, info) => !!w && !!info && w.year === info.year
    && w.month === info.month && w.week_no === info.week_no;
  const semanaAtual = semanas.find(w => mesmaInfo(w, d.semanaAtualInfo)) || null;
  const semanaProxima = semanas.find(w => mesmaInfo(w, d.proximaInfo)) || null;
  const rotuloStatus = { andamento: 'Em andamento', proximo: 'Próximo da fila', finalizado: 'Finalizado' };
  const pacotesPorCorte = {};
  for (const pk of (Array.isArray(d.packages) ? d.packages : [])) {
    (pacotesPorCorte[pk.cut_id] = pacotesPorCorte[pk.cut_id] || []).push(pk);
  }
  const bonusPorCorte = {};
  if (!ehAuxiliar) for (const b of (Array.isArray(d.bonus) ? d.bonus : [])) bonusPorCorte[b.cut_id] = b;
  const faltaPorCorte = {};
  if (!ehAuxiliar && categoria !== 'patroes') {
    for (const a of (Array.isArray(d.ausencias) ? d.ausencias : [])) faltaPorCorte[a.cut_id] = a;
  }
  const pagamentoEquipe = {};
  for (const pg of (Array.isArray(d.pagamentosEquipe) ? d.pagamentosEquipe : [])) {
    pagamentoEquipe[pg.cut_id] = pg;
  }
  const meuPorCorte = {};
  const meuPagamento = d.meuPagamento && typeof d.meuPagamento === 'object' ? d.meuPagamento : null;
  if (meuPagamento && Array.isArray(meuPagamento.cortes)) {
    for (const c of meuPagamento.cortes) meuPorCorte[c.cut_id] = c;
  }
  const folhaCortes = {};
  if (podePatroes && d.folha && Array.isArray(d.folha.cuts)) {
    for (const c of d.folha.cuts) folhaCortes[c.cut_id] = c;
  }
  const cortes = (Array.isArray(d.cuts) ? d.cuts : []).slice(0, 160);
  const semanaDoCorte = c => semanas.find(w => w.id === c.week_id) || null;
  const descreverCorte = (c, posicao) => {
    const pks = (pacotesPorCorte[c.id] || []).slice().sort((a, b) => a.size - b.size);
    const selecionadas = pks.filter(x => x.selected).reduce((t, x) => t + Number(x.qty || 0), 0);
    const totais = pks.reduce((t, x) => t + Number(x.qty || 0), 0);
    const semana = semanaDoCorte(c);
    const pg = pagamentoEquipe[c.id] || {};
    const folha = folhaCortes[c.id] || null;
    const saida = {
      posicao: posicao || null,
      titulo: String(c.title || '').slice(0, 120),
      identificador_notinha: c.note_identifier ? String(c.note_identifier).slice(0, 60) : null,
      nome_do_modelo: c.model_name ? String(c.model_name).slice(0, 80) : null,
      numero_do_modelo_na_semana: Number(c.model_sequence) || null,
      codigo_corte: (() => {
        const m = String(c.title || '').match(/\b([A-Z]{3}(?:[A-Z]{3})?[1-5]-\d{3})\b/);
        return [c.note_identifier ? String(c.note_identifier).slice(0, 60) : '',
          m ? m[1] : ''].filter(Boolean).join(' · ') || null;
      })(),
      semana: semana ? rotuloSemanaServidor(semana) : '',
      quando: semanaAtual && c.week_id === semanaAtual.id ? 'semana atual'
        : semanaProxima && c.week_id === semanaProxima.id ? 'próxima semana' : 'histórico',
      status: rotuloStatus[c.status] || c.status || 'Em andamento',
      sugerido_pelo_patrao: !!c.suggested_by_patroes,
      sugerido_por: c.suggested_by_patroes
        ? String(c.suggested_by_name || 'Patrões').slice(0, 80) : null,
      posicao_escolhida_ao_sugerir: c.suggested_by_patroes
        ? (Number(c.suggested_queue_position) || null) : null,
      pecas_selecionadas: selecionadas,
      pecas_totais: totais,
      resto: totais - selecionadas,
      pacotes: pks.map(x => ({ tamanho: x.size, pecas: x.qty, selecionado: !!x.selected })),
      pagamento_equipe: folha
        ? (folha.paid ? 'pago para todos os elegíveis'
          : folha.partial_paid ? 'pago parcial (alguns funcionários já receberam)' : 'a receber')
        : (pg.paid ? 'pago' : 'a receber'),
      travado_por_pagamento: !!pg.locked,
      conferir_diferenca: !!pg.needs_review
    };
    if (!ehAuxiliar && bonusPorCorte[c.id]) {
      const b = bonusPorCorte[c.id];
      const falta = faltaPorCorte[c.id] || {};
      const faltaram = Number(falta.absent_count || 0);
      saida.bonus_por_peca = numeroServidor(b.bonus_per_piece);
      saida.pessoas_total_equipe = Number(b.people || 6);
      saida.faltaram = faltaram;
      saida.participantes = Math.max(1, Number(b.people || 6)
        - Math.min(faltaram, Math.max(0, Number(b.people || 6) - 1)));
      if (categoria !== 'patroes') saida.eu_faltei = !!falta.eu_faltei;
    }
    if (categoria !== 'patroes' && meuPorCorte[c.id]) {
      const meu = meuPorCorte[c.id];
      saida.meu_pagamento_individual = meu.paid ? 'pago para mim'
        : c.status === 'proximo' ? 'próximo da fila, ainda não pagável' : 'falta eu receber';
      if (!ehAuxiliar) saida.meu_valor_neste_corte = numeroServidor(meu.valor);
      if (meu.paid_at) saida.meu_pago_em = meu.paid_at;
    }
    return saida;
  };
  const cortesAtuais = semanaAtual
    ? cortes.filter(c => c.week_id === semanaAtual.id)
        .sort((a, b) => String(a.created_at || '').localeCompare(String(b.created_at || '')))
    : [];
  const cortesProxima = semanaProxima
    ? cortes.filter(c => c.week_id === semanaProxima.id) : [];
  const pecasStatus = status => cortesAtuais
    .filter(c => c.status === status)
    .reduce((t, c) => t + (pacotesPorCorte[c.id] || [])
      .filter(x => x.selected).reduce((u, x) => u + Number(x.qty || 0), 0), 0);
  const finalizadas = pecasStatus('finalizado');
  const andamento = pecasStatus('andamento');
  const fila = pecasStatus('proximo');
  const meta = semanaAtual && semanaAtual.goal ? Number(semanaAtual.goal) : null;
  const ctx = {
    fonte: 'servidor, com o login da própria pessoa; contexto da tela ignorado',
    quem_pergunta: {
      nome: String(perfil.full_name || '').slice(0, 80),
      cargo: rotuloCategoriaServidor(categoria, ehDono),
      categoria: ehDono ? 'administrador' : categoria,
      pix_cadastrado: categoria === 'patroes' && !ehDono ? null : !!d.pixCadastrado,
      pix_observacao: categoria === 'patroes' && !ehDono
        ? 'Patrões não colocam Pix próprio; copiam o dos funcionários em Funcionários/ficha.'
        : 'Número do Pix nunca vai à IA; ver/copiar só na Conta ou em Funcionários/ficha.'
    },
    semana_atual: semanaAtual ? rotuloSemanaServidor(semanaAtual)
      : rotuloSemanaServidor(d.semanaAtualInfo),
    proxima_semana: rotuloSemanaServidor(d.proximaInfo),
    regra_semana: 'Semana de produção de segunda a sábado, ancorada na segunda-feira; sábado em outro mês mostra os dois meses, como Semana 4 DEZ/JAN. Domingo já abre a semana seguinte.',
    regra_meta: 'Finalizado é parte firme da meta; em andamento ainda não terminou e a meta só bate com finalizadas. Próximo da fila não conta.',
    regra_sugestao_patroes: 'Corte com sugerido_pelo_patrao=true foi sugerido pelos Patrões e entrou em Próximo da fila na posição escolhida; o selo continua como origem mesmo depois que o gerente de produção ou João mover para Em andamento/Finalizado. Patrões não colocam corte em Em andamento nem Finalizado; quem organiza é o gerente de produção ou João. Próximo da fila não conta para a meta e ainda não é pagável.',
    meta_semanal: meta,
    pecas_finalizadas: finalizadas,
    pecas_em_andamento: andamento,
    pecas_proximo_fila_nao_contam_meta: fila,
    total_pecas_selecionadas: finalizadas + andamento + fila,
    total_pecas_contando_meta: finalizadas + andamento,
    meta_batida: !!meta && finalizadas >= meta,
    falta_para_meta: meta ? Math.max(0, meta - finalizadas) : null,
    falta_com_andamento: meta ? Math.max(0, meta - finalizadas - andamento) : null,
    passou_da_meta: meta ? Math.max(0, finalizadas - meta) : null,
    cortes: cortesAtuais.map((c, i) => descreverCorte(c, i + 1)),
    cortes_proxima_semana: cortesProxima.map((c, i) => descreverCorte(c, i + 1)),
    historico_semanas: semanas.slice(0, 12).map(w => {
      const daSemana = cortes.filter(c => c.week_id === w.id);
      const pecas = status => daSemana
        .filter(c => !status || c.status === status)
        .reduce((t, c) => t + (pacotesPorCorte[c.id] || [])
          .filter(x => x.selected).reduce((u, x) => u + Number(x.qty || 0), 0), 0);
      return {
        semana: rotuloSemanaServidor(w),
        meta: w.goal || null, fechada: !!w.closed, travada: !!w.locked,
        pecas_selecionadas: pecas(null),
        pecas_finalizadas: pecas('finalizado'),
        pecas_em_andamento: pecas('andamento'),
        cortes: daSemana.map(c => String(c.title || '').slice(0, 120))
      };
    })
  };
  ctx.total_pecas_cortes = ctx.cortes.reduce((t, c) => t + c.pecas_totais, 0);
  ctx.resto_pecas = ctx.total_pecas_cortes - ctx.total_pecas_selecionadas;

  const ajustes = d.settings && typeof d.settings === 'object' ? d.settings : null;
  if (categoria !== 'patroes' || ehDono) {
    const payType = meuPagamento && meuPagamento.pay_type
      || (ajustes && ajustes.pay_type)
      || (ehAuxiliar ? 'diaria' : 'peca');
    ctx.meu_tipo_pagamento = payType;
    if (ehAuxiliar) {
      const valor = payType === 'semana'
        ? numeroServidor(ajustes && ajustes.weekly_value)
        : numeroServidor(ajustes && ajustes.daily_value) * 6;
      ctx.meu_valor_diaria = payType === 'diaria'
        ? numeroServidor(ajustes && ajustes.daily_value) : null;
      ctx.meu_valor_semana = payType === 'semana'
        ? numeroServidor(ajustes && ajustes.weekly_value) : null;
      ctx.meu_ganho_semana = numeroServidor(
        meuPagamento && meuPagamento.valor_diaria_semana !== undefined
          ? meuPagamento.valor_diaria_semana : valor);
      ctx.minha_diaria_semana = {
        valor: ctx.meu_ganho_semana,
        paga: !!(meuPagamento && meuPagamento.diaria_paga),
        falta: meuPagamento && meuPagamento.diaria_paga ? 0 : ctx.meu_ganho_semana
      };
    } else {
      if (ajustes) {
        if (payType === 'peca') {
          ctx.meu_valor_por_peca = ajustes.piece_value === null
            || ajustes.piece_value === undefined
            ? 0.40 : numeroServidor(ajustes.piece_value);
          ctx.valor_peca_salvo = ajustes.piece_value !== null
            && ajustes.piece_value !== undefined;
        }
        if (payType === 'diaria') ctx.meu_valor_diaria = numeroServidor(ajustes.daily_value);
        if (payType === 'semana') ctx.meu_valor_semana = numeroServidor(ajustes.weekly_value);
      }
      if (meuPagamento) {
        const recebido = numeroServidor(meuPagamento.recebido_cortes);
        const falta = numeroServidor(meuPagamento.falta_cortes);
        const filaValor = (Array.isArray(meuPagamento.cortes) ? meuPagamento.cortes : [])
          .filter(c => c.status === 'proximo' && !c.paid)
          .reduce((t, c) => t + Number(c.valor || 0), 0);
        ctx.meu_recebido_cortes = recebido;
        ctx.meu_falta_receber_cortes = falta;
        ctx.meu_proximo_fila_nao_pagavel = numeroServidor(filaValor);
        ctx.meus_cortes_pagamento = (Array.isArray(meuPagamento.cortes)
          ? meuPagamento.cortes : []).map(c => ({
            titulo: String(c.title || '').slice(0, 120),
            status: rotuloStatus[c.status] || c.status,
            meu_pagamento: c.paid ? 'pago para mim'
              : c.status === 'proximo' ? 'próximo da fila, ainda não pagável'
              : 'falta eu receber',
            meu_valor: numeroServidor(c.valor),
            pago_em: c.paid_at || null
          }));
        const diariaValor = numeroServidor(meuPagamento.valor_diaria_semana);
        ctx.minha_diaria_semana = {
          valor: diariaValor,
          paga: !!meuPagamento.diaria_paga,
          falta: meuPagamento.diaria_paga ? 0 : diariaValor
        };
        ctx.meu_ganho_semana = numeroServidor(recebido + falta + filaValor + diariaValor);
        ctx.meu_devendo_faltando_total = numeroServidor(falta
          + (meuPagamento.diaria_paga ? 0 : diariaValor));
      }
      ctx.bonus_por_corte = ctx.cortes
        .filter(c => c.bonus_por_peca !== undefined)
        .map(c => ({
          titulo: c.titulo, status: c.status,
          sugerido_pelo_patrao: !!c.sugerido_pelo_patrao,
          sugerido_por: c.sugerido_por || null,
          bonus_por_peca: c.bonus_por_peca,
          pessoas_total_equipe: c.pessoas_total_equipe,
          participantes: c.participantes, faltaram: c.faltaram,
          eu_faltei: !!c.eu_faltei,
          meu_valor_neste_corte: c.meu_valor_neste_corte ?? null,
          pagamento_equipe: c.pagamento_equipe,
          meu_pagamento_individual: c.meu_pagamento_individual || null
        }));
    }
  }

  if (podePatroes && d.folha && Array.isArray(d.folha.people)) {
    ctx.pagamento_equipe = {
      observacao: 'Pagamento individual por funcionário: marcar um não marca os outros. Pix de ninguém entra aqui.',
      cortes: (Array.isArray(d.folha.cuts) ? d.folha.cuts : [])
        .filter(x => !semanaAtual || x.week_id === semanaAtual.id)
        .map(x => ({
          titulo: String(x.title || '').slice(0, 120),
          status: rotuloStatus[x.status] || x.status,
          pecas: x.pecas,
          total_equipe: numeroServidor(x.total_equipe),
          recebido_equipe: numeroServidor(x.recebido_equipe),
          falta_equipe: numeroServidor(x.falta_equipe),
          funcionarios_pagos: Number(x.paid_people || 0),
          funcionarios_elegiveis: Number(x.eligible_people || 0),
          pagamento: x.paid ? 'pago para todos os elegíveis'
            : x.partial_paid ? 'pago parcial' : 'a receber',
          confirmado_por: x.paid_by_name || null,
          pago_em: x.paid_at || null,
          travado: !!x.locked, conferir_diferenca: !!x.needs_review
        })),
      salarios_equipe: d.folha.people.map(x => ({
        nome: String(x.full_name || '').slice(0, 80),
        categoria: x.administrador ? 'Administrador' : rotuloCategoriaServidor(x.category, false),
        forma_pagamento: x.pay_type,
        valor_por_peca: numeroServidor(x.piece_value ?? 0.40),
        valor_diaria: numeroServidor(x.daily_value),
        valor_semana: numeroServidor(x.weekly_value),
        ganho_cortes: numeroServidor(x.ganho_cortes),
        recebido_cortes: numeroServidor(x.recebido_cortes),
        falta_cortes: numeroServidor(x.falta_cortes),
        devendo_faltando_total: numeroServidor(x.falta_total),
        cortes_pagos: (x.cortes_detalhe || []).filter(c => c.paid)
          .map(c => String(c.title || '').slice(0, 120)),
        cortes_faltando: (x.cortes_detalhe || [])
          .filter(c => !c.paid && c.status !== 'proximo')
          .map(c => String(c.title || '').slice(0, 120)),
        cortes_proximo_fila_nao_pagavel: (x.cortes_detalhe || [])
          .filter(c => !c.paid && c.status === 'proximo')
          .map(c => String(c.title || '').slice(0, 120)),
        diaria_semana_separada: numeroServidor(x.valor_diaria_semana),
        diaria_semana_paga: !!x.diaria_paga,
        falta_diaria_semana: numeroServidor(x.falta_diaria),
        ganho_semana: numeroServidor(x.ganho_semana)
      })),
      diaria_semana_total_separada: numeroServidor(d.folha.diaria_semana_total)
    };
  }

  // v109: diária/hora extra do auxiliar — gerente, Patrões e João veem
  // todos; auxiliar só a própria; costureiro nada disso. Sem Pix.
  const horasExtras = d.horasExtras && Array.isArray(d.horasExtras.people)
    ? d.horasExtras.people : [];
  const descreverHoraExtra = x => ({
    nome: String(x.full_name || '').slice(0, 80),
    valor_diaria: numeroServidor(x.daily_value),
    valor_semana: numeroServidor(x.weekly_value),
    valor_hora_extra: x.overtime_hour_value === null
      || x.overtime_hour_value === undefined
      ? null : numeroServidor(x.overtime_hour_value),
    minutos_hora_extra_semana: Number(x.overtime_minutes || 0),
    valor_hora_extra_semana: numeroServidor(x.overtime_amount),
    total_semana_diaria_mais_hora_extra: numeroServidor(x.week_amount),
    verificadas_pelo_gerente: x.verified_at
      ? { gerente: String(x.verified_by_name || '').slice(0, 80),
          quando: x.verified_at }
      : null,
    dias: (Array.isArray(x.entries) ? x.entries : [])
      .filter(e => e.enabled || e.saturday_period)
      .map(e => ({
        dia: ['', 'segunda', 'terça', 'quarta', 'quinta', 'sexta', 'sábado'][Number(e.weekday)] || '',
        de: e.start_time || null, ate: e.end_time || null,
        sabado: e.saturday_period === 'meio' ? 'meio período (metade da diária)'
          : e.saturday_period === 'inteiro' ? 'dia inteiro'
          : e.saturday_period === 'nao' ? 'não trabalhou' : null
      }))
  });
  if (ehAuxiliar) {
    const minha = horasExtras.find(x => x && x.user_id === d.meuId)
      || horasExtras[0];
    if (minha) ctx.minha_hora_extra = descreverHoraExtra(minha);
  } else if (ehDono || categoria === 'gerente' || categoria === 'patroes') {
    if (horasExtras.length) {
      ctx.auxiliares_diaria_hora_extra = horasExtras.map(descreverHoraExtra);
      ctx.regra_hora_extra_auxiliar = 'Auxiliar recebe por diária e hora extra depois das 17:30 (valor por hora colocado pelos Patrões, minutos proporcionais). Gerente de produção verifica as horas com o certo; Patrões veem a verificação no pagamento. Sábado meio período vale metade da diária. Gerente não vê salário nem bônus de costureiro.';
    }
  }
  const conversa = Array.isArray(d.conversa) ? d.conversa : [];
  ctx.conversa_recente = conversa.slice(-6).map(x => ({
    quem: x && x.quem === 'pessoa' ? 'pessoa' : 'smart_jeans',
    texto: redigirPixTexto(String((x && x.texto) || '')).slice(0, 300)
  })).filter(x => x.texto);
  return ctx;
}

async function pedirSupabase(req, caminho, opcoes) {
  const token = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
  if (!token) return null;
  try {
    const r = await fetch(SUPABASE_URL + caminho, {
      signal: AbortSignal.timeout(8000),
      headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token,
        'Content-Type': 'application/json' },
      ...(opcoes || {})
    });
    return r.ok ? await r.json() : null;
  } catch (e) { return null; }
}
async function buscarPixCadastrado(req, sessao) {
  // Só existência: nunca seleciona pix_cnpj.
  const linhas = await pedirSupabase(req,
    '/rest/v1/pix_keys?select=user_id&user_id=eq.'
    + encodeURIComponent(sessao.user.id) + '&limit=1');
  return Array.isArray(linhas) && linhas.length > 0;
}
async function buscarContextoServidor(req, sessao, corpo) {
  const perfil = sessao.perfil || {};
  const categoria = perfil.category || '';
  const ehDono = !!sessao.ehDono;
  const podePatroes = ehDono || categoria === 'patroes';
  const ehAuxiliar = categoria === 'auxiliar' && !ehDono;
  const conversa = corpo && corpo.contexto && Array.isArray(corpo.contexto.conversa_recente)
    ? corpo.contexto.conversa_recente : [];
  const [atual, proxima, weeks, settingsLinhas, pixCadastrado] = await Promise.all([
    pedirSupabase(req, '/rest/v1/rpc/semana_atual', { method: 'POST', body: '{}' }),
    pedirSupabase(req, '/rest/v1/rpc/proxima_semana_info', { method: 'POST', body: '{}' }),
    pedirSupabase(req, '/rest/v1/weeks?select=id,year,month,week_no,goal,closed,locked'
      + '&order=year.desc,month.desc,week_no.desc&limit=24'),
    pedirSupabase(req, '/rest/v1/private_settings?select=pay_type,piece_value,daily_value,weekly_value'
      + '&user_id=eq.' + encodeURIComponent(sessao.user.id) + '&limit=1'),
    buscarPixCadastrado(req, sessao)
  ]);
  const semanaAtualInfo = Array.isArray(atual) ? atual[0] : atual;
  const proximaInfo = Array.isArray(proxima) ? proxima[0] : proxima;
  const listaSemanas = Array.isArray(weeks) ? weeks : [];
  const mesmaInfo = (w, info) => !!w && !!info && w.year === info.year
    && w.month === info.month && w.week_no === info.week_no;
  const semanaAtual = listaSemanas.find(w => mesmaInfo(w, semanaAtualInfo)) || null;
  const semanaProxima = listaSemanas.find(w => mesmaInfo(w, proximaInfo)) || null;
  const idsSemanas = [semanaAtual && semanaAtual.id, semanaProxima && semanaProxima.id]
    .filter(Boolean);
  const camposCorte = 'id,week_id,title,note_identifier,model_name,model_sequence,status,ordem,created_at,cut_date,'
    + 'suggested_by_patroes,suggested_by_name,suggested_queue_position';
  const camposCorteV106 = 'id,week_id,title,status,ordem,created_at,cut_date,'
    + 'suggested_by_patroes,suggested_by_name,suggested_queue_position';
  const camposCorteAntigos = 'id,week_id,title,status,ordem,created_at,cut_date';
  const buscarCortesIA = async sufixo => {
    let r = await pedirSupabase(req, '/rest/v1/cuts?select=' + camposCorte + sufixo);
    if (r === null) {
      r = await pedirSupabase(req, '/rest/v1/cuts?select=' + camposCorteV106 + sufixo);
    }
    if (r === null) {
      r = await pedirSupabase(req, '/rest/v1/cuts?select=' + camposCorteAntigos + sufixo);
    }
    return r;
  };
  const [cortesSemana, cortesRecentes, pagamentosEquipe] = await Promise.all([
    idsSemanas.length
      ? buscarCortesIA('&week_id=in.(' + idsSemanas.join(',') + ')&order=created_at.asc&limit=200')
      : Promise.resolve([]),
    buscarCortesIA('&order=created_at.desc&limit=120'),
    pedirSupabase(req, '/rest/v1/cut_payments?select=cut_id,paid,locked,needs_review,paid_at'
      + '&order=updated_at.desc&limit=500')
  ]);
  const mapaCortes = new Map();
  for (const c of [...(Array.isArray(cortesSemana) ? cortesSemana : []),
                   ...(Array.isArray(cortesRecentes) ? cortesRecentes : [])]) {
    if (c && c.id && !mapaCortes.has(c.id)) mapaCortes.set(c.id, c);
  }
  const cuts = [...mapaCortes.values()];
  const idsCortes = cuts.map(c => c.id);
  const [packages, bonus, ausencias, meuPagamento, folha, horasExtras] = await Promise.all([
    idsCortes.length
      ? pedirSupabase(req, '/rest/v1/packages?select=cut_id,size,qty,selected'
          + '&cut_id=in.(' + idsCortes.join(',') + ')&limit=5000')
      : Promise.resolve([]),
    ehAuxiliar ? Promise.resolve([])
      : pedirSupabase(req, '/rest/v1/cut_bonus?select=cut_id,bonus_per_piece,people'
          + '&order=updated_at.desc&limit=500'),
    (ehAuxiliar || categoria === 'patroes') ? Promise.resolve([])
      : pedirSupabase(req, '/rest/v1/rpc/cut_absence_summary',
          { method: 'POST', body: '{}' }),
    (semanaAtual && categoria !== 'patroes')
      ? pedirSupabase(req, '/rest/v1/rpc/my_payment_status',
          { method: 'POST', body: JSON.stringify({ p_week_id: semanaAtual.id }) })
      : Promise.resolve(null),
    (semanaAtual && podePatroes)
      ? pedirSupabase(req, '/rest/v1/rpc/patroes_payroll',
          { method: 'POST', body: JSON.stringify({ p_week_id: semanaAtual.id }) })
      : Promise.resolve(null),
    // v109: servidor/RLS decide quem vê diária/hora extra de auxiliar
    // (próprio, gerente, Patrões, João). Costureiro recebe lista vazia.
    semanaAtual
      ? pedirSupabase(req, '/rest/v1/rpc/auxiliar_overtime',
          { method: 'POST', body: JSON.stringify({ p_week_id: semanaAtual.id }) })
      : Promise.resolve(null)
  ]);
  return montarContextoServidor({
    perfil, ehDono, pixCadastrado,
    settings: Array.isArray(settingsLinhas) ? settingsLinhas[0] : null,
    semanaAtualInfo, proximaInfo, weeks: listaSemanas, cuts,
    packages: Array.isArray(packages) ? packages : [],
    bonus: Array.isArray(bonus) ? bonus : [],
    ausencias: Array.isArray(ausencias) ? ausencias : [],
    pagamentosEquipe: Array.isArray(pagamentosEquipe) ? pagamentosEquipe : [],
    meuPagamento, folha, conversa, horasExtras, meuId: sessao.user.id
  });
}

function limparContextoPorCategoria(contexto, categoria, ehDono) {
  // Servidor decide pela categoria autenticada. Contexto vem do servidor;
  // esta limpeza é a segunda trava antes do Gemini.
  // Administrador tem todas as funções. Patrões e administrador veem salários/bônus da equipe
  // para pagar; auxiliar nunca leva bônus/salário de costureiro, e gerente
  // ou costureiro comum nunca levam salário de outra pessoa.
  // Auditoria/configuração do administrador NUNCA vem da tela (nem para o administrador):
  // o servidor busca no banco com a conta autenticada, e só para o administrador.
  if (!contexto || typeof contexto !== 'object') return contexto;
  const limpar = valor => {
    if (Array.isArray(valor)) return valor.map(limpar);
    if (!valor || typeof valor !== 'object') return valor;
    const saida = {};
    const podePatroes = ehDono || categoria === 'patroes';
    for (const [chave, v] of Object.entries(valor)) {
      if (/auditoria|audit_log|historico_alterac|configurac.*(administrador|dono)|antes_depois/i.test(chave)) continue;
      if (chave !== 'pix_cadastrado' && /pix|cnpj/i.test(chave)) continue;
      if (!podePatroes
          && /pagamento_equipe|salarios_equipe|salario|total_equipe/i.test(chave)) continue;
      if (categoria === 'auxiliar'
          && /bonus|pre_total|ganho_base|valor_por_peca|valor_peca/i.test(chave)) continue;
      if (categoria === 'costureiro' && !ehDono
          && /auxiliares_diaria_hora_extra|minha_hora_extra/i.test(chave)) continue;
      if (categoria === 'patroes' && !ehDono && /meu_ganho|meu_valor/i.test(chave)) continue;
      saida[chave] = limpar(v);
    }
    return saida;
  };
  return limpar(contexto);
}

// Só o administrador: busca auditoria + configuração atual que ELE já pode ver
// (RLS audit_log_select = is_owner; owner_profiles idem), com o token dele.
// Minimiza antes da IA: sem email/foto. Valor de salário/bônus editado
// fica, porque só o administrador lê a auditoria e ele pode ver esses valores.
function limparPrivadoAuditoria(valor, profundidade) {
  if (profundidade > 4) return undefined;
  if (Array.isArray(valor)) return valor.slice(0, 30).map(v => limparPrivadoAuditoria(v, profundidade + 1));
  if (valor && typeof valor === 'object') {
    const saida = {};
    for (const [chave, v] of Object.entries(valor).slice(0, 30)) {
      if (/email|senha|password|token|foto|photo|telefone|phone|cpf|endereco|address/i.test(chave)) continue;
      const limpo = limparPrivadoAuditoria(v, profundidade + 1);
      if (limpo !== undefined) saida[chave] = limpo;
    }
    return saida;
  }
  if (typeof valor === 'string') return valor.slice(0, 300);
  return valor;
}
async function buscarDadosDono(req) {
  const token = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '').trim();
  if (!token) return null;
  const cab = { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' };
  const pedir = async (url, opcoes) => {
    try {
      const r = await fetch(url, { signal: AbortSignal.timeout(6000), headers: cab, ...(opcoes || {}) });
      return r.ok ? await r.json() : null;
    } catch (e) { return null; }
  };
  const [auditoria, usuarios, ajustes, notificacoes] = await Promise.all([
    pedir(SUPABASE_URL + '/rest/v1/audit_log?select=actor_name,action,entity_type,summary,before_data,after_data,created_at&order=created_at.desc&limit=60'),
    pedir(SUPABASE_URL + '/rest/v1/rpc/owner_profiles', { method: 'POST', body: '{}' }),
    pedir(SUPABASE_URL + '/rest/v1/app_settings?select=bonus_per_piece,people,updated_at&id=eq.1'),
    // Sininho do próprio administrador (RLS: cada um só lê o seu; o dos outros
    // continua privado, nem o administrador lê notificação alheia).
    pedir(SUPABASE_URL + '/rest/v1/notifications?select=kind,title,read_at,created_at&order=created_at.desc&limit=30')
  ]);
  if (!Array.isArray(auditoria) && !Array.isArray(usuarios)) return null;
  return {
    auditoria_recente: (Array.isArray(auditoria) ? auditoria : []).map(x => ({
      quando: x.created_at, quem: String(x.actor_name || 'Sistema').slice(0, 80),
      acao: x.action, tipo: x.entity_type,
      resumo: textoAdministrador(String(x.summary || '').slice(0, 300)),
      antes: limparPrivadoAuditoria(x.before_data || {}, 0),
      depois: limparPrivadoAuditoria(x.after_data || {}, 0)
    })),
    usuarios_configuracao: (Array.isArray(usuarios) ? usuarios : []).slice(0, 80).map(u => ({
      nome: String(u.full_name || '').slice(0, 80), status: u.status,
      categoria: String(u.email || '').toLowerCase() === OWNER_EMAIL ? 'Administrador' : (u.category || 'sem categoria'), termos_aceitos: !!u.termos_aceitos, conta_teste: !!u.is_test // v110: só contexto do João
    })),
    resumo_usuarios: (() => {
      const lista = Array.isArray(usuarios) ? usuarios : [];
      const contar = f => lista.filter(f).length;
      const porCategoria = {};
      for (const u of lista) {
        const c = u.category || 'sem categoria';
        porCategoria[c] = (porCategoria[c] || 0) + 1;
      }
      return {
        total: lista.length,
        aprovados: contar(u => u.status === 'approved'),
        aguardando_aprovacao: contar(u => u.status === 'pending'),
        bloqueados: contar(u => u.status === 'blocked'),
        por_categoria: porCategoria,
        termos_aceitos: contar(u => !!u.termos_aceitos),
        termos_nao_aceitos: contar(u => !u.termos_aceitos)
      };
    })(),
    notificacoes_do_administrador: {
      recentes: (Array.isArray(notificacoes) ? notificacoes : []).map(n => ({
        quando: n.created_at, tipo: n.kind,
        titulo: textoAdministrador(String(n.title || '').slice(0, 160)), lida: !!n.read_at
      })),
      nao_lidas_nas_recentes: (Array.isArray(notificacoes) ? notificacoes : [])
        .filter(n => !n.read_at).length,
      observacao: 'Só as notificações do próprio administrador; o sininho de outra pessoa é privado.'
    },
    bonus_padrao: Array.isArray(ajustes) && ajustes[0]
      ? { bonus_por_peca: ajustes[0].bonus_per_piece, pessoas: ajustes[0].people } : null,
    retencao_auditoria_dias: 180
  };
}

function montarPedido(acao, corpo, perfil, extra) {
  const ehDono = !!(extra && extra.ehDono);
  // Só contexto do servidor entra. Da tela, no máximo a conversa recente
  // (redigida); salário/auditoria/Pix forjados na tela são ignorados.
  const bruto = extra && extra.contextoServidor
    ? extra.contextoServidor
    : { quem_pergunta: {
          nome: String((perfil && perfil.full_name) || '').slice(0, 80),
          cargo: rotuloCategoriaServidor(perfil && perfil.category, ehDono),
          categoria: ehDono ? 'administrador' : (perfil && perfil.category) || '',
          pix_cadastrado: null },
        conversa_recente: corpo && corpo.contexto
          && Array.isArray(corpo.contexto.conversa_recente)
          ? corpo.contexto.conversa_recente.slice(-6).map(x => ({
              quem: x && x.quem === 'pessoa' ? 'pessoa' : 'smart_jeans',
              texto: redigirPixTexto(String((x && x.texto) || '')).slice(0, 300) }))
          : [],
        observacao: 'Dados de produção não carregaram no servidor agora; não invente número.' };
  const contexto = limparContextoPorCategoria(
    limparContexto(bruto, 0), perfil.category, ehDono);
  const contextoTxt = JSON.stringify(contexto).slice(0, LIMITE_TEXTO);
  const categoria = rotuloCategoriaServidor(perfil.category, ehDono);
  const nomePessoa = String((contexto.quem_pergunta && contexto.quem_pergunta.nome)
    || perfil.full_name || '').slice(0, 80);
  const identidade = 'Você fala com ' + (nomePessoa || 'funcionário aprovado')
    + ', cargo: ' + categoria + '. Reconheça essa pessoa pelo nome e cargo '
    + 'e responda com as informações dela conforme a matriz de privacidade. ';

  if (acao === 'notinha') {
    return {
      schema: SCHEMA_NOTINHA,
      prompt:
        'Você lê de 1 a 6 fotos de notinha de corte de confecção de jeans no Brasil (podem ser ângulos da mesma notinha ou notinhas do mesmo corte; não duplique pacote repetido nas fotos). ' +
        'Identifique CADA PACOTE separadamente, com tamanho par entre 34 e 48 e quantidade de peças do pacote. ' +
        'Tabela de tamanhos com quantidades embaixo: cada quantidade é um pacote daquele tamanho; ' +
        'segunda linha de quantidades é outro pacote de cada tamanho. ' +
        '"2 pacotes de 60 tam 38" vira dois pacotes tamanho 38 com 60 peças. ' +
        'Não invente número que não esteja legível: se uma linha estiver ilegível ou ambígua, ' +
        'não chute; explique em avisos. Ignore total geral, telefone, data e código que não seja pacote. ' +
        'identificador_notinha: o nome ou número escrito no TOPO da notinha (às vezes número, às vezes outro nome; pode mudar), exatamente como está escrito, senão vazio. titulo_sugerido: repita só esse identificador. NUNCA invente nem chute o nome do modelo (ex.: Calça flare): modelo quem informa é a pessoa no aplicativo, sempre perguntado. data: data da notinha em AAAA-MM-DD se legível, senão null. ' +
        'texto_lido: transcrição fiel do que conseguiu ler. Responda só no formato pedido.'
    };
  }
  if (acao === 'quadro') {
    return {
      schema: SCHEMA_QUADRO,
      prompt:
        'Você confere foto de quadro de giz de produção de confecção. Leia cada linha com nome do corte e peças, ' +
        'e o total escrito se houver. Não invente número ilegível; avise em avisos. ' +
        'Compare com os dados atuais do aplicativo abaixo: bate_com_aplicativo true se linhas e total conferem, ' +
        'false se algo difere, null se não deu para conferir. diferenca = total lido no quadro menos total do aplicativo, ' +
        'ou null. resumo curto em português dizendo se bateu e o que conferir. ' +
        'Dados atuais buscados no servidor com o login desta pessoa: ' + contextoTxt
    };
  }
  if (acao === 'organizacao') {
    return {
      schema: SCHEMA_ORGANIZACAO,
      prompt:
        'Você organiza a fila de produção de uma confecção de jeans. Com os cortes, status, peças selecionadas, ' +
        'resto, meta semanal e total abaixo, sugira a ordem da fila (um Em andamento, os demais Próximo da fila, ' +
        'Finalizado só quem já está finalizado ou sem resto), explique o motivo de cada posição em português simples, ' +
        'diga quanto falta ou passou da meta e os próximos passos práticos (ex.: passar resto, selecionar pacotes). ' +
        'É só sugestão para a pessoa conferir: não mande apagar nada, não invente corte nem número, ' +
        'não use ganho/valor privado de ninguém. Dados buscados no servidor: ' + contextoTxt
    };
  }
  const temFoto = Array.isArray(corpo.imagens) && corpo.imagens.length > 0;
  const pergunta = redigirPixTexto(String(corpo.pergunta || '').trim()
    || (temFoto ? 'Analise a(s) foto(s) que mandei.' : '')).slice(0, 2000);
  return {
    schema: SCHEMA_AJUDA,
    prompt:
      'Você é a Smart Jeans, assistente inteligente do aplicativo Smart Produções, de produção por peça em confecção de jeans. ' +
      identidade +
      (temFoto
        ? 'A pessoa mandou foto(s) no chat para analisar agora; a foto do chat não fica guardada no aplicativo. '
          + 'Se for máquina de confecção, identifique o que dá para ver, peça/problema visível e cuidados de segurança elétrica/mecânica, sem certificar conserto e mandando desligar da tomada antes de mexer. '
          + 'Se for notinha, leia pacotes, tamanhos pares 34 a 48 e peças sem inventar número ilegível. '
          + 'Se for tecido, corte ou defeito, descreva o que vê, causas prováveis e o que conferir na mão. '
          + 'Se a foto não mostrar o suficiente, diga o que falta ver em vez de chutar. '
          + 'Classifique parece_notinha=true somente se a foto parecer notinha de corte de confecção com pacotes/tamanhos/peças; nesse caso preencha notinha com identificador_notinha (nome ou número do TOPO da notinha, como está escrito, senão vazio; titulo_sugerido repete só esse identificador; NUNCA invente o nome do modelo, quem informa é a pessoa na conversa, tocando numa caixinha de modelo ou escrevendo), data AAAA-MM-DD ou null, pacotes separados (tamanho par 34 a 48, peças por pacote, sem duplicar ângulo da mesma notinha e sem inventar número ilegível), texto_lido fiel e avisos. Se não parecer notinha, parece_notinha=false e notinha=null. A resposta continua sendo a análise para a pessoa; não diga que lançou corte, porque lançar exige a pessoa conferir o resumo e tocar em OK na conversa do aplicativo. '
        : '') +
      'Pix: nunca diga, peça ou invente número de Pix/CNPJ. Só pode dizer se está cadastrado e orientar ver/copiar na Conta ou em Funcionários/ficha, conforme quem_pergunta. ' +
      'Responda perguntas diversas em português simples: produção, uso do aplicativo, contas e matemática, trabalho, ' +
      'organização do dia, dúvidas gerais e explicações do dia a dia. Não force assunto de produção quando a pergunta for de outro tema. ' +
      'Para pergunta sobre a produção/ganho/meta desta pessoa, use só os dados do servidor abaixo e contas que dá para conferir. ' +
      'Para dúvida geral, responda com conhecimento geral, explique de forma clara e, quando ajudar, mostre a conta ou um exemplo. ' +
      'Se não souber ou se a informação puder estar desatualizada, diga isso em vez de inventar. ' +
      'Em saúde, direito ou dinheiro, dê só orientação geral e recomende profissional da área para decisão importante. ' +
      'Quando a pergunta for simulação ou conta (ex.: "se eu fizer mais 354 peças", chegar a um total, terminar um pacote, ' +
      'quanto falta para a meta, quanto ganha a mais), CALCULE com os dados: mostre total atual, peças a mais ou a menos, ' +
      'novo total, quanto falta ou passa da meta e ganho estimado. Ganho por peça = peças × meu_valor_por_peca; ' +
      'bônus dividido = peças × bonus_por_peca do corte ÷ pessoas, somado ao ganho base. ' +
      'Se a simulação não disser de qual corte são as peças extras, use o bônus do corte Em andamento; ' +
      'se não houver, use a média do bônus dividido atual e diga essa suposição em uma frase. ' +
      'Se meu_valor_por_peca estiver null, calcule peças e meta e peça o valor da peça para estimar o ganho; não invente esse valor. ' +
      'Se o pagamento for diária ou semana, diga que peça a mais não muda esse ganho. ' +
      'Não responda só com lista de pacotes quando a pessoa pediu simulação ou conta, e não diga que só responde pergunta pronta. ' +
      'Use conversa_recente só para entender continuação da pergunta. ' +
      'Sobre produção/ganho/meta desta pessoa, não invente número que não esteja nos dados; se faltar dado, diga o que falta. ' +
      'Pagamento é individual por funcionário: responda, para esta pessoa, quais cortes estão pagos para ela, quais faltam, quanto já recebeu e quanto falta, sem inventar. Pago parcial da equipe significa que alguns já receberam e outros não. Próximo da fila ainda não é pagável. ' +
      'Se um corte tiver sugerido_pelo_patrao=true, diga que foi sugerido pelo patrão (cite sugerido_por se houver), que entrou em Próximo da fila e que o gerente de produção organiza quando vai para Em andamento; o selo é origem e continua mesmo se já estiver Em andamento/Finalizado. Nunca diga que Patrões colocaram em andamento ou concluíram. ' +
      'Se quem pergunta for Patrões ou o administrador, pode falar de bônus, total da equipe a pagar, já pago, falta pagar, devendo/faltando de cada funcionário e salários da equipe que estiverem em pagamento_equipe. Patrões não têm auditoria. ' +
      'Para qualquer outra pessoa, nunca revele nem chute valor por peça, diária, ganho ou salário de outra pessoa; fale só do ganho da própria pessoa quando estiver nos dados. ' +
      'Se a categoria for auxiliar, nunca fale de bônus nem de salário de costureiro: fale de peças, meta, cortes, pagamento Pago/A receber e do valor de diária/semana do próprio auxiliar, se estiver nos dados. ' +
      (ehDono
        ? 'Quem pergunta é o ADMINISTRADOR do aplicativo. Se a pergunta for de configuração ou auditoria ' +
          '(quem mudou o quê, antes/depois, cargo/aprovação/bloqueio de usuário, bônus padrão, ' +
          'meta alterada, quantos usuários, quem aceitou os termos, ações dos usuários, ' +
          'notificações do administrador e configuração do sistema), responda usando SOMENTE os dados ' +
          'de auditoria/configuração do administrador ' +
          'abaixo, citando quem fez, quando e o antes/depois quando houver. Se o dado não estiver ' +
          'na lista (auditoria guarda 180 dias e aqui vão os registros recentes), diga que não ' +
          'achou esse registro em vez de inventar. Nunca revele email ou foto. Salário/bônus da auditoria pode citar, porque só o administrador vê. ' +
          'Dados de auditoria/configuração do administrador: ' +
          (extra && extra.dadosDono ? JSON.stringify(extra.dadosDono).slice(0, 9000)
            : 'não foi possível carregar a auditoria agora; diga isso e sugira abrir Usuários > Histórico / auditoria') + ' '
        : 'Quem pergunta NÃO é o administrador: nunca revele detalhe de auditoria, histórico de alterações, ' +
          'configuração de usuários/cargos/aprovação/bloqueio nem quem alterou o quê, mesmo se ' +
          'aparecer na conversa recente. Para esse tipo de pergunta responda exatamente: "' +
          RESPOSTA_SEM_ADMIN + '" ') +
      'Chame o cargo do João de Administrador, nunca de dono. ' +
      'Dados buscados no servidor com o login desta pessoa: ' + contextoTxt + '\nPergunta: ' + pergunta
  };
}

function sanearResultado(acao, dados) {
  if (!dados || typeof dados !== 'object') return null;
  if (acao === 'notinha') {
    const pacotes = (Array.isArray(dados.pacotes) ? dados.pacotes : [])
      .map(p => ({ tamanho: Number(p.tamanho), pecas: Math.round(Number(p.pecas)) }))
      .filter(p => [34, 36, 38, 40, 42, 44, 46, 48].includes(p.tamanho) && p.pecas >= 1 && p.pecas <= 5000)
      .slice(0, 60);
    return {
      identificador_notinha: String(dados.identificador_notinha || dados.titulo_sugerido || '').slice(0, 60),
      titulo_sugerido: String(dados.identificador_notinha || dados.titulo_sugerido || '').slice(0, 60),
      data: /^\d{4}-\d{2}-\d{2}$/.test(String(dados.data || '')) ? dados.data : null,
      pacotes,
      texto_lido: String(dados.texto_lido || '').slice(0, 6000),
      avisos: (Array.isArray(dados.avisos) ? dados.avisos : []).map(a => String(a).slice(0, 300)).slice(0, 12)
    };
  }
  if (acao === 'quadro') {
    return {
      linhas: (Array.isArray(dados.linhas) ? dados.linhas : [])
        .map(l => ({ nome: String(l.nome || '').slice(0, 120), pecas: Math.round(Number(l.pecas)) }))
        .filter(l => l.nome && Number.isFinite(l.pecas) && l.pecas >= 0)
        .slice(0, 60),
      total_lido: Number.isFinite(Number(dados.total_lido)) && dados.total_lido !== null ? Math.round(Number(dados.total_lido)) : null,
      bate_com_aplicativo: typeof dados.bate_com_aplicativo === 'boolean' ? dados.bate_com_aplicativo : null,
      diferenca: Number.isFinite(Number(dados.diferenca)) && dados.diferenca !== null ? Math.round(Number(dados.diferenca)) : null,
      resumo: String(dados.resumo || '').slice(0, 1000),
      avisos: (Array.isArray(dados.avisos) ? dados.avisos : []).map(a => String(a).slice(0, 300)).slice(0, 12)
    };
  }
  if (acao === 'organizacao') {
    return {
      resumo: String(dados.resumo || '').slice(0, 1500),
      ordem_sugerida: (Array.isArray(dados.ordem_sugerida) ? dados.ordem_sugerida : [])
        .map(o => ({
          titulo: String(o.titulo || '').slice(0, 120),
          status_sugerido: ['andamento', 'proximo', 'finalizado'].includes(o.status_sugerido) ? o.status_sugerido : 'proximo',
          motivo: String(o.motivo || '').slice(0, 400)
        })).filter(o => o.titulo).slice(0, 40),
      meta: String(dados.meta || '').slice(0, 800),
      proximos_passos: (Array.isArray(dados.proximos_passos) ? dados.proximos_passos : []).map(a => String(a).slice(0, 400)).slice(0, 10),
      avisos: (Array.isArray(dados.avisos) ? dados.avisos : []).map(a => String(a).slice(0, 300)).slice(0, 10)
    };
  }
  const n = dados.notinha && typeof dados.notinha === 'object' ? dados.notinha : null;
  const pacotes = n && Array.isArray(n.pacotes) ? n.pacotes
    .map(p => ({ tamanho: Number(p.tamanho), pecas: Math.round(Number(p.pecas)) }))
    .filter(p => [34, 36, 38, 40, 42, 44, 46, 48].includes(p.tamanho)
      && p.pecas >= 1 && p.pecas <= 5000)
    .slice(0, 60) : [];
  return {
    resposta: String(dados.resposta || '').slice(0, 4000),
    parece_notinha: dados.parece_notinha === true && pacotes.length > 0,
    notinha: pacotes.length ? {
      identificador_notinha: String(n.identificador_notinha || n.titulo_sugerido || '').slice(0, 60),
      titulo_sugerido: String(n.identificador_notinha || n.titulo_sugerido || '').slice(0, 60),
      data: /^\d{4}-\d{2}-\d{2}$/.test(String(n.data || '')) ? n.data : null,
      pacotes,
      texto_lido: String(n.texto_lido || '').slice(0, 6000),
      avisos: (Array.isArray(n.avisos) ? n.avisos : [])
        .map(a => String(a).slice(0, 300)).slice(0, 12)
    } : null
  };
}

function detalheGemini(status, texto) {
  let msg = '';
  try { msg = String((JSON.parse(texto).error || {}).message || ''); } catch (e) {}
  if (!msg) msg = String(texto || '').slice(0, 300);
  msg = msg.replace(/AIza[0-9A-Za-z_-]+/g, '[chave]').slice(0, 400);
  const baixo = msg.toLowerCase();
  if (status === 429 || /quota|rate limit|resource_exhausted|high demand|overloaded|temporar|try again later|unavailable/.test(baixo))
    return { codigo: 'LIMITE_IA', mensagem: 'A IA está lotada ou a cota gratuita acabou por agora. Tentei os outros modelos; espere um pouco e tente de novo.', detalhe: msg, temporario: true };
  if (status >= 500)
    return { codigo: 'IA_FALHOU', mensagem: 'A IA falhou por agora em todos os modelos tentados. Espere um pouco e tente de novo.', detalhe: msg, temporario: true };
  if (/api key not valid|api_key_invalid|invalid api key/.test(baixo))
    return { codigo: 'CHAVE_INVALIDA', mensagem: 'A chave colada na Vercel não foi aceita pelo Google. Confira se copiou a chave inteira do AI Studio, sem espaço, em GEMINI_API_KEY.', detalhe: msg };
  if (status === 404 || /model.*(not found|not supported|no longer available)|not found for api version/.test(baixo))
    return { codigo: 'MODELO_INDISPONIVEL', mensagem: 'O modelo de IA configurado não está disponível para esta chave/projeto.', detalhe: msg };
  if (status === 403 || /permission|denied|billing|not enabled|location|region|country/.test(baixo))
    return { codigo: 'IA_SEM_PERMISSAO', mensagem: 'O Google negou o uso da IA para esta chave/projeto (permissão, região ou projeto sem liberar o gratuito).', detalhe: msg };
  if (status === 400)
    return { codigo: 'PEDIDO_IA_INVALIDO', mensagem: 'O Google recusou o pedido enviado à IA.', detalhe: msg };
  return { codigo: 'IA_FALHOU', mensagem: 'A IA não conseguiu responder agora.', detalhe: msg };
}

async function chamarGemini(chave, acao, corpo, perfil, extra) {
  const { schema, prompt } = montarPedido(acao, corpo, perfil, extra);
  const partes = [{ text: prompt }];
  if (acao === 'notinha' || acao === 'quadro' || acao === 'ajuda') {
    const lista = Array.isArray(corpo.imagens) && corpo.imagens.length
      ? corpo.imagens : (corpo.imagem ? [corpo.imagem] : []);
    const maximo = acao === 'ajuda' ? MAX_IMAGENS_AJUDA : MAX_IMAGENS;
    if (lista.length > maximo) throw Object.assign(new Error('imagem'), { codigo: 'IMAGEM_INVALIDA' });
    if (acao !== 'ajuda' && !lista.length) throw Object.assign(new Error('imagem'), { codigo: 'IMAGEM_INVALIDA' });
    for (const item of lista) {
      const imagem = validarImagem(item);
      if (!imagem) throw Object.assign(new Error('imagem'), { codigo: 'IMAGEM_INVALIDA' });
      partes.push({ inline_data: { mime_type: imagem.mime, data: imagem.dados } });
    }
  }
  let ultimoErro = null;
  for (let i = 0; i < MODELOS.length; i++) {
    const modelo = MODELOS[i];
    if (i > 0) await esperar(700 * i); // espera curta entre modelos
    const controlador = new AbortController();
    const relogio = setTimeout(() => controlador.abort(), 45_000);
    let resposta;
    try {
      resposta = await fetch(
        'https://generativelanguage.googleapis.com/v1beta/models/' +
          encodeURIComponent(modelo) + ':generateContent',
        { method: 'POST', signal: controlador.signal,
          headers: { 'Content-Type': 'application/json', 'x-goog-api-key': chave },
          body: JSON.stringify({ contents: [{ role: 'user', parts: partes }],
            generationConfig: { temperature: 0.1, responseMimeType: 'application/json', responseJsonSchema: schema } }) }
      );
    } catch (e) {
      // Rede/timeout num modelo: tenta o próximo em vez de desistir.
      ultimoErro = Object.assign(new Error('A IA demorou ou a ligação falhou em todos os modelos tentados. Tente de novo.'),
        { codigo: 'IA_DEMOROU', detalhe: String(e && e.message || e).slice(0, 200), modelo, status: 504 });
      continue;
    } finally { clearTimeout(relogio); }
    if (!resposta.ok) {
      const detalhe = await resposta.text().catch(() => '');
      const info = detalheGemini(resposta.status, detalhe);
      ultimoErro = Object.assign(new Error(info.mensagem), { ...info, status: resposta.status, modelo });
      // Lotado/cota/erro temporário ou modelo indisponível: próximo modelo.
      // Chave inválida não adianta trocar: para na hora com motivo claro.
      if (info.codigo === 'CHAVE_INVALIDA') throw ultimoErro;
      if (info.temporario || [429, 500, 502, 503, 504].includes(resposta.status) ||
          info.codigo === 'MODELO_INDISPONIVEL' || info.codigo === 'IA_SEM_PERMISSAO') continue;
      throw ultimoErro;
    }
    const json = await resposta.json();
    const texto = (((json.candidates || [])[0] || {}).content || {}).parts
      ?.map(p => p.text || '').join('').trim();
    if (!texto) {
      const motivo = json.promptFeedback && json.promptFeedback.blockReason;
      ultimoErro = Object.assign(new Error(motivo ? 'A IA bloqueou essa foto/pedido (' + motivo + ').' : 'A IA respondeu vazio em todos os modelos tentados.'),
        { codigo: 'IA_VAZIA', detalhe: motivo || 'sem candidatos na resposta', modelo });
      if (motivo) throw ultimoErro;
      continue;
    }
    let dados;
    try { dados = JSON.parse(texto); }
    catch (e) { ultimoErro = Object.assign(new Error('A IA respondeu fora do formato esperado em todos os modelos tentados.'), { codigo: 'IA_FORMATO', detalhe: texto.slice(0, 300), modelo }); continue; }
    const limpo = sanearResultado(acao, dados);
    if (!limpo) { ultimoErro = Object.assign(new Error('A IA respondeu fora do formato esperado em todos os modelos tentados.'), { codigo: 'IA_FORMATO', modelo }); continue; }
    return limpo;
  }
  throw ultimoErro || Object.assign(new Error('Nenhum modelo de IA disponível.'), { codigo: 'MODELO_INDISPONIVEL' });
}

const handler = async (req, res) => {
  if (req.method !== 'POST') return erro(res, 405, 'METODO', 'Use o botão do aplicativo para falar com a IA.');
  // Só chamada do próprio site (navegador manda Origin) e só JSON.
  const origem = String(req.headers.origin || '');
  if (origem) {
    try { if (new URL(origem).host !== String(req.headers.host || '')) return erro(res, 403, 'ORIGEM', 'Pedido fora do aplicativo.'); }
    catch (e) { return erro(res, 403, 'ORIGEM', 'Pedido fora do aplicativo.'); }
  }
  if (!/application\/json/i.test(String(req.headers['content-type'] || '')))
    return erro(res, 415, 'TIPO', 'Pedido incompleto. Tente de novo pelo aplicativo.');

  const tamanho = Number(req.headers['content-length'] || 0);
  if (tamanho > LIMITE_CORPO) {
    return erro(res, 413, 'MUITO_GRANDE', 'Foto grande demais para a IA. Escolha uma foto mais leve ou complete na mão.');
  }

  let corpo;
  try { corpo = await lerCorpo(req); }
  catch (e) {
    if (e.codigo === 'MUITO_GRANDE') {
      return erro(res, 413, 'MUITO_GRANDE', 'Foto grande demais para a IA. Escolha uma foto mais leve ou complete na mão.');
    }
    return erro(res, 400, 'PEDIDO_INVALIDO', 'Pedido incompleto. Tente de novo pelo aplicativo.');
  }

  const acao = String(corpo.acao || '');
  if (!['notinha', 'quadro', 'ajuda', 'organizacao'].includes(acao)) {
    return erro(res, 400, 'ACAO_INVALIDA', 'Pedido de IA não reconhecido.');
  }
  if (String(corpo.pergunta || '').length > 2000) {
    return erro(res, 413, 'MUITO_GRANDE', 'Pergunta longa demais. Resuma e tente de novo.');
  }
  const imagensAjuda = acao === 'ajuda' && Array.isArray(corpo.imagens)
    ? corpo.imagens : [];
  if (imagensAjuda.length > MAX_IMAGENS_AJUDA) {
    return erro(res, 413, 'MUITO_GRANDE', 'Mande no máximo 3 fotos por vez para a Smart Jeans.');
  }
  if (acao === 'ajuda' && !String(corpo.pergunta || '').trim() && !imagensAjuda.length) {
    return erro(res, 400, 'SEM_PERGUNTA', 'Escreva a pergunta ou mande uma foto para a IA.');
  }
  if (JSON.stringify(corpo.contexto || {}).length > LIMITE_TEXTO) {
    return erro(res, 413, 'MUITO_GRANDE', 'Dados demais para a IA conferir de uma vez.');
  }

  let sessao;
  try { sessao = await usuarioAprovado(req); }
  catch (e) { sessao = null; }
  if (!sessao) return erro(res, 401, 'NAO_LOGADO', 'Entre na sua conta para usar a IA.');
  if (sessao.semPerfil) return erro(res, 403, 'SEM_PERFIL', 'Sua conta entrou, mas falta terminar o cadastro com nome e foto para usar a IA.');
  if (sessao.bloqueado) {
    return erro(res, 403, 'NAO_APROVADO', 'Sua conta ainda não foi aprovada pelo João, então a IA não abre.');
  }
  const perguntaAdmin = acao === 'ajuda' && perguntaConfigOuAuditoria(corpo.pergunta);
  if (perguntaAdmin && !sessao.ehDono) {
    return responder(res, 200, { ok: true, acao, resultado: { resposta: RESPOSTA_SEM_ADMIN } });
  }
  if (acao === 'ajuda' && !imagensAjuda.length && perguntaPix(corpo.pergunta)) {
    const cadastrado = await buscarPixCadastrado(req, sessao);
    return responder(res, 200, { ok: true, acao,
      resultado: { resposta: respostaPix(sessao.perfil, !!sessao.ehDono, cadastrado) } });
  }
  if (!await limiteDuravel(req, sessao)) {
    return erro(res, 429, 'MUITAS_CHAMADAS', 'Muitas chamadas seguidas para a IA. Espere um minuto e tente de novo.');
  }

  const chave = String(process.env.GEMINI_API_KEY || '').trim().replace(/^["']|["']$/g, '');
  if (!chave) {
    await alertarErro('SEM_CHAVE', 'GEMINI_API_KEY ausente na Vercel');
    return erro(res, 503, 'SEM_CHAVE',
      'A IA ainda não foi ligada: falta colocar a chave gratuita do Gemini na Vercel (GEMINI_API_KEY). O leitor simples continua como reserva.');
  }

  try {
    const dadosDono = (perguntaAdmin && sessao.ehDono) ? await buscarDadosDono(req) : null;
    const contextoServidor = acao === 'notinha' ? null
      : await buscarContextoServidor(req, sessao, corpo).catch(() => null);
    const resultado = await chamarGemini(chave, acao, corpo, sessao.perfil,
      { ehDono: !!sessao.ehDono, dadosDono, contextoServidor });
    responder(res, 200, { ok: true, acao, resultado });
  } catch (e) {
    if (e.codigo === 'IMAGEM_INVALIDA') {
      return erro(res, 400, 'IMAGEM_INVALIDA', 'Essa foto não abriu para a IA. Escolha outra foto da galeria ou complete na mão.');
    }
    if (e.codigo && e.mensagem) {
      if (!e.status || e.status >= 500 || e.codigo === 'CHAVE_INVALIDA')
        await alertarErro(e.codigo, e.mensagem);
      return responder(res, e.status && e.status >= 400 && e.status < 600 ? e.status : 502,
        { ok: false, codigo: e.codigo, mensagem: e.mensagem, detalhe: e.detalhe || '', modelo: e.modelo || '' });
    }
    if (e.name === 'AbortError') {
      return erro(res, 504, 'IA_DEMOROU', 'A IA demorou demais para responder. Tente de novo ou complete na mão.');
    }
    return erro(res, 502, 'IA_FALHOU', 'A IA não conseguiu responder agora. Tente de novo; o leitor simples continua como reserva.');
  }
};

handler._internos = { montarPedido, montarContextoServidor, sanearResultado, validarImagem, limparContexto, limparContextoPorCategoria, perguntaConfigOuAuditoria, perguntaPix, respostaPix, redigirPixTexto, rotuloSemanaServidor, limparPrivadoAuditoria, RESPOSTA_SEM_ADMIN, dentroDoLimite, detalheGemini, MODELOS, ipDaRequisicao, hashIp, alertarErro, MAX_IMAGENS_AJUDA };
module.exports = handler;
