// A stand-in for CIFER Vault, so nothing is ever tested against somebody's real rooms.
// It answers the way the real one does and is strict about every request. tests/mock-vault.test.mjs
// runs CIFER's own SDK against it, which keeps it honest.
//   node mock-vault.mjs [--port 0] [--cert c.pem --key k.pem --origin https://app.vault.cifer.network]
//                       [--approve 1] [--deny] [--life 3600] [--lie upload|verify|receipt|download]
// Prints one line: {"port": the server, "person": somebody with a phone}. What the person can do:
//   POST /type?write=1&manage=1   the code in the body is typed in and approved, for the first room only
//   POST /decline                 the code in the body is typed in and refused
//   POST /end                     every connection is ended, the way a person does it in CIFER Vault
//   GET /files                    what is in the rooms, as far as CIFER Vault can see
// "after=1500" in the address lets the person take that many milliseconds.
// With --approve n nobody has to type: the code is approved when it has been asked for more than n times. 0 waits for the person.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { parseArgs } from 'node:util';

const { values: opt } = parseArgs({ options: {
  port: { type: 'string', default: '0' }, cert: { type: 'string' }, key: { type: 'string' }, origin: { type: 'string' },
  approve: { type: 'string', default: '1' }, deny: { type: 'boolean' }, life: { type: 'string', default: '3600' }, lie: { type: 'string' },
} });
const VERSION = '2026-07-28', GRANT = 'urn:ietf:params:oauth:grant-type:device_code';
const token = () => randomBytes(32).toString('base64url');
const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const word = () => [...randomBytes(4)].map(b => letters[b % 32]).join('');
const sha = b => createHash('sha256').update(b).digest('hex');
let origin;

const clients = new Set(), devices = new Map(), access = new Map(), refresh = new Map(), transfers = new Map(), downloads = new Map();
const rooms = [
  { id: randomUUID(), name: 'Private', organisation: 'Test', can_add_files: true, can_manage_files: true, files: [], trash: [] },
  { id: randomUUID(), name: 'Reading room', organisation: 'Test', can_add_files: false, files: [], trash: [] },
];
/** What a connection may see: both rooms if nobody typed, and otherwise the first one, with the rights the person gave. */
const both = { rooms }, first = (write, manage) => ({ rooms: [{ ...rooms[0], can_add_files: write, can_manage_files: manage }] });

class Refuse extends Error { constructor(status, body) { super(body.error ?? 'refused'); this.status = status; this.body = body; } }
const must = (ok, why, status = 400, error = 'invalid_request') => { if (!ok) throw new Refuse(status, { error, error_description: why }); };

function grantTokens(client, grant) {
  const a = token(), r = token(), until = Date.now() + Number(opt.life) * 1000;
  access.set(a, { client, grant, until }); refresh.set(r, { client, grant, access: a });
  return { access_token: a, refresh_token: r, expires_in: Number(opt.life), token_type: 'bearer' };
}

const text = value => ({ content: [{ type: 'text', text: JSON.stringify(value, null, 1) }], isError: false });
const failed = why => ({ content: [{ type: 'text', text: why }], isError: true });
const roomOf = (id, grant) => grant.rooms.find(r => r.id === id);
const fileOf = (room, f) => ({ id: f.id, name: f.name, folder_id: null, path: f.name, url: `${origin}/#/rooms/${room.id}/file/${f.id}`, type: 'application/octet-stream',
  size: f.data.length < 1024 * 1024 ? `${Math.round(f.data.length / 1024)} KB` : `${(f.data.length / 1048576).toFixed(1)} MB`, added: new Date(f.at).toISOString().slice(0, 16).replace('T', ' ') + ' UTC' });
function store(room, id, name, data) {
  room.files.push({ id, name, data, at: Date.now() });
  return { added: true, id, name, room: room.name, bytes: data.length, sha256: opt.lie === 'receipt' ? sha('other') : sha(data), url: `${origin}/#/rooms/${room.id}/file/${id}` };
}

const tools = {
  list_rooms: (_, grant) => text({ connected_by: 'someone@example.com', connection_ends: 'later', rooms: grant.rooms.map(({ files, trash, ...r }) => r) }),
  list_files({ room_id, search = '', offset = 0 }, grant) {
    const room = roomOf(room_id, grant);
    if (!room) return failed('Room not found.');
    const match = room.files.filter(f => f.name.toLowerCase().includes(search.toLowerCase())), page = match.slice(offset, offset + 200);
    return text({ room: room.name, folders: [], files: page.map(f => fileOf(room, f)), total: match.length, ...(offset + 200 < match.length ? { next_offset: offset + 200 } : {}) });
  },
  add_file({ room_id, name, encoding, content, bytes, sha256 }, grant) {
    const room = roomOf(room_id, grant);
    if (!room?.can_add_files) return failed('This room is read-only.');
    const data = Buffer.from(content, encoding === 'base64' ? 'base64' : 'utf8');
    if (data.length > 10 << 20) return failed('Too large for one call.');
    if ((bytes !== undefined && bytes !== data.length) || (sha256 && sha256 !== sha(data))) return failed('The content does not match.');
    return text(store(room, randomUUID(), name, data));
  },
  begin_upload({ room_id, name, bytes, sha256 }, grant) {
    const room = roomOf(room_id, grant);
    if (!room?.can_add_files) return failed('This room is read-only.');
    if (!(bytes > 0 && bytes <= 50 << 20) || !/^[a-f0-9]{64}$/.test(sha256)) return failed('Invalid file.');
    const id = randomUUID();
    transfers.set(id, { room, name, bytes, sha256 });
    return text({ transfer_id: id, upload_url: (opt.lie === 'upload' ? 'https://elsewhere.example' : origin) + '/ai-transfer/' + id });
  },
  finish_upload({ transfer_id }) {
    const t = transfers.get(transfer_id);
    if (!t?.data) return failed('Nothing arrived.');
    transfers.delete(transfer_id);
    return text(store(t.room, transfer_id, t.name, t.data));
  },
  download_file({ room_id, file_id }, grant) {
    const f = roomOf(room_id, grant)?.files.find(x => x.id === file_id);
    if (!f) return failed('File not found.');
    const at = `${randomUUID()}/${token()}`;
    downloads.set(at, f);
    return text({ name: f.name, bytes: f.data.length, type: 'application/octet-stream', download_url: (opt.lie === 'download' ? 'https://elsewhere.example' : origin) + '/ai-download/' + at });
  },
  delete_file({ room_id, file_id, expected_name }, grant) {
    const room = roomOf(room_id, grant), i = room?.files.findIndex(x => x.id === file_id) ?? -1;
    if (i < 0 || !room.can_manage_files || room.files[i].name !== expected_name) return failed('File not found.');
    const [f] = room.files.splice(i, 1);
    room.trash.push(f);
    return text({ trashed: true, permanent: false, id: f.id, file_id: f.id, room_id: room.id, folder_id: null, name: f.name });
  },
};

const schemas = ['list_rooms', 'list_files', 'add_file', 'begin_upload', 'finish_upload', 'download_file', 'delete_file'].map(name => ({
  name, inputSchema: { type: 'object', properties: name === 'add_file' ? { room_id: {}, name: {}, content: {}, encoding: {}, bytes: {}, sha256: {} } : {} } }));

function mcp(req, body) {
  const bearer = /^Bearer (\S+)$/.exec(req.headers.authorization ?? '')?.[1], link = access.get(bearer);
  must(link && link.until > Date.now(), 'no session', 401, 'invalid_token');
  const m = JSON.parse(body);
  must(m.jsonrpc === '2.0' && m.id !== undefined, 'not JSON-RPC');
  must(/application\/json/.test(req.headers.accept) && /text\/event-stream/.test(req.headers.accept), 'Accept', 406);
  must(req.headers['mcp-protocol-version'] === VERSION && m.params?._meta?.['io.modelcontextprotocol/protocolVersion'] === VERSION, 'version');
  must(m.params._meta['io.modelcontextprotocol/clientInfo']?.name && m.params._meta['io.modelcontextprotocol/clientCapabilities'], 'client');
  must(req.headers['mcp-method'] === m.method, 'Mcp-Method');
  if (m.method === 'tools/list') return { jsonrpc: '2.0', id: m.id, result: { tools: schemas } };
  must(m.method === 'tools/call' && tools[m.params.name], 'unknown tool');
  must(req.headers['mcp-name'] === m.params.name, 'Mcp-Name');
  return { jsonrpc: '2.0', id: m.id, result: tools[m.params.name](m.params.arguments ?? {}, link.grant) };
}

function oauthToken(f) {
  must(f.client_id && clients.has(f.client_id), 'client');
  if (f.token) { const r = refresh.get(f.token); if (r) { access.delete(r.access); refresh.delete(f.token); } return {}; }
  must(f.resource === origin + '/mcp', 'resource');
  if (f.grant_type === 'refresh_token') {
    const r = refresh.get(f.refresh_token);
    must(r && r.client === f.client_id, 'refresh', 400, 'invalid_grant');
    refresh.delete(f.refresh_token); access.delete(r.access);
    return grantTokens(f.client_id, r.grant);
  }
  must(f.grant_type === GRANT, 'grant', 400, 'unsupported_grant_type');
  const d = devices.get(f.device_code);
  must(d && d.client === f.client_id, 'device', 400, 'invalid_grant');
  must(d.until > Date.now(), 'late', 400, 'expired_token');
  must(!opt.deny && d.answer !== 'no', 'declined', 400, 'access_denied');
  d.polls++;
  must(d.answer || (Number(opt.approve) && d.polls > Number(opt.approve)), 'not yet', 400, 'authorization_pending');
  devices.delete(f.device_code);
  return grantTokens(f.client_id, d.answer ?? both);
}

async function handle(req, res) {
  const parts = []; let size = 0;
  for await (const p of req) { size += p.length; if (size > 80 << 20) return req.destroy(); parts.push(p); }
  const body = Buffer.concat(parts), url = new URL(req.url, 'http://x'), at = req.method + ' ' + url.pathname;
  const send = (status, value) => { const b = value === undefined ? '' : JSON.stringify(value); res.writeHead(status, { 'content-type': 'application/json', 'cache-control': 'no-store' }); res.end(b); };
  const form = () => { must(req.headers['content-type']?.startsWith('application/x-www-form-urlencoded'), 'form'); return Object.fromEntries(new URLSearchParams(body.toString())); };
  try {
    if (at === 'GET /.well-known/oauth-authorization-server') return send(200, { issuer: origin, token_endpoint: origin + '/oauth/token', registration_endpoint: origin + '/oauth/register',
      authorization_endpoint: origin + '/authorize', device_authorization_endpoint: origin + '/oauth/device/code', grant_types_supported: ['authorization_code', 'refresh_token', GRANT] });
    if (at === 'POST /oauth/register') {
      const r = JSON.parse(body);
      must(r.token_endpoint_auth_method === 'none' && r.redirect_uris?.length === 1 && r.redirect_uris[0] === 'http://127.0.0.1/cifer-vault-device' && r.client_name, 'registration');
      const id = token(); clients.add(id); return send(201, { client_id: id });
    }
    if (at === 'POST /oauth/device/code') {
      const f = form(); must(clients.has(f.client_id), 'client');
      const code = [word(), word(), word()].join('-'), device = token();
      devices.set(device, { client: f.client_id, until: Date.now() + 600e3, polls: 0, code });
      return send(200, { device_code: device, user_code: code, verification_uri: (opt.lie === 'verify' ? 'https://elsewhere.example' : origin) + '/oauth/device', expires_in: 600, interval: 1 });
    }
    if (at === 'DELETE /oauth/device/code') { const f = form(); devices.delete(f.device_code); return send(204); }
    if (at === 'POST /oauth/token') return send(200, oauthToken(form()));
    if (at === 'DELETE /mcp/session') { const a = /^Bearer (\S+)$/.exec(req.headers.authorization ?? '')?.[1]; must(access.has(a), 'session', 401); access.delete(a); return send(204); }
    if (at === 'POST /mcp') return send(200, mcp(req, body));
    if (req.method === 'PUT' && url.pathname.startsWith('/ai-transfer/')) {
      const t = transfers.get(url.pathname.slice(13));
      must(t && !req.headers.authorization && body.length === t.bytes && sha(body) === t.sha256, 'transfer', 404);
      t.data = body; return send(204);
    }
    if (req.method === 'GET' && url.pathname.startsWith('/ai-download/')) {
      const f = downloads.get(url.pathname.slice(13)); downloads.delete(url.pathname.slice(13));
      must(f && !req.headers.authorization, 'gone', 404);
      res.writeHead(200, { 'content-type': 'application/octet-stream' });      // no length: arrives in chunks, like from a CDN
      return res.end(f.data);
    }
    // For the tests only.
    if (at === 'POST /__expire') { for (const a of access.values()) a.until = 0; return send(200, {}); }
    if (req.method === 'GET') { res.writeHead(200, { 'content-type': 'text/html' }); return res.end('<title>CIFER Vault (stand-in for tests)</title>'); }
    send(404, { error: 'not_found' });
  } catch (e) {
    if (e instanceof Refuse) return send(e.status, e.body);
    send(500, { error: 'server_error', error_description: String(e) });
  }
}

/** The person with the phone. */
const person = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://person'), parts = []; for await (const p of req) parts.push(p);
  const say = (status, value) => res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(value));
  await new Promise(done => setTimeout(done, Number(url.searchParams.get('after') ?? 0)));
  if (url.pathname === '/files') return say(200, { rooms: rooms.map(r => ({ name: r.name, files: r.files.map(f => ({ name: f.name, bytes: f.data.length, head: f.data.subarray(0, 60).toString('latin1') })) })) });
  if (url.pathname === '/end') { const ended = access.size; access.clear(); refresh.clear(); return say(200, { ended }); }
  const code = Buffer.concat(parts).toString(), d = [...devices.values()].find(d => d.code === code && d.until > Date.now());
  if (!d) return say(410, { error: 'That code is not valid any more.' });
  d.answer = url.pathname === '/decline' ? 'no' : first(url.searchParams.has('write'), url.searchParams.has('manage'));
  say(200, { shown: { code } });
});

const server = opt.cert ? https.createServer({ cert: readFileSync(opt.cert), key: readFileSync(opt.key), minVersion: 'TLSv1.3' }, handle) : http.createServer(handle);
server.listen(Number(opt.port), '127.0.0.1', () => person.listen(0, '127.0.0.1', () => {
  origin = opt.origin ?? (opt.cert ? 'https' : 'http') + '://127.0.0.1:' + server.address().port;
  console.log(JSON.stringify({ port: server.address().port, person: person.address().port, origin }));
}));
