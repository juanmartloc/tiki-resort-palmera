// Service worker de Palmera Resort: la página siempre se pide primero a la red (así llegan las novedades al momento);
// las imágenes y la música se guardan para que el juego cargue rápido.
const C='palmera-v2';
self.addEventListener('install',e=>self.skipWaiting());
self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));
self.addEventListener('fetch',e=>{const r=e.request;if(r.method!=='GET')return;const u=new URL(r.url);if(u.origin!==location.origin)return;
  if(r.mode==='navigate'||u.pathname.endsWith('.html')||u.pathname.endsWith('.js')||u.pathname.endsWith('.webmanifest')){
    e.respondWith(fetch(r).then(res=>{const cp=res.clone();caches.open(C).then(c=>c.put(r,cp));return res}).catch(()=>caches.match(r)));return}
  if(/\.(webp|png|mp3|jpg|svg|woff2?)$/.test(u.pathname)){
    e.respondWith(caches.match(r).then(hit=>{const net=fetch(r).then(res=>{if(res.ok){const cp=res.clone();caches.open(C).then(c=>c.put(r,cp))}return res});return hit||net}))}});
