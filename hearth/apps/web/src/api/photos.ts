import {
  PhotoCompanionDeviceSchema,
  PhotoCompanionDevicesSchema,
  PhotoCompanionDisconnectedSchema,
  type PhotoCompanionApproval,
  PhotoCurationCommandResultSchema,
  PhotoDeletionCommandResultSchema,
  PhotoGallerySchema,
  PhotoSourceIndexStatusSchema,
  PhotoSourceRefreshResultSchema,
  type PhotoCurationAction,
  type PhotoCurationCommandResult,
  type PhotoDeletionCommandResult,
  type PhotoSourceIndexStatus,
  type PhotoSourceRefreshResult,
} from '@hearth/shared';

import { demoAdminHeaders, householdApiBase, request } from './core';

export const photosApi = {
  getPhotoCompanions: () =>
    request(`${householdApiBase()}/photo-companions`, PhotoCompanionDevicesSchema, {
      headers: demoAdminHeaders,
    }),
  approvePhotoCompanion: (approval: PhotoCompanionApproval) =>
    request(`${householdApiBase()}/photo-companions/approvals`, PhotoCompanionDeviceSchema, {
      method: 'POST',
      headers: demoAdminHeaders,
      body: JSON.stringify(approval),
    }),
  disconnectPhotoCompanion: ({ deviceId, requestId }: { deviceId: string; requestId: string }) =>
    request(
      `${householdApiBase()}/photo-companions/${deviceId}/revocations`,
      PhotoCompanionDisconnectedSchema,
      {
        method: 'POST',
        headers: demoAdminHeaders,
        body: JSON.stringify({ requestId }),
      },
    ),
  getPhotos: () => request(`${householdApiBase()}/photos`, PhotoGallerySchema),
  getPhotoSource: (): Promise<PhotoSourceIndexStatus> =>
    request(`${householdApiBase()}/photo-source`, PhotoSourceIndexStatusSchema, {
      headers: demoAdminHeaders,
    }),
  refreshPhotoSource: (requestId: string): Promise<PhotoSourceRefreshResult> =>
    request(
      `${householdApiBase()}/photo-source/refreshes`,
      PhotoSourceRefreshResultSchema,
      {
        method: 'POST',
        headers: demoAdminHeaders,
        body: JSON.stringify({ requestId }),
      },
      120_000,
    ),
  updatePhotoCuration: (
    assetId: string,
    action: PhotoCurationAction,
    requestId: string,
  ): Promise<PhotoCurationCommandResult> =>
    request(
      `${householdApiBase()}/photo-assets/${assetId}/curation-actions`,
      PhotoCurationCommandResultSchema,
      {
        method: 'POST',
        headers: demoAdminHeaders,
        body: JSON.stringify({ requestId, action }),
      },
    ),
  deleteManagedPhoto: (assetId: string, requestId: string): Promise<PhotoDeletionCommandResult> =>
    request(
      `${householdApiBase()}/photo-assets/${assetId}/deletions`,
      PhotoDeletionCommandResultSchema,
      {
        method: 'POST',
        headers: demoAdminHeaders,
        body: JSON.stringify({ requestId }),
      },
    ),
};
