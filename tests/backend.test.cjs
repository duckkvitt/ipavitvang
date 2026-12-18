const test = require('node:test');
const assert = require('node:assert/strict');
const { randomUUID, randomBytes } = require('node:crypto');
require('reflect-metadata');
const jwt = require('jsonwebtoken');
const { NativeAuthController } = require('../build/backend-check/dist/auth/native-auth.controller.js');
const { SessionsService } = require('../build/backend-check/dist/sessions/sessions.service.js');

function fixture() {
  const uid = randomUUID(), keyId = randomUUID(), parentId = randomUUID(), childId = randomUUID();
  const expires = new Date(Date.now() + 3600_000);
  const actor = { kind: 'user', id: uid, keyId, sessionId: parentId, name: 'Test user',
    role: 'USER', purpose: 'TOOL', keyProduct: 'FULL' };
  const parent = { id: parentId, user_id: uid, authenticated_key_id: keyId, purpose: 'TOOL', expires_at: expires, revoked_at: null };
  const user = { id: uid, status: 'ACTIVE', display_name: 'Test user' };
  const key = { id: keyId, user_id: uid, product: 'FULL', current_slot: 1, status: 'ACTIVE', expires_at: expires,
    used_at: new Date(), users: user };
  const logs = [], stored = new Map([[parentId, parent]]);
  const db = {
    $queryRaw: async () => [],
    sessions: { findUnique: async ({ where }) => stored.get(where.id) ?? null },
    users: { findUnique: async () => user },
    access_keys: { findUnique: async () => key },
    audit_logs: { create: async input => { logs.push(input.data); } },
  };
  db.$transaction = async work => work(db);
  const config = { jwtSecret: randomBytes(64).toString('hex') };
  const policies = { get: async () => ({ accessTokenTtl: 120 }) };
  let created = 0;
  const service = { createIn: async (tx, kind, id, kid, purpose) => {
    assert.equal(tx, db); assert.equal(kind, 'user'); assert.equal(id, uid); assert.equal(kid, keyId); assert.equal(purpose, 'TOOL');
    created++;
    stored.set(childId, { ...parent, id: childId });
    return { actor: { ...actor, sessionId: childId }, raw: `${childId}.${randomBytes(32).toString('base64url')}`, expires };
  } };
  const rate = { hit: async () => {} };
  const controller = new NativeAuthController(service, db, config, policies, rate);
  return { controller, actor, parent, key, user, config, db, policies, logs, stored,
    request: { actor, headers: { 'x-webkey-product': 'FULL' } }, created: () => created };
}

test('capability is explicit and checks run before consuming a key', () => {
  const f = fixture();
  assert.deepEqual(f.controller.capabilities(), { protocol: 1, product: 'FULL', independentGameSession: true });
  assert.equal(f.created(), 0);
});

test('new game session authenticates through the ORIGINAL SessionsService', async () => {
  const f = fixture();
  const usedAt = f.key.used_at;
  const result = await f.controller.gameSession(f.request);
  assert.equal(result.version, 2);
  assert.equal(result.uid, f.actor.id);
  assert.equal(result.keyId, f.actor.keyId);
  const decoded = jwt.verify(result.cookies.wk_user_access, f.config.jwtSecret, {
    algorithms: ['HS256'], issuer: 'webkey-api', audience: 'webkey-portal' });
  assert.notEqual(decoded.sid, f.actor.sessionId);
  const original = new SessionsService(f.db, f.config, f.policies);
  const authenticated = await original.authenticate({ cookies: { wk_user_access: result.cookies.wk_user_access }, headers: {} }, 'user');
  assert.equal(authenticated.id, f.actor.id);
  assert.equal(authenticated.purpose, 'TOOL');
  assert.equal(authenticated.keyProduct, 'FULL');
  assert.equal(f.key.used_at, usedAt, 'single-use activation marker was not changed');
  assert.equal(f.logs[0].action, 'NATIVE_GAME_SESSION_CREATED');
  assert.ok(!JSON.stringify(f.logs).includes(result.cookies.wk_user_refresh), 'no refresh token in audit');
});

for (const [name, mutate] of [
  ['portal session', f => { f.actor.purpose = 'PORTAL'; }],
  ['skin camera session', f => { f.actor.keyProduct = 'SKIN_CAMERA'; }],
  ['skin camera header', f => { f.request.headers['x-webkey-product'] = 'SKIN_CAMERA'; }],
  ['revoked parent after guard', f => { f.parent.revoked_at = new Date(); }],
  ['expired parent after guard', f => { f.parent.expires_at = new Date(0); }],
  ['parent bound to other key', f => { f.parent.authenticated_key_id = randomUUID(); }],
  ['locked user', f => { f.user.status = 'LOCKED'; }],
  ['revoked key', f => { f.key.status = 'REVOKED'; }],
  ['locked key', f => { f.key.status = 'LOCKED'; }],
  ['reset key', f => { f.key.current_slot = null; }],
  ['expired key', f => { f.key.expires_at = new Date(0); }],
  ['wrong key product', f => { f.key.product = 'SKIN_CAMERA'; }],
  ['key not fully logged in', f => { f.key.used_at = null; }],
  ['key belonging to someone else', f => { f.key.user_id = randomUUID(); }],
]) {
  test(`denies ${name}`, async () => {
    const f = fixture(); mutate(f);
    await assert.rejects(() => f.controller.gameSession(f.request));
    assert.equal(f.created(), 0);
  });
}

test('game-session route requires the existing user guard', () => {
  const method = NativeAuthController.prototype.gameSession;
  assert.equal(Reflect.getMetadata('actor-kind', method), 'user');
  assert.ok(Reflect.getMetadata('__guards__', method).length > 0);
});
