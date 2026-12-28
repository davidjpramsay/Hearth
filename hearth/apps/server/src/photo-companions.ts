import { createHash, randomUUID } from 'node:crypto';
import type Database from 'better-sqlite3';
import type { PhotoCompanionApproval, PhotoCompanionDevice, PhotoVisibility } from '@hearth/shared';
import type { AdminRepository } from './admin-repository.js';
import { createConnectionCode } from './connection-codes.js';
import type { PhoneApprovalReference } from './phone-connections.js';
import { RepositoryError } from './repository.js';

type Pending = { home: string; requestId: string; code: string; expiresAt: string };
type Grant = {
  id: string;
  household_id: string;
  member_id: string;
  connection_id: string;
  session_hash: string;
  secret_hash: string;
  label: string;
  approved_at: string;
  approval_request: string;
  approval_hash: string;
  revoked_at: string | null;
};

const digest = (value: string) => createHash('sha256').update(value).digest('hex');
const lifetime = 5 * 60_000;
const reject = (): never => {
  throw new RepositoryError('UNAUTHENTICATED', 'Connect this iPhone again in Manage photos.');
};
const unavailable = (): never => {
  throw new RepositoryError(
    'FORBIDDEN',
    'Check the six letters or start again in Hearth Companion.',
  );
};

/** A code locates a pending request. Only the original phone knows the random upload secret.
 * A restart forgets pending codes, never active grants or revocations. */
export class PhotoCompanions {
  private readonly pending = new Map<string, Pending>();
  private readonly attempts = new Map<string, { count: number; until: number }>();
  private readonly demo = new Map<string, Grant>();
  constructor(
    private readonly admin: AdminRepository,
    private readonly options: {
      database?: Database.Database;
      now: () => Date;
      assertApproval: (reference: PhoneApprovalReference) => void;
    },
  ) {}

  start(home: string, secret: string, requestId: string, address: string) {
    this.clean();
    this.limit('start', address);
    const key = digest(secret);
    const existing = this.pending.get(key);
    if (existing) {
      if (existing.home !== home || existing.requestId !== requestId) return unavailable();
      return { code: existing.code, expiresAt: existing.expiresAt };
    }
    if (this.pending.size >= 64 || this.byKey(key)) return unavailable();
    let code = createConnectionCode();
    for (let i = 0; Array.from(this.pending.values()).some((p) => p.code === code); i++) {
      if (i >= 10) return unavailable();
      code = createConnectionCode();
    }
    const expiresAt = new Date(this.options.now().getTime() + lifetime).toISOString();
    this.pending.set(key, { home, code, requestId, expiresAt });
    return { code, expiresAt };
  }

  session(home: string, secret: string) {
    this.clean();
    if (this.pending.get(digest(secret))?.home === home) return { state: 'waiting' as const };
    this.authenticate(home, secret);
    return { state: 'connected' as const };
  }

  authenticate(home: string, secret: string) {
    const grant = this.byKey(digest(secret));
    if (!grant || grant.household_id !== home || !this.live(grant)) return reject();
    return { id: grant.id, memberId: grant.member_id };
  }

  // Reserve a per-device namespace. No Photos identifier is used as a command ID.
  uploadRequest(deviceId: string, requestId: string) {
    return 'photo_ios_' + digest(deviceId + '\0' + requestId);
  }

  // No gallery lookup is exposed. Unknown, deleted, manually managed and stale shares
  // all receive the same acknowledgement and have no effect on the household.
  setVisibility(home: string, secret: string, command: PhotoVisibility): string | null {
    const device = this.authenticate(home, secret);
    const db = this.options.database;
    if (!db) return null;
    const request = this.uploadRequest(device.id, command.uploadId);
    return db.transaction(() => {
      const row = db
        .prepare(
          `UPDATE photo_companion_shares SET visible=?, revision=?
         WHERE upload_request=? AND revision<? AND asset_id IN
           (SELECT asset_id FROM photo_managed_uploads WHERE household_id=?)
         RETURNING asset_id`,
        )
        .get(command.visible ? 1 : 0, command.revision, request, command.revision, home) as
        { asset_id: string } | undefined;
      if (!row) return null;
      const change = db
        .prepare(
          `UPDATE photo_assets SET hidden = NOT EXISTS (
           SELECT 1 FROM photo_companion_shares WHERE asset_id=? AND visible=1
         ) WHERE id=? RETURNING hidden`,
        )
        .get(row.asset_id, row.asset_id);
      if (!change) throw new RepositoryError('COMMAND_FAILED', 'Could not update this photo.');
      this.admin.recordActivity(
        home,
        {
          id: 'audit_photo_' + randomUUID(),
          actorType: 'member',
          actorId: device.memberId,
          source: 'companion',
          action: 'photo.companion.visibility',
          targetId: row.asset_id,
          occurredAt: this.options.now().toISOString(),
          result: 'succeeded',
        },
        this.uploadRequest(device.id, 'visibility_' + command.requestId),
      );
      return row.asset_id;
    })();
  }

  list(home: string) {
    return this.grants(home)
      .filter((g) => !g.revoked_at)
      .map((g) => this.view(g));
  }

  approve(input: PhotoCompanionApproval, ref: PhoneApprovalReference, address: string) {
    this.clean();
    this.limit('approve', address);
    this.options.assertApproval(ref);
    const fingerprint = digest(JSON.stringify([ref.connectionId, input.code, input.label]));
    const grants = this.grants(ref.householdId);
    const prior = grants.find((g) => g.approval_request === input.requestId);
    if (prior) {
      if (prior.approval_hash !== fingerprint || !this.live(prior)) return unavailable();
      return this.view(prior);
    }
    const match = Array.from(this.pending).find(
      ([, p]) => p.home === ref.householdId && p.code === input.code,
    );
    if (!match) return unavailable();
    if (grants.filter((g) => !g.revoked_at).length >= 20)
      throw new RepositoryError('CONFLICT', 'Remove an unused iPhone photo connection first.');
    const grant: Grant = {
      id: 'photo_device_' + randomUUID(),
      household_id: ref.householdId,
      member_id: ref.memberId,
      connection_id: ref.connectionId,
      session_hash: ref.sessionHash,
      secret_hash: match[0],
      label: input.label,
      approved_at: this.options.now().toISOString(),
      approval_request: input.requestId,
      approval_hash: fingerprint,
      revoked_at: null,
    };
    this.record(grant, ref.memberId, input.requestId);
    this.pending.delete(match[0]);
    return this.view(grant);
  }

  stopSharing(home: string, secret: string, requestId: string) {
    const key = digest(secret);
    if (this.pending.get(key)?.home === home) {
      this.pending.delete(key);
      return { disconnected: true as const };
    }
    const device = this.authenticate(home, secret);
    return this.disconnect(home, device.id, device.memberId, requestId);
  }

  disconnect(home: string, deviceId: string, actorId: string, requestId: string) {
    const grant = this.grants(home).find((g) => g.id === deviceId);
    if (!grant) throw new RepositoryError('NOT_FOUND', 'This iPhone is no longer connected.');
    if (!grant.revoked_at)
      this.record({ ...grant, revoked_at: this.options.now().toISOString() }, actorId, requestId);
    return { disconnected: true as const };
  }

  reset() {
    this.pending.clear();
    this.demo.clear();
    this.attempts.clear();
  }

  private byKey(key: string) {
    const db = this.options.database;
    if (!db) return this.demo.get(key);
    return db.prepare('SELECT * FROM photo_companions WHERE secret_hash=?').get(key) as
      Grant | undefined;
  }

  private grants(home: string): Grant[] {
    const db = this.options.database;
    return db
      ? (db
          .prepare('SELECT * FROM photo_companions WHERE household_id=? ORDER BY approved_at,id')
          .all(home) as Grant[])
      : Array.from(this.demo.values()).filter((g) => g.household_id === home);
  }

  private live(grant: Grant) {
    if (grant.revoked_at) return false;
    try {
      this.options.assertApproval({
        householdId: grant.household_id,
        memberId: grant.member_id,
        connectionId: grant.connection_id,
        sessionHash: grant.session_hash,
      });
      return true;
    } catch (error) {
      if (error instanceof RepositoryError) return false;
      throw error;
    }
  }

  private view(grant: Grant): PhotoCompanionDevice {
    return {
      id: grant.id,
      label: grant.label,
      approvedAt: grant.approved_at,
      active: this.live(grant),
    };
  }

  private record(grant: Grant, actorId: string, requestId: string) {
    const db = this.options.database;
    const commit = () => {
      if (db) {
        if (grant.revoked_at)
          db.prepare('UPDATE photo_companions SET revoked_at=? WHERE id=? AND household_id=?').run(
            grant.revoked_at,
            grant.id,
            grant.household_id,
          );
        else
          db.prepare(
            `INSERT INTO photo_companions
          (id,household_id,member_id,connection_id,session_hash,secret_hash,label,approved_at,approval_request,approval_hash)
          VALUES (@id,@household_id,@member_id,@connection_id,@session_hash,@secret_hash,@label,@approved_at,@approval_request,@approval_hash)`,
          ).run(grant);
      }
      this.admin.recordActivity(
        grant.household_id,
        {
          id: 'audit_photo_' + randomUUID(),
          actorType: 'member',
          actorId,
          source: 'companion',
          action: grant.revoked_at ? 'photo.companion.disconnect' : 'photo.companion.approve',
          targetId: grant.id,
          occurredAt: grant.revoked_at ?? grant.approved_at,
          result: 'succeeded',
        },
        requestId,
      );
    };
    if (db) db.transaction(commit)();
    else {
      commit();
      this.demo.set(grant.secret_hash, grant);
    }
  }

  private clean() {
    const now = this.options.now();
    for (const [key, row] of this.pending)
      if (row.expiresAt <= now.toISOString()) this.pending.delete(key);
    for (const [key, row] of this.attempts)
      if (row.until <= now.getTime()) this.attempts.delete(key);
  }

  private limit(action: string, ip: string) {
    for (const key of [action, action + ':' + ip.slice(0, 100)]) {
      const row = this.attempts.get(key) ?? {
        count: 0,
        until: this.options.now().getTime() + lifetime,
      };
      if (
        row.count >= (key === action ? 150 : 12) ||
        (!this.attempts.has(key) && this.attempts.size >= 512)
      )
        return unavailable();
      row.count++;
      this.attempts.set(key, row);
    }
  }
}
