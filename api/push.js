'use strict';

/*
 * Smart Produções — push na barra do celular (v78).
 *
 * Como funciona (sem service_role na Vercel):
 * - Gatilho no banco (notifications) chama POST /api/push com o segredo
 *   compartilhado no cabeçalho x-push-secret e só o id da notificação.
 * - Este endpoint confere o segredo contra PUSH_WEBHOOK_SECRET e pede ao
 *   banco (RPC claim_push, que confere o mesmo segredo guardado na tabela
 *   privada push_config) os dados seguros + assinaturas do destinatário.
 *   claim_push marca push_sent_at uma vez só: repetir não duplica.
 * - Usuário comum NÃO forja push para outro: sem o segredo, nada sai.
 *   O teste ("acao":"teste") exige login e só envia para o próprio usuário.
 *
 * Variáveis na Vercel (nunca no código/chat):
 * - VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY (par gerado na publicação),
 *   VAPID_SUBJECT (ex.: mailto:email-do-joao), PUSH_WEBHOOK_SECRET.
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
function configurado() {
  return !!(process.env.VAPID_PUBLIC_KEY && process.env.VAPID_PRIVATE_KEY
    && process.env.PUSH_WEBHOOK_SECRET);
}
function segredoConfere(recebido) {
  const esperado = String(process.env.PUSH_WEBHOOK_SECRET || '');
  const dado = String(recebido || '');
  if (!esperado || dado.length !== esperado.length) return false;
  return crypto.timingSafeEqual(Buffer.from(dado), Buffer.from(esperado));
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
async function enviarParaAssinaturas(assinaturas, payload) {
  const webpush = require('web-push');
  webpush.setVapidDetails(
    process.env.VAPID_SUBJECT || 'mailto:joaopaulomarcelino60@gmail.com',
    process.env.VAPID_PUBLIC_KEY, process.env.VAPID_PRIVATE_KEY);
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

module.exports = async (req, res) => {
  try {
    if (req.method === 'GET') {
      // Só a chave PÚBLICA vai para a tela (é pública por desenho do VAPID).
      return responder(res, 200, { ok: true, configurado: configurado(),
        chavePublica: configurado() ? process.env.VAPID_PUBLIC_KEY : null });
    }
    if (req.method !== 'POST') return responder(res, 405, { ok: false });
    if (!configurado())
      return responder(res, 503, { ok: false, codigo: 'PUSH_NAO_CONFIGURADO' });
    const corpo = await lerCorpo(req).catch(() => null);
    if (!corpo) return responder(res, 400, { ok: false });

    // Teste: logado, só para as próprias assinaturas.
    if (corpo.acao === 'teste') {
      const token = String(req.headers.authorization || '').replace(/^Bearer\s+/i, '');
      if (!token) return responder(res, 401, { ok: false });
      const u = await fetch(SUPABASE_URL + '/auth/v1/user',
        { headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token } });
      if (!u.ok) return responder(res, 401, { ok: false });
      const usuario = await u.json();
      const r = await fetch(SUPABASE_URL
        + '/rest/v1/push_subscriptions?select=endpoint,p256dh,auth&user_id=eq.'
        + encodeURIComponent(usuario.id),
        { headers: { apikey: SUPABASE_KEY, Authorization: 'Bearer ' + token } });
      const assinaturas = r.ok ? await r.json() : [];
      const { enviados, invalidas } = await enviarParaAssinaturas(assinaturas, {
        titulo: 'Smart Produções', corpo: 'Notificação de teste: está funcionando neste aparelho ✓',
        destino: '/?aba=conta', tag: 'teste-push', naoLidas: 0 });
      if (invalidas.length)
        await rpc('push_remover_invalidas',
          { p_secret: process.env.PUSH_WEBHOOK_SECRET, p_endpoints: invalidas });
      return responder(res, 200, { ok: true, enviados });
    }

    // Envio real: só o gatilho do banco, com o segredo compartilhado.
    if (!segredoConfere(req.headers['x-push-secret']))
      return responder(res, 401, { ok: false });
    const id = String(corpo.notification_id || '');
    if (!/^[0-9a-f-]{36}$/i.test(id)) return responder(res, 400, { ok: false });
    const claim = await rpc('claim_push',
      { p_notification_id: id, p_secret: process.env.PUSH_WEBHOOK_SECRET });
    if (!claim.ok) return responder(res, 502, { ok: false });
    if (!claim.dados) // já enviado (dedupe) ou sem destinatário
      return responder(res, 200, { ok: true, enviados: 0, repetido: true });
    const notif = claim.dados;
    const texto = textoSeguro(notif);
    const { enviados, invalidas } = await enviarParaAssinaturas(
      notif.assinaturas, { titulo: texto.titulo, corpo: texto.corpo,
        destino: destinoSeguro(notif),
        tag: 'sp-' + String(notif.kind || 'aviso'),
        naoLidas: Number(notif.nao_lidas || 0) });
    if (invalidas.length)
      await rpc('push_remover_invalidas',
        { p_secret: process.env.PUSH_WEBHOOK_SECRET, p_endpoints: invalidas });
    return responder(res, 200, { ok: true, enviados });
  } catch (e) {
    return responder(res, 500, { ok: false, codigo: 'PUSH_ERRO' });
  }
};
module.exports._internos = { textoSeguro, destinoSeguro, segredoConfere, configurado };
