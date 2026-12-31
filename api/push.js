'use strict';

/* Smart Produções v92: notificação externa removida a pedido do João.
   Rota mantida apenas inerte para chamadas antigas não enviarem nada.
   Avisos continuam no sininho dentro do aplicativo. */
module.exports = async (req, res) => {
  res.statusCode = 410;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.end(JSON.stringify({ ok: false, codigo: 'NOTIFICACAO_EXTERNA_REMOVIDA' }));
};
