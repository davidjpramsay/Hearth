import { ConnectionCodeSchema, normalizeConnectionCode } from '@hearth/shared';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useRef, useState } from 'react';
import { createRequestId, getHearthRuntime } from '../api/core';
import { photosApi } from '../api/photos';
import { queryKeys } from '../api/queryKeys';
import { AdminError } from '../components/AdminPage';
import { Icon } from '../components/Icon';
import { focusById } from '../focus/focusGraph';

export function PhotoCompanionsPanel() {
  const [open, setOpen] = useState(false);
  return (
    <div className="photo-phones">
      <button
        aria-expanded={open}
        className="photo-phones__toggle focusable"
        data-focus-id="photo-phones-toggle"
        data-focus-up="photo-upload-select"
        data-focus-down={open ? 'photo-phones-code' : 'photo-folder-toggle'}
        onClick={() => setOpen(!open)}
        type="button"
      >
        iPhone Favourites
        <Icon name={open ? 'chevron-up' : 'chevron-down'} />
      </button>
      {open ? <PhotoPhoneSettings /> : null}
    </div>
  );
}

function PhotoPhoneSettings() {
  const client = useQueryClient();
  const phones = useQuery({
    queryKey: queryKeys.photoCompanions,
    queryFn: photosApi.getPhotoCompanions,
    retry: false,
    gcTime: 0,
  });
  const [code, setCode] = useState('');
  const [label, setLabel] = useState('');
  const [confirm, setConfirm] = useState<string | null>(null);
  const [message, setMessage] = useState('');
  const [copied, setCopied] = useState(false);
  const [copyFailed, setCopyFailed] = useState(false);
  const approvalId = useRef<string | null>(null);
  const revokeId = useRef<string | null>(null);
  const demo = getHearthRuntime().mode === 'demo';
  const canConnect = demo || location.protocol === 'https:';
  const refresh = () =>
    Promise.all([
      client.invalidateQueries({ queryKey: queryKeys.photoCompanions }),
      client.invalidateQueries({ queryKey: queryKeys.activity }),
    ]);
  const approve = useMutation({
    mutationFn: photosApi.approvePhotoCompanion,
    gcTime: 0,
    onSuccess: async (device) => {
      approvalId.current = null;
      setCode('');
      setLabel('');
      setMessage(`${device.label} approved. Choose what to share in Hearth Companion.`);
      await refresh();
    },
  });
  const disconnect = useMutation({
    mutationFn: photosApi.disconnectPhotoCompanion,
    onSuccess: async () => {
      revokeId.current = null;
      setConfirm(null);
      setMessage('iPhone disconnected. Photos already in Hearth are unchanged.');
      focusById('photo-phones-toggle');
      await refresh();
    },
  });
  const busy = approve.isPending || disconnect.isPending;
  const valid = ConnectionCodeSchema.safeParse(code).success && label.trim().length > 0;
  function editApproval() {
    approvalId.current = null;
    setMessage('');
    approve.reset();
  }
  async function copyAddress() {
    try {
      await navigator.clipboard.writeText(location.origin);
      setCopied(true);
      setCopyFailed(false);
    } catch {
      setCopyFailed(true);
    }
  }
  return (
    <div className="photo-phones__content">
      {demo ? (
        <p>Demo only. Open your private Hearth to connect a real iPhone.</p>
      ) : canConnect ? (
        <div className="photo-phones__address">
          <p>Enter this address in Hearth Companion.</p>
          <strong>{location.origin}</strong>
          <button
            className="photo-selection-toggle focusable"
            onClick={() => void copyAddress()}
            type="button"
          >
            {copied ? 'Address copied' : 'Copy address'}
          </button>
          {copyFailed ? <p role="status">Select the address above to copy it.</p> : null}
        </div>
      ) : (
        <p>Use your private HTTPS address to pair an iPhone.</p>
      )}
      {canConnect ? (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            if (busy || !valid) return;
            approvalId.current ??= createRequestId('photo_approval');
            approve.mutate({ requestId: approvalId.current, code, label: label.trim() });
          }}
        >
          <label>
            Six letters from Hearth Companion
            <input
              autoCapitalize="characters"
              autoComplete="off"
              autoCorrect="off"
              spellCheck={false}
              className="focusable photo-phones__code"
              data-focus-id="photo-phones-code"
              data-focus-up="photo-phones-toggle"
              data-focus-down="photo-phones-name"
              disabled={busy}
              value={code}
              placeholder="ABCDEF"
              onChange={(event) => {
                editApproval();
                setCode(normalizeConnectionCode(event.currentTarget.value));
              }}
              required
            />
          </label>
          <label>
            iPhone name
            <input
              className="focusable"
              data-focus-id="photo-phones-name"
              data-focus-up="photo-phones-code"
              data-focus-down={valid ? 'photo-phones-approve' : 'photo-folder-toggle'}
              autoComplete="off"
              maxLength={40}
              disabled={busy}
              placeholder="Alex’s iPhone"
              value={label}
              onChange={(event) => {
                editApproval();
                setLabel(event.currentTarget.value);
              }}
              required
            />
          </label>
          <p>
            This iPhone can add favourites and hide its own copies. It can’t browse Hearth or change
            settings.
          </p>
          <button
            className="admin-primary-action focusable"
            data-focus-id="photo-phones-approve"
            data-focus-up="photo-phones-name"
            disabled={busy || !valid}
            type="submit"
          >
            {approve.isPending ? 'Approving…' : 'Approve iPhone'}
          </button>
          {approve.isError ? <AdminError message={approve.error.message} /> : null}
        </form>
      ) : null}
      {message ? (
        <p className="photo-phones__success" role="status">
          {message}
        </p>
      ) : null}
      {phones.isError ? (
        <AdminError message={phones.error.message} onRetry={() => void phones.refetch()} />
      ) : null}
      {phones.data?.map((phone) => (
        <div className="photo-phones__device" key={phone.id}>
          <strong>{phone.label}</strong>
          <span>{phone.active ? 'Approved' : 'Approval ended'}</span>
          {confirm === phone.id ? (
            <>
              <p>Stop sharing from {phone.label}? Existing photos will stay in Hearth.</p>
              <button
                type="button"
                className="admin-secondary focusable"
                disabled={busy}
                onClick={() => {
                  setConfirm(null);
                  disconnect.reset();
                }}
              >
                Keep connected
              </button>
              <button
                type="button"
                className="admin-danger focusable"
                disabled={busy}
                onClick={() => {
                  revokeId.current ??= createRequestId('photo_disconnect');
                  disconnect.mutate({ deviceId: phone.id, requestId: revokeId.current });
                }}
              >
                Disconnect iPhone
              </button>
              {disconnect.isError ? <AdminError message={disconnect.error.message} /> : null}
            </>
          ) : (
            <button
              aria-label={`Disconnect ${phone.label}`}
              type="button"
              className="photo-selection-toggle focusable"
              disabled={busy}
              onClick={() => {
                revokeId.current = null;
                disconnect.reset();
                setMessage('');
                setConfirm(phone.id);
              }}
            >
              Disconnect
            </button>
          )}
        </div>
      ))}
    </div>
  );
}
