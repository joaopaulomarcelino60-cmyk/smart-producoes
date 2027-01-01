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
 * - Não recebe nem devolve dado privado de outra pessoa: o aplicativo manda
 *   apenas o resumo da tela da própria pessoa e o servidor corta campos
 *   sensíveis do contexto antes de chamar a IA.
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
// Projeto novo do AI Studio não acessa mais o 2.5 Flash-Lite (só projetos antigos);
// padrão atual gratuito é o 3.5 Flash-Lite, com reservas se o modelo sair do ar.
const MODELOS = [...new Set([process.env.GEMINI_MODEL, 'gemini-3.5-flash-lite', 'gemini-3.1-flash-lite', 'gemini-2.5-flash-lite', 'gemini-3.5-flash', 'gemini-2.5-flash'].filter(Boolean))];
const esperar = ms => new Promise(r => setTimeout(r, ms));
const crypto = require('crypto');

const LIMITE_CORPO = 6_500_000;       // bytes do JSON recebido (até 6 fotos comprimidas)
const LIMITE_IMAGEM_B64 = 1_400_000;  // ~1 MB por foto
const MAX_IMAGENS = 6;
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

  const urlPerfil = SUPABASE_URL + '/rest/v1/profiles?select=id,status,category&id=eq.' +
    encodeURIComponent(user.id) + '&limit=1';
  const rPerfil = await fetch(urlPerfil, { headers: cabecalhos, signal: AbortSignal.timeout(8000) }); // v98: timeout externo
  if (!rPerfil.ok) return null;
  const perfis = await rPerfil.json();
  const perfil = Array.isArray(perfis) ? perfis[0] : null;
  const ehDono = String(user.email || '').toLowerCase() === OWNER_EMAIL;
  if (!perfil) {
    // Administrador logado sem linha de perfil ainda entra; os demais precisam do cadastro.
    if (ehDono) return { user, perfil: { email: user.email, status: 'approved', category: 'gerente' }, ehDono };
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
      // Nunca repassar identificação/contato/foto/senha de ninguém para a IA.
      if (/email|senha|password|token|foto|photo|telefone|phone|cpf|endereco|address/i.test(chave)) continue;
      const limpo = limparContexto(v, profundidade + 1);
      if (limpo !== undefined) saida[chave] = limpo;
    }
    return saida;
  }
  if (typeof valor === 'string') return valor.slice(0, 500);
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

const SCHEMA_CORTE_PRONTO = {
  type: 'object',
  properties: {
    parece_pronto: { type: ['boolean', 'null'] },
    confianca: { type: 'string', enum: ['alta', 'media', 'baixa'] },
    resumo: { type: 'string' },
    sinais: { type: 'array', items: { type: 'string' } },
    avisos: { type: 'array', items: { type: 'string' } }
  },
  required: ['parece_pronto', 'confianca', 'resumo', 'sinais', 'avisos']
};

const SCHEMA_AJUDA = {
  type: 'object',
  properties: { resposta: { type: 'string' } },
  required: ['resposta']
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

function limparContextoPorCategoria(contexto, categoria, ehDono) {
  // Servidor decide pela categoria autenticada, não pelo que a tela mandou.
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
      if (!podePatroes
          && /pagamento_equipe|salarios_equipe|salario|total_equipe/i.test(chave)) continue;
      if (categoria === 'auxiliar'
          && /bonus|pre_total|ganho_base|valor_por_peca|valor_peca/i.test(chave)) continue;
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
      categoria: String(u.email || '').toLowerCase() === OWNER_EMAIL ? 'Administrador' : (u.category || 'sem categoria'), termos_aceitos: !!u.termos_aceitos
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
  const contexto = limparContextoPorCategoria(
    limparContexto(corpo.contexto || {}, 0), perfil.category, ehDono);
  const contextoTxt = JSON.stringify(contexto).slice(0, LIMITE_TEXTO);
  const categoria = ehDono ? 'Administrador (todas as funções)'
    : perfil.category === 'patroes' ? 'Patrões'
    : perfil.category === 'gerente' ? 'gerente de produção'
    : (perfil.category || 'sem categoria');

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
        'titulo_sugerido: nome curto do corte se estiver escrito, senão vazio. data: data da notinha em AAAA-MM-DD se legível, senão null. ' +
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
        'Dados atuais do aplicativo (só desta pessoa/equipe, sem dado privado de outra pessoa): ' + contextoTxt
    };
  }
  if (acao === 'corte_pronto') {
    return {
      schema: SCHEMA_CORTE_PRONTO,
      prompt:
        'Você confere foto de corte de confecção de jeans que a pessoa diz estar pronto. ' +
        'Olhe se as peças/pacotes parecem costurados, organizados e terminados, ou se parece faltar costura, ' +
        'acabamento, peça solta/inacabada ou pacote misturado. Compare só de forma visual com os pacotes ' +
        'selecionados abaixo: foto não prova quantidade exata, então não certifique contagem que não dá para contar. ' +
        'parece_pronto true só se visualmente parecer tudo feito; false se parecer faltar algo; null se a foto ' +
        'não mostrar o suficiente. resumo curto em português, sinais do que viu e avisos do que conferir na mão. ' +
        'Você NÃO conclui o corte: a pessoa confirma depois. Não use ganho/valor privado. Dados do corte: ' + contextoTxt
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
        'não use ganho/valor privado de ninguém. Categoria de quem pede: ' + categoria + '. ' +
        'Dados atuais: ' + contextoTxt
    };
  }
  const pergunta = String(corpo.pergunta || '').trim().slice(0, 2000);
  return {
    schema: SCHEMA_AJUDA,
    prompt:
      'Você é a Smart Jeans, assistente inteligente do aplicativo Smart Produções, de produção por peça em confecção de jeans. ' +
      'Responda perguntas diversas em português simples: produção, uso do aplicativo, contas e matemática, trabalho, ' +
      'organização do dia, dúvidas gerais e explicações do dia a dia. Não force assunto de produção quando a pergunta for de outro tema. ' +
      'Para pergunta sobre a produção/ganho/meta desta pessoa, use só os dados da tela abaixo e contas que dá para conferir. ' +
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
      'Pagamento de corte nos dados: responda Pago ou A receber, quem confirmou e quanto a pessoa já recebeu e falta receber, sem inventar. ' +
      'Se quem pergunta for Patrões ou o administrador, pode falar de bônus, total da equipe a pagar, já pago, falta pagar e salários da equipe que estiverem em pagamento_equipe. ' +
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
      'Chame o cargo do João de Administrador, nunca de dono. Categoria de quem pergunta: ' + categoria + '. ' +
      'Dados atuais da tela: ' + contextoTxt + '\nPergunta: ' + pergunta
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
      titulo_sugerido: String(dados.titulo_sugerido || '').slice(0, 120),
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
  if (acao === 'corte_pronto') {
    return {
      parece_pronto: typeof dados.parece_pronto === 'boolean' ? dados.parece_pronto : null,
      confianca: ['alta', 'media', 'baixa'].includes(dados.confianca) ? dados.confianca : 'baixa',
      resumo: String(dados.resumo || '').slice(0, 1000),
      sinais: (Array.isArray(dados.sinais) ? dados.sinais : []).map(a => String(a).slice(0, 300)).slice(0, 10),
      avisos: (Array.isArray(dados.avisos) ? dados.avisos : []).map(a => String(a).slice(0, 300)).slice(0, 10)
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
  return { resposta: String(dados.resposta || '').slice(0, 4000) };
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
  if (acao === 'notinha' || acao === 'quadro' || acao === 'corte_pronto') {
    const lista = Array.isArray(corpo.imagens) && corpo.imagens.length ? corpo.imagens : [corpo.imagem];
    if (lista.length > MAX_IMAGENS) throw Object.assign(new Error('imagem'), { codigo: 'IMAGEM_INVALIDA' });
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
  if (!['notinha', 'quadro', 'ajuda', 'organizacao', 'corte_pronto'].includes(acao)) {
    return erro(res, 400, 'ACAO_INVALIDA', 'Pedido de IA não reconhecido.');
  }
  if (String(corpo.pergunta || '').length > 2000) {
    return erro(res, 413, 'MUITO_GRANDE', 'Pergunta longa demais. Resuma e tente de novo.');
  }
  if (acao === 'ajuda' && !String(corpo.pergunta || '').trim()) {
    return erro(res, 400, 'SEM_PERGUNTA', 'Escreva a pergunta para a IA.');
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
    const resultado = await chamarGemini(chave, acao, corpo, sessao.perfil,
      { ehDono: !!sessao.ehDono, dadosDono });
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

handler._internos = { montarPedido, sanearResultado, validarImagem, limparContexto, limparContextoPorCategoria, perguntaConfigOuAuditoria, limparPrivadoAuditoria, RESPOSTA_SEM_ADMIN, dentroDoLimite, detalheGemini, MODELOS, ipDaRequisicao, hashIp, alertarErro };
module.exports = handler;
