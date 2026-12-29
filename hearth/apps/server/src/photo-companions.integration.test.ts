import { randomBytes } from 'node:crypto';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import Database from 'better-sqlite3';
import sharp from 'sharp';
import { afterEach, describe, expect, it } from 'vitest';
import { SqliteAdminRepository, credentialHash } from './admin-repository.js';
import { buildServer } from './app.js';
import { CompanionAuthService, type CompanionAuthConfiguration } from './companion-auth.js';
import { applyMigrations } from './database.js';
import { SynologyFolderPhotoSourceProvider } from './integrations/synology-photo-source.js';
import { ModulesService } from './modules-repository.js';
import { PhoneConnectionService } from './phone-connections.js';
import { PhotoCompanions } from './photo-companions.js';
import { PhotoService } from './photo-repository.js';

const native = '/api/v1/photo-companion';
const origin = 'https://hearth.example.test';
const apps: ReturnType<typeof buildServer>[] = [];
const folders: string[] = [];
afterEach(async () => {
  for (const app of apps.splice(0)) await app.close();
  for (const folder of folders.splice(0)) await rm(folder, { recursive: true });
});

async function fixture() {
  let time = Date.parse('2026-12-28T00:00:00Z');
  const now = () => new Date(time);
  const root = await mkdtemp(join(tmpdir(), 'photo-companion-test-'));
  folders.push(root);
  const db = new Database(':memory:');
  applyMigrations(db);
  const key = 'fixture_owner_key_0123456789abcdef0123456789abcdef';
  const config: CompanionAuthConfiguration = {
    mode: 'private',
    rpId: 'hearth.example.test',
    origin,
    secureCookie: true,
    readFirstUseCode: async () => key,
    consumeFirstUseCode: async () => undefined,
    now,
  };
  const auth = new CompanionAuthService(db, config);
  const phones = new PhoneConnectionService(db, auth, config);
  const owner = await phones.ownerClaim(
    {
      ownerKey: key,
      phoneName: 'Test controller',
      householdName: 'Test home',
      adultName: 'Alex',
      timezone: 'Australia/Perth',
    },
    'local',
    () => undefined,
  );
  const home = owner.session.householdId;
  const admin = new SqliteAdminRepository(db, { seedDemo: false, now });
  const modules = new ModulesService(db, now);
  const grants = () =>
    new PhotoCompanions(admin, {
      database: db,
      now,
      assertApproval: (ref) => phones.assertApprovalReference(ref),
    });
  const provider = new SynologyFolderPhotoSourceProvider(
    db,
    {
      sourceDirectory: null,
      derivativeDirectory: join(root, 'derivatives'),
      uploadDirectory: join(root, 'uploads'),
      collectionName: 'Test',
      scanIntervalMs: 0,
    },
    { now },
  );
  const photoRepository = new PhotoService(provider, {
    adminRepository: admin,
    database: db,
    clock: { now },
  });
  const app = buildServer({
    logger: false,
    demoMode: false,
    phoneConnections: phones,
    companionAuth: auth,
    photoCompanions: grants(),
    modules,
    adminRepository: admin,
    photoRepository,
    runtime: { mode: 'private', householdId: home, clock: { now } },
  });
  apps.push(app);
  const base = '/api/v1/households/' + home;
  const adult = { origin, cookie: phones.cookie(owner.token).split(';')[0]! };
  const command = { requestId: 'request_photo_fixture' };
  const post = (
    url: string,
    headers: Record<string, string>,
    payload: Record<string, unknown> | Buffer = command,
  ) => app.inject({ method: 'POST', url, headers, payload });
  const bytes = await sharp({
    create: { width: 160, height: 100, channels: 3, background: '#306a56' },
  })
    .jpeg()
    .toBuffer();
  const phone = (name: string) => {
    const secret = 'hp_' + randomBytes(32).toString('base64url');
    const headers = { authorization: 'HearthPhoto ' + secret };
    const uploadHeaders = {
      ...headers,
      'content-type': 'image/jpeg',
      'x-hearth-request-id': 'request_same',
    };
    const start = () => post(native + '/pairings', headers);
    const approve = (code: string) =>
      post(base + '/photo-companions/approvals', adult, {
        code,
        label: name,
        requestId: 'request_approve_' + name,
      });
    const connect = async () => {
      const first = await start();
      expect(first.statusCode).toBe(200);
      const result = await approve(first.json().code);
      expect(result.statusCode).toBe(200);
      return result.json().id as string;
    };
    return {
      secret,
      headers,
      start,
      approve,
      connect,
      uploadHeaders,
      session: () => app.inject({ url: native + '/session', headers }),
      send: () => post(native + '/uploads', uploadHeaders, bytes),
      visibility: (visible: boolean, revision: number, uploadId = 'request_same') =>
        post(native + '/visibility', headers, {
          visible,
          revision,
          uploadId,
          requestId: 'request_update_' + revision,
        }),
    };
  };
  return {
    db,
    app,
    base,
    adult,
    home,
    command,
    post,
    phone,
    pairScreen: async () => {
      const secret = randomBytes(32).toString('base64url');
      const pairing = await admin.createPairing(
        'Test screen',
        'request_screen_begin',
        credentialHash(secret),
        '0.1.0-test',
      );
      await admin.approvePairing(
        home,
        owner.session.memberId,
        pairing.code,
        'request_screen_approve',
      );
      await admin.exchangeTvPairing(pairing.id, secret, 'request_screen_exchange');
      return { authorization: 'Bearer ' + secret };
    },
    grants,
    bytes,
    seedLegacyPhoto: () =>
      provider.uploadPhoto(home, {
        bytes,
        actorId: owner.session.memberId,
        capturedAt: null,
        mimeType: 'image/jpeg',
      }),
    advance: (ms: number) => {
      time += ms;
    },
  };
}

describe('photo-only Hearth Companion', () => {
  it('separates two installs, deduplicates managed JPEGs and survives restart without private values', async () => {
    const h = await fixture();
    const one = h.phone('blue'),
      two = h.phone('green');
    const start = await one.start();
    expect(start.json().code).toMatch(/^[A-HJ-NP-Z]{6}$/);
    expect((await one.start()).json()).toEqual(start.json());
    expect((await one.session()).json()).toEqual({ state: 'waiting' });
    expect((await one.send()).statusCode).toBe(401);
    const result = await one.approve(start.json().code);
    expect(result.statusCode).toBe(200);
    expect((await one.approve(start.json().code)).json()).toEqual(result.json());
    expect((await two.approve(start.json().code)).statusCode).toBe(403);
    await two.connect();
    expect(h.grants().session(h.home, one.secret)).toEqual({ state: 'connected' });
    expect(() => h.grants().authenticate('other_household', one.secret)).toThrow();
    const first = await one.send();
    expect(first.statusCode).toBe(200);
    expect(first.json()).toEqual({ accepted: true, duplicate: false, replayed: false });
    expect((await one.send()).json()).toEqual({ accepted: true, duplicate: false, replayed: true });
    expect((await two.send()).json()).toEqual({ accepted: true, duplicate: true, replayed: false });
    expect(
      h.db
        .prepare(
          "SELECT json_array_length(response_json, '$.status.photos') AS n FROM command_receipts WHERE command_type='photo-asset:upload'",
        )
        .all(),
    ).toEqual([{ n: 0 }, { n: 0 }]);
    const list = await h.app.inject({ url: h.base + '/photo-companions', headers: h.adult });
    expect(list.json()).toHaveLength(2);
    expect(h.db.prepare('SELECT COUNT(*) n FROM photo_managed_uploads').get()).toEqual({ n: 1 });
    expect(
      h.db
        .prepare("SELECT COUNT(*) n FROM audit_events WHERE action_type='photo.companion.approve'")
        .get(),
    ).toEqual({ n: 2 });
    const serialised = JSON.stringify([
      list.json(),
      h.db.prepare('SELECT * FROM photo_companions').all(),
      h.db.prepare('SELECT * FROM audit_events').all(),
    ]);
    for (const value of [start.json().code, one.secret, two.secret, h.adult.cookie])
      expect(serialised).not.toContain(value);
    const revoke = h.base + '/photo-companions/' + result.json().id + '/revocations';
    for (let i = 0; i < 2; i++)
      expect((await h.post(revoke, h.adult)).json()).toEqual({ disconnected: true });
    expect((await one.send()).statusCode).toBe(401);
    expect(() => h.grants().authenticate(h.home, one.secret)).toThrow();
    expect((await two.session()).json()).toEqual({ state: 'connected' });
    expect((await h.post(native + '/disconnect', two.headers)).statusCode).toBe(200);
    expect((await two.session()).statusCode).toBe(401);
    expect(h.db.prepare('SELECT COUNT(*) n FROM photo_managed_uploads').get()).toEqual({ n: 1 });
  });
  it('a paired screen can only display visible photos, even with an old URL and adult cookie', async () => {
    const h = await fixture();
    const phone = h.phone('paired');
    const screen = await h.pairScreen();
    const pairing = await phone.start();
    const attempt = await h.post(
      h.base + '/photo-companions/approvals',
      { origin, ...screen },
      { code: pairing.json().code, label: 'Phone', requestId: 'request_tv_approval' },
    );
    expect(attempt.statusCode).toBeGreaterThanOrEqual(400);
    expect((await phone.session()).json()).toEqual({ state: 'waiting' });
    await phone.connect();
    expect((await phone.send()).statusCode).toBe(200);
    const asset = h.db.prepare('SELECT id FROM photo_assets').get() as { id: string };
    const fetch = (variant: string, headers: Record<string, string>) =>
      h.app.inject({ url: h.base + '/photo-assets/' + asset.id + '/' + variant, headers });
    for (const variant of ['display', 'thumbnail'])
      expect((await fetch(variant, screen)).statusCode).toBe(200);
    await phone.visibility(false, 1);
    for (const variant of ['display', 'thumbnail']) {
      expect((await fetch(variant, screen)).statusCode).toBe(404);
    }
    expect((await fetch('thumbnail', h.adult)).statusCode).toBe(200);
    await phone.visibility(true, 2);
    expect((await fetch('display', screen)).statusCode).toBe(200);
    await phone.visibility(false, 3);
    // Mixing credentials deliberately retires the retained adult session.
    expect((await fetch('thumbnail', { ...h.adult, ...screen })).statusCode).toBe(404);
    expect((await phone.session()).statusCode).toBe(401);
  });

  it('hides only the last shared copy, supports re-hearting and ignores late changes', async () => {
    const h = await fixture();
    const one = h.phone('one');
    const two = h.phone('two');
    await one.connect();
    await two.connect();
    expect((await one.send()).statusCode).toBe(200);
    const row = () =>
      h.db.prepare('SELECT id, hidden FROM photo_assets').get() as { id: string; hidden: number };
    expect((await two.visibility(false, 10)).json()).toEqual({ accepted: true });
    expect(row().hidden).toBe(0);
    expect((await one.visibility(false, 1)).json()).toEqual({ accepted: true });
    expect(row().hidden).toBe(1);
    expect((await one.send()).json().replayed).toBe(true);
    expect(row().hidden).toBe(1);
    const derivative = h.base + '/photo-assets/' + row().id;
    expect(
      (await h.app.inject({ url: derivative + '/display', headers: h.adult })).statusCode,
    ).toBe(404);
    expect(
      (await h.app.inject({ url: derivative + '/thumbnail', headers: h.adult })).statusCode,
    ).toBe(200);
    expect((await two.send()).json().duplicate).toBe(true);
    expect(row().hidden).toBe(0);
    await two.visibility(false, 1);
    expect(row().hidden).toBe(1);
    await one.visibility(true, 3);
    await one.visibility(false, 2);
    await one.visibility(true, 3);
    expect(row().hidden).toBe(0);
    expect(
      h.db
        .prepare(
          "SELECT COUNT(*) n FROM audit_events WHERE action_type='photo.companion.visibility'",
        )
        .get(),
    ).toEqual({ n: 3 });
    expect(
      (
        await h.post(derivative + '/curation-actions', h.adult, {
          action: 'hide',
          requestId: 'request_manual_hide',
        })
      ).statusCode,
    ).toBe(200);
    await one.visibility(true, 4);
    expect(row().hidden).toBe(1);
    expect(h.db.prepare('SELECT COUNT(*) n FROM photo_companion_shares').get()).toEqual({ n: 0 });
  });
  it.each([true, false])(
    'protects previously uploaded photos across duplicates (legacy photo first %s)',
    async (manualFirst) => {
      const h = await fixture();
      const photo = h.phone('phone');
      await photo.connect();
      if (manualFirst) expect(await h.seedLegacyPhoto()).not.toBeNull();
      expect((await photo.send()).statusCode).toBe(200);
      await photo.visibility(false, 1);
      if (!manualFirst) expect(await h.seedLegacyPhoto()).not.toBeNull();
      await photo.visibility(false, 2);
      expect(h.db.prepare('SELECT hidden FROM photo_assets').all()).toEqual([{ hidden: 0 }]);
      expect(h.db.prepare('SELECT * FROM photo_companion_shares').all()).toEqual([]);
    },
  );
  it('accepts only a paired iPhone for new pictures and preserves the native size limit', async () => {
    const h = await fixture();
    const phone = h.phone('phone');
    await phone.connect();
    const headers = {
      ...h.adult,
      'content-type': 'image/jpeg',
      'x-hearth-request-id': 'request_manual',
    };
    expect((await h.post(h.base + '/photo-uploads', headers, h.bytes)).statusCode).toBe(404);
    expect((await h.post(native + '/uploads', headers, h.bytes)).statusCode).toBeGreaterThanOrEqual(
      400,
    );
    const tooLarge = await h.post(
      native + '/uploads',
      phone.uploadHeaders,
      Buffer.alloc(25 * 1024 * 1024 + 1),
    );
    expect(tooLarge.statusCode).toBe(413);
    expect(h.db.prepare('SELECT COUNT(*) n FROM photo_assets').get()).toEqual({ n: 0 });
    expect((await phone.send()).json()).toEqual({
      accepted: true,
      duplicate: false,
      replayed: false,
    });
    expect((await phone.send()).json().replayed).toBe(true);
    const library = (
      await h.app.inject({ url: h.base + '/photo-source', headers: h.adult })
    ).json();
    expect(library.upload).toMatchObject({ enabled: false, acceptedFormats: [] });
    expect(library.photos).toHaveLength(1);
    expect(
      h.db.prepare("SELECT COUNT(*) n FROM audit_events WHERE action_type='photo.upload'").get(),
    ).toEqual({ n: 1 });
  });
  it('fails closed across credential types, browser origins, codes, byte formats and module state', async () => {
    const h = await fixture();
    const phone = h.phone('phone');
    const start = await phone.start();
    const payload = { code: start.json().code, label: 'Phone', requestId: 'request_one' };
    for (const headers of [
      {},
      { ...h.adult, origin: 'https://wrong.example' },
      { origin, authorization: 'Bearer invalid' },
      { ...h.adult, ...phone.headers },
    ]) {
      expect(
        (await h.post(h.base + '/photo-companions/approvals', headers, payload)).statusCode,
      ).toBeGreaterThanOrEqual(400);
    }
    await phone.connect();
    for (const url of [
      h.base + '/admin',
      h.base + '/photos',
      h.base + '/photo-companions',
      '/api/v1/home-assistant/state',
      '/api/v1/auth/status',
    ])
      expect((await h.app.inject({ url, headers: phone.headers })).statusCode).toBe(403);
    for (const headers of [
      { ...phone.headers, origin },
      { ...phone.headers, cookie: h.adult.cookie },
      { authorization: 'Bearer screen' },
      { authorization: 'HearthAutomation ha_' + 'A'.repeat(43) },
    ])
      expect(
        (await h.post(native + '/uploads', { ...phone.uploadHeaders, ...headers }, h.bytes))
          .statusCode,
      ).toBeGreaterThanOrEqual(400);
    expect(
      (await h.post(native + '/uploads', phone.uploadHeaders, Buffer.from('no jpeg'))).statusCode,
    ).toBe(400);
    expect(
      (
        await h.post(
          native + '/uploads',
          { ...phone.uploadHeaders, 'content-type': 'image/png' },
          h.bytes,
        )
      ).statusCode,
    ).toBe(400);
    expect(
      (
        await h.app.inject({
          method: 'PUT',
          url: h.base + '/modules/photos',
          headers: h.adult,
          payload: { ...h.command, enabled: false },
        })
      ).statusCode,
    ).toBe(200);
    expect((await phone.send()).json().error.code).toBe('MODULE_DISABLED');
    expect((await phone.session()).statusCode).toBe(403);
    expect(h.db.prepare('SELECT COUNT(*) n FROM photo_assets').get()).toEqual({ n: 0 });
  });
  it('never approves a sharing request using adult access retained by a shared TV', async () => {
    const h = await fixture();
    const phone = h.phone('screen');
    const pending = await phone.start();
    const result = await h.post(
      h.base + '/photo-companions/approvals',
      { ...h.adult, authorization: 'Bearer invalid' },
      { code: pending.json().code, label: 'Phone', requestId: 'request_screen' },
    );
    expect(result.statusCode).toBeGreaterThanOrEqual(400);
    expect((await phone.session()).json()).toEqual({ state: 'waiting' });
    expect((await phone.send()).statusCode).toBe(401);
  });
  it('cancels a pending code immediately and limits repeated requests', async () => {
    const h = await fixture();
    const phone = h.phone('pending');
    const first = await phone.start();
    expect((await h.post(native + '/disconnect', phone.headers)).json()).toEqual({
      disconnected: true,
    });
    expect((await phone.approve(first.json().code)).statusCode).toBe(403);
    expect((await phone.session()).statusCode).toBe(401);
    for (let i = 1; i < 12; i++) expect((await phone.start()).statusCode).toBe(200);
    expect((await phone.start()).statusCode).toBe(403);
    h.advance(301000);
    expect((await phone.start()).statusCode).toBe(200);
  });
  it('expires unused codes and stops the instant the approving phone loses authority', async () => {
    const h = await fixture();
    const one = h.phone('old');
    const code = (await one.start()).json().code;
    h.advance(301000);
    expect((await one.approve(code)).statusCode).toBe(403);
    expect((await one.session()).statusCode).toBe(401);
    const live = h.phone('active');
    await live.connect();
    h.db.prepare("UPDATE controller_phone_connections SET revoked_at='now'").run();
    expect((await live.session()).statusCode).toBe(401);
    expect((await live.send()).statusCode).toBe(401);
  });
});
