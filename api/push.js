'use strict';

/*
 * Smart Produções — push na barra do celular (v78/v79).
 *
 * Como funciona (sem service_role na Vercel):
 * - Sem variável/segredo na Vercel nem no chat (v79): o segredo do
 *   gatilho nasce no banco (SQL v79) e o par VAPID é gerado aqui no
 *   servidor quando o João Administrador toca em ativar na Conta,
 *   gravado via RPC só-administrador na tabela privada push_config.
 * - Gatilho no banco chama POST /api/push com x-push-secret + id.
 *   claim_push confere o segredo no banco e só então devolve VAPID
 *   (pública/privada/subject) + assinaturas; marca push_sent_at uma
 *   vez só: repetir não duplica.
 * - Usuário comum NÃO forja push para outro nem lê chave privada:
 *   setup exige JWT do administrador (servidor + banco conferem);
 *   teste cria notificação só para si via RPC e o gatilho envia.
 * Sem salário/Pix no aviso: texto seguro montado aqui por tipo.
 */

const crypto = require('crypto');
const SUPABASE_URL = process.env.SUPABASE_URL || 'https://tkkkufntamjtixppxhxi.supabase.co';
const SUPABASE_KEY = process.env.SUPABASE_PUBLISHABLE_KEY
  || 'sb_publishable_FeqRZrF_7q_SRETPsjuUSw_c_AeflrR';

function responder(res, status, corpo) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.end(JSON.stringify(corpo));
}
const EMAIL_ADMINISTRADOR = 'joaopaulomarcelino60@gmail.com';
function segredoFormatoOk(recebido) {
  // Quem confere o valor é o banco (claim_push); aqui só formato.
  return /^[A-Za-z0-9_-]{32,200}$/.test(String(recebido || ''));
}
// Texto seguro: nunca salário, valor editado nem Pix na barra do celular.
function textoSeguro(notif) {
  const tipo = String(notif.kind || '');
  if (tipo === 'valor_editado')
    return { titulo: 'Seu valor foi editado pelos patrões',
      corpo: 'Toque para ver anterior e atual na aba Costureiro.' };
  if (tipo === 'pagamento_corte')
    return { titulo: String(notif.title || 'Pagamento de corte').slice(0, 120),
      corpo: 'Toque para ver quanto você recebeu e quanto falta.' };
  const limpar = t => String(t || '')
    .replace(/R\$\s*[\d.,]+/g, '[valor]')
    .replace(/\b\d{2}\.\d{3}\.\d{3}\/\d{4}-\d{2}\b/g, '[Pix]')
    .replace(/\b\d{14}\b/g, '[Pix]')
    .slice(0, 300);
  return { titulo: limpar(notif.title || 'Smart Produções').slice(0, 120),
    corpo: limpar(notif.body || 'Você tem um aviso novo no aplicativo.') };
}
const ABAS = ['quadro', 'grafico', 'notinha', 'recado', 'costureiro',
  'sugestao', 'conta', 'usuarios'];
function destinoSeguro(notif) {
  const aba = ABAS.includes(notif.target_tab) ? notif.target_tab : 'quadro';
  return '/?aba=' + aba;
}
async function rpc(nome, corpo, token) {
  const r = await fetch(SUPABASE_URL + '/rest/v1/rpc/' + nome, {
    method: 'POST',
    headers: { apikey: SUPABASE_KEY,
      Authorization: 'Bearer ' + (token || SUPABASE_KEY),
      'Content-Type': 'application/json' },
    body: JSON.stringify(corpo || {})
  });
  const texto = await r.text();
  let dados = null;
  try { dados = texto ? JSON.parse(texto) : null; } catch (e) {}
  return { ok: r.ok, status: r.status, dados };
}
async function enviarParaAssinaturas(assinaturas, payload, vapid) {
  const webpush = require('web-push');
  webpush.setVapidDetails(
    vapid.subject || 'mailto:' + EMAIL_ADMINISTRADOR,
    vapid.publica, vapid.privada);
  let enviados = 0;
  const invalidas = [];
  for (const a of assinaturas || []) {
    if (!a || !a.endpoint || !a.p256dh || !a.auth) continue;
    try {
      await webpush.sendNotification(
        { endpoint: a.endpoint, keys: { p256dh: a.p256dh, auth: a.auth } },
        JSON.stringify(payload), { TTL: 60 * 60 * 24, urgency: 'high' });
      enviados++;
    } catch (e) {
      // 404/410: assinatura expirada/apagada no aparelho — remover do banco.
      if (e && (e.statusCode === 404 || e.statusCode === 410))
        invalidas.push(a.endpoint);
    }
  }
  return { enviados, invalidas };
}
async function lerCorpo(req) {
  if (req.body && typeof req.body === 'object') return req.body;
  if (typeof req.body === 'string') return JSON.parse(req.body || '{}');
  const partes = []; let total = 0;
  for await (const parte of req) {
    total += parte.length;
    if (total > 20000) throw new Error('grande');
    partes.push(parte);
  }
  const texto = Buffer.concat(partes).toString('utf8');
  return texto ? JSON.parse(texto) : {};
}

async function usuarioDoToken(req) {
  const token = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '');
  if (!token) return null;
  const u = await fetch(SUPABASE_URL + '/auth/v1/user',
    { headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token } });
  if (!u.ok) return null;
  const usuario = await u.json();
  return { token, usuario };
}

module.exports = async (req, res) => {
  try {
    if (req.method === 'GET') {
      // RPC pública devolve só configurado + chave PÚBLICA.
      const r = await rpc('push_public_config', {});
      const d = r.ok && r.dados ? r.dados : {};
      return responder(res, 200, { ok: true,
        configurado: !!d.configurado,
        chavePublica: d.configurado ? d.chave_publica : null });
    }
    if (req.method !== 'POST') return responder(res, 405, { ok: false });
    const corpo = await lerCorpo(req).catch(() => null);
    if (!corpo) return responder(res, 400, { ok: false });

    // Setup/rotate: só João Administrador. Gera VAPID no servidor e grava
    // via RPC que confere is_owner() no banco; privada nunca volta.
    if (corpo.acao === 'setup') {
      const auth = await usuarioDoToken(req);
      if (!auth) return responder(res, 401, { ok: false });
      if (String(auth.usuario.email || '').toLowerCase() !== EMAIL_ADMINISTRADOR)
        return responder(res, 403, { ok: false, codigo: 'SEM_ADMINISTRADOR' });
      const atual = await rpc('push_public_config', {});
      if (!corpo.recriar && atual.ok && atual.dados && atual.dados.configurado)
        return responder(res, 200, { ok: true, configurado: true,
          chavePublica: atual.dados.chave_publica });
      const chaves = require('web-push').generateVAPIDKeys();
      const r = await rpc('push_setup_vapid', {
        p_public: chaves.publicKey, p_private: chaves.privateKey,
        p_subject: 'mailto:' + EMAIL_ADMINISTRADOR }, auth.token);
      if (!r.ok || !r.dados || !r.dados.configurado)
        return responder(res, 502, { ok: false, codigo: 'SETUP_FALHOU' });
      return responder(res, 200, { ok: true, configurado: true,
        chavePublica: r.dados.chave_publica });
    }

    // Teste: logado, cria notificação só para si; gatilho envia o push.
    if (corpo.acao === 'teste') {
      const auth = await usuarioDoToken(req);
      if (!auth) return responder(res, 401, { ok: false });
      const r = await rpc('push_criar_teste', {}, auth.token);
      if (!r.ok) return responder(res, 502, { ok: false });
      const d = r.dados || {};
      if (!d.ok) return responder(res, 200,
        { ok: false, codigo: d.codigo || 'TESTE_NAO_SAIU' });
      return responder(res, 200, { ok: true, enviados: 1 });
    }

    // Envio real: só o gatilho do banco, com o segredo que nasceu no banco.
    const segredo = String(req.headers['x-push-secret'] || '');
    if (!segredoFormatoOk(segredo)) return responder(res, 401, { ok: false });
    const id = String(corpo.notification_id || '');
    if (!/^[0-9a-f-]{36}$/i.test(id)) return responder(res, 400, { ok: false });
    const claim = await rpc('claim_push',
      { p_notification_id: id, p_secret: segredo });
    if (!claim.ok) return responder(res, 401, { ok: false });
    if (!claim.dados) // já enviado (dedupe) ou sem destinatário
      return responder(res, 200, { ok: true, enviados: 0, repetido: true });
    const notif = claim.dados;
    if (!notif.vapid_publica || !notif.vapid_privada)
      return responder(res, 503, { ok: false, codigo: 'PUSH_NAO_CONFIGURADO' });
    const texto = textoSeguro(notif);
    const { enviados, invalidas } = await enviarParaAssinaturas(
      notif.assinaturas, { titulo: texto.titulo, corpo: texto.corpo,
        destino: destinoSeguro(notif),
        tag: 'sp-' + String(notif.kind || 'aviso'),
        naoLidas: Number(notif.nao_lidas || 0) },
      { publica: notif.vapid_publica, privada: notif.vapid_privada,
        subject: notif.vapid_subject });
    if (invalidas.length)
      await rpc('push_remover_invalidas',
        { p_secret: segredo, p_endpoints: invalidas });
    return responder(res, 200, { ok: true, enviados });
  } catch (e) {
    return responder(res, 500, { ok: false, codigo: 'PUSH_ERRO' });
  }
};
module.exports._internos = { textoSeguro, destinoSeguro, segredoFormatoOk };
