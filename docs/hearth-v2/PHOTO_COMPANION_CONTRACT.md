# iPhone Favourites contract v1

D-140 adds optional sharing from each separately approved iPhone. D-142 also supports
iPad using the same consent and limits. The [shared schemas](../../hearth/packages/shared/src/photo-companions.ts)
and [examples](../../hearth/packages/shared/fixtures/photo-companion-v1.json) are tested by the
server and the Swift client. See [device setup](../../hearth/apps/ios/README.md).

## Authority and consent

- The native photo client accepts a trusted HTTPS origin without a path, credentials, query or fragment.
  It checks for private mode at `GET /api/v1/health` before pairing. No redirects, HTTP cookies,
  Apple sign-in, screen bearer, Home Assistant token or web administrator session in this transport.
  D-142 adds an independent [phone controller](PHONE_CONNECTIONS_CONTRACT.md) to the same app.
  Its adult session never goes to these photo routes.
- Each installation generates 32 random bytes and sends `Authorization: HearthPhoto hp_<base64url>`
  with no padding on the five native routes only. The credential is local to this phone’s
  Keychain and excluded from synchronisation. The server stores only its SHA-256 digest.
  Native requests reject mixed credentials and browser origins. Private deployments require
  an initialized home. Demo pairing data is separate, fictional and transient.
- An existing adult approves the six letters in the web or native companion. A connected
  native controller can approve its own device after explicit confirmation for the same home.
  The client passes those letters internally to the existing approval endpoint. Letters are a short-lived
  locator, never a bearer credential. **Copy letters** puts only the letters on this iPhone’s
  local pasteboard with the pairing expiry. Pending requests expire after five minutes or a server
  restart. Cap at 64 pending requests, 20 retained non-revoked approvals per home, 12 starts
  and 12 approval attempts per server-observed client address per five minutes, and 150 per
  action across addresses in that period.
- Each active request checks the approving controller and adult membership. Signing out the
  approving session invalidates its photo grants. Grants approved elsewhere are unaffected.
  A grant can send
  photos, update visibility of its own shares, check its state or disconnect itself. It cannot
  list or read a gallery, access an original, curate another phone’s photos, delete images,
  manage devices or control screens. Turning Photos off blocks the integration while retaining data.
- Connection, full Photos permission and **Start sharing new favourites** are distinct actions.
  iOS offers read/write authorization for enumeration. The app never writes to Photos. A new
  connection or missing local sharing record starts off. Reduced authorization pauses sharing.
  The independent read-only folder import remains available. D-141 removes browser uploads
  and their household route without changing this contract or any existing photos.

## Requests

All paths below are relative to `/api/v1`. JSON objects use the listed fields. IDs are opaque.
The grant determines the home on native requests. The app does not send a household ID.

| Native method and path | Request | Success |
| --- | --- | --- |
| POST `/photo-companion/pairings` | `requestId` | `code` and `expiresAt` |
| GET `/photo-companion/session` | No body | `state` is `waiting` or `connected` |
| POST `/photo-companion/uploads` | One raw `image/jpeg`, at most 25 MiB, with `X-Hearth-Request-Id` | `accepted`, `duplicate` and `replayed` booleans |
| POST `/photo-companion/visibility` | `requestId`, `uploadId`, `visible` and a positive integer `revision` | `accepted: true` |
| POST `/photo-companion/disconnect` | `requestId` | `disconnected: true` |

The following paths use the existing adult controller and household authorization. Writes
also require the expected browser origin. Devices contain `id`, `label`, `approvedAt` and `active`.

| Adult method and path | Request | Success |
| --- | --- | --- |
| GET `/households/{householdId}/photo-companions` | No body | Array of non-revoked devices |
| POST `/households/{householdId}/photo-companions/approvals` | `requestId`, `code` and `label` (1–40 characters) | Approved device |
| POST `/households/{householdId}/photo-companions/{deviceId}/revocations` | `requestId` | `disconnected: true` |

Retry an interrupted approval with the same request ID, code and name. A used code cannot
approve a second installation. Disconnecting stops subsequent transfers and leaves the last
household choice intact. An expired or revoked grant requires a fresh pairing. A disabled
module, unreachable server or failed read does not turn an existing gallery into an empty one.
Keep secrets, codes, image bytes, private URLs and personal library identifiers out of logs.

## Selection, durability and visibility

The app takes a local baseline when sharing starts. Only newly detected hearts are automatic.
The separate **Earlier favourites** picker requires confirmation. A restart retains the baseline.
Pausing and resuming excludes new favourites accumulated while paused. Already shared pictures
are reconciled when sharing resumes. Full reads select non-hidden favourites from the user
photo library. Videos and shared-album sources are excluded. The phone verifies the heart
again before each upload.

PhotoKit supplies the current still. Redraw its pixels to a JPEG with a maximum edge of 3840
pixels. No original image container, filename, GPS tags, capture date or motion resource goes
to the server. This does not redact information visible within the picture. Hearth uses its
existing managed WebP storage, upload time, content deduplication and household backups.
A later edit to an already uploaded image is not a new upload.

The opaque upload ID is `photo_` plus a device-keyed fingerprint of the Photos identifier.
Only these fingerprints and retry state persist in the protected app record. The server namespaces
the upload request by the grant ID. Accepted receipts survive restarts. Retrying reuses the same
ID and cannot create another copy or re-show a hidden photo. A native receipt omits the gallery
grid. Exact duplicate managed content can have several independent shares.

Reconcile a successful full read against this installation’s delivered or possibly delivered
uploads. Journal a pending change before sending and retry the same revision after an uncertain
response. Reversing a heart generates a higher revision. Apply only newer revisions for that
share. Unknown, stale, removed or manually managed references have no effect and the same
acknowledgement. Neither failed reads nor lost permission send a batch hide.

A missing heart hides its share. The last visible share going away hides the managed asset.
Restoring a heart can show it again. Previously uploaded photos and photos explicitly hidden
or restored by an adult stay under household control. Native changes then have no effect.
Folder assets stay outside this mechanism. A hidden thumbnail is available only to an adult
administrator. Old screen URLs cannot fetch a hidden display or thumbnail. Existing realtime
photo updates notify connected views. Approval, revocation, accepted uploads and effective
share changes are audited without credentials or pairing codes.

Opening the app, **Check now**, observed foreground changes and iOS background processing use
the same coordinator. The background request requires connectivity and power. Each background
pass attempts at most 16 operations, reconciling visibility before new images. iOS chooses the
schedule. Failed work resumes from local state at a later check. No push service is required.
