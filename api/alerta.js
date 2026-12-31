'use strict';
/*
 * Alerta de erro do Smart Produções, sem dado sensível.
 * Configure na Vercel (Production):
 *   ERROR_ALERT_WEBHOOK_URL = URL do webhook que recebe o aviso
 *   ERROR_ALERT_TOKEN       = opcional, vai como Bearer
 * Sem a URL, responde 204 e não envia nada. Nunca recebe email, senha,
 * foto, ganho nem texto da pessoa: só código, mensagem limpa, versão e tela.
 */
const crypto = require('crypto');
const recentes = new Map();

function limpar(texto, max) {
  return String(texto || '')
    .replace(/[\w.+-]+@[\w-]+\.[\w.]+/g, '[email]')
    .replace(/https?:\/\/\S+/g, '[link]')
    .replace(/\b\d{6,}\b/g, '[numero]')
    .replace(/[\r\n\t]+/g, ' ')
    .slice(0, max);
}

module.exports = async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('Referrer-Policy', 'no-referrer');
  if (req.method !== 'POST') { res.statusCode = 405; return res.end(); }
  const origem = String(req.headers.origin || '');
  if (origem) {
    try {
      if (new URL(origem).host !== String(req.headers.host || '')) {
        res.statusCode = 403; return res.end();
      }
    } catch (e) { res.statusCode = 403; return res.end(); }
  }
  if (!/application\/json/i.test(String(req.headers['content-type'] || ''))) {
    res.statusCode = 415; return res.end();
  }
  // Freio simples por rede: no máximo 6 alertas/minuto por instância.
  const ip = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim()
    || String(req.headers['x-real-ip'] || 'sem-ip');
  const chave = crypto.createHash('sha256').update(ip).digest('hex').slice(0, 16);
  const agora = Date.now();
  const lista = (recentes.get(chave) || []).filter(t => agora - t < 60_000);
  if (lista.length >= 6) { res.statusCode = 429; return res.end(); }
  lista.push(agora); recentes.set(chave, lista);
  if (recentes.size > 5000) recentes.clear();

  let corpo = req.body;
  if (typeof corpo === 'string') {
    if (corpo.length > 4000) { res.statusCode = 413; return res.end(); }
    try { corpo = JSON.parse(corpo || '{}'); } catch (e) { corpo = {}; }
  }
  if (!corpo || typeof corpo !== 'object') corpo = {};

  const url = String(process.env.ERROR_ALERT_WEBHOOK_URL || '').trim();
  if (!url) { res.statusCode = 204; return res.end(); }
  const aviso = {
    app: 'smart-producoes',
    origem: 'tela',
    codigo: limpar(corpo.codigo || 'ERRO_TELA', 60),
    mensagem: limpar(corpo.mensagem, 240),
    versao: limpar(corpo.versao, 40),
    tela: limpar(corpo.tela, 80),
    quando: new Date().toISOString()
  };
  try {
    await fetch(url, {
      method: 'POST', signal: AbortSignal.timeout(4000),
      headers: { 'Content-Type': 'application/json',
        ...(process.env.ERROR_ALERT_TOKEN
          ? { Authorization: 'Bearer ' + process.env.ERROR_ALERT_TOKEN } : {}) },
      body: JSON.stringify(aviso)
    });
  } catch (e) { /* alerta nunca quebra o aplicativo */ }
  res.statusCode = 204; res.end();
};
module.exports._limpar = limpar;
