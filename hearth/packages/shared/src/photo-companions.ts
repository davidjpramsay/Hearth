import { z } from 'zod';
import { ConnectionCodeSchema } from './connection-codes.js';
import { OpaqueIdSchema, TimestampSchema } from './schemas.js';

// Native DTOs are checked against the same language-neutral examples as these contracts.
export const PhotoCompanionCommandSchema = z.object({ requestId: OpaqueIdSchema }).strict();
export const PhotoCompanionApprovalSchema = PhotoCompanionCommandSchema.extend({
  code: ConnectionCodeSchema,
  label: z
    .string()
    .trim()
    .min(1)
    .max(40)
    .refine((value) => !/[\p{Cc}\p{Cf}]/u.test(value)),
});
export const PhotoCompanionPairingSchema = z
  .object({ code: ConnectionCodeSchema, expiresAt: TimestampSchema })
  .strict();
export const PhotoCompanionSessionSchema = z
  .object({ state: z.enum(['waiting', 'connected']) })
  .strict();
export const PhotoCompanionDeviceSchema = z
  .object({
    id: OpaqueIdSchema,
    label: z.string().min(1).max(40),
    approvedAt: TimestampSchema,
    active: z.boolean(),
  })
  .strict();
export const PhotoCompanionDevicesSchema = z.array(PhotoCompanionDeviceSchema);
export const PhotoVisibilitySchema = PhotoCompanionCommandSchema.extend({
  uploadId: OpaqueIdSchema,
  visible: z.boolean(),
  revision: z.number().int().positive().safe(),
});
export const PhotoVisibilityReceiptSchema = z.object({ accepted: z.literal(true) }).strict();
export type PhotoVisibility = z.infer<typeof PhotoVisibilitySchema>;
export const PhotoCompanionDisconnectedSchema = z
  .object({ disconnected: z.literal(true) })
  .strict();
export const PhotoCompanionUploadSchema = z
  .object({
    accepted: z.literal(true),
    duplicate: z.boolean(),
    replayed: z.boolean(),
  })
  .strict();

export type PhotoCompanionApproval = z.infer<typeof PhotoCompanionApprovalSchema>;
export type PhotoCompanionDevice = z.infer<typeof PhotoCompanionDeviceSchema>;
