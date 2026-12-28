import fixture from '../fixtures/photo-companion-v1.json' with { type: 'json' };
import { expect, it } from 'vitest';
import {
  PhotoCompanionCommandSchema,
  PhotoCompanionPairingSchema,
  PhotoCompanionSessionSchema,
  PhotoCompanionUploadSchema,
  PhotoVisibilitySchema,
  PhotoVisibilityReceiptSchema,
  PhotoCompanionDisconnectedSchema,
} from './photo-companions.js';

it('accepts exactly the native wire fixtures without private fields', () => {
  const values: Record<string, object> = fixture;
  const contracts = {
    command: PhotoCompanionCommandSchema,
    pairing: PhotoCompanionPairingSchema,
    waiting: PhotoCompanionSessionSchema,
    connected: PhotoCompanionSessionSchema,
    accepted: PhotoCompanionUploadSchema,
    duplicate: PhotoCompanionUploadSchema,
    replayed: PhotoCompanionUploadSchema,
    visibility: PhotoVisibilitySchema,
    visibilityReceipt: PhotoVisibilityReceiptSchema,
    disconnected: PhotoCompanionDisconnectedSchema,
  };
  expect(Object.keys(values)).toEqual(Object.keys(contracts));
  for (const [key, schema] of Object.entries(contracts)) {
    expect(schema.parse(values[key])).toEqual(values[key]);
    expect(schema.safeParse({ ...values[key], localIdentifier: 'forbidden' }).success).toBe(false);
  }
});
