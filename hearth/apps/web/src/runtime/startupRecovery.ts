import { HearthApiError } from '../api/core';
import { HearthTransportError } from '../api/transportError';

// Only the read-only startup query opts in. Three bounded requests, then manual Retry.
export function retryStartupRead(failureCount: number, error: unknown): boolean {
  return failureCount < 2 && isTransientReadError(error);
}

export function isTransientReadError(error: unknown): boolean {
  if (error instanceof HearthTransportError && error.kind !== 'http') return true;
  const status =
    error instanceof HearthApiError || error instanceof HearthTransportError
      ? error.status
      : undefined;
  return status !== undefined && [408, 429, 500, 502, 503, 504].includes(status);
}

export function isAccessDenied(error: unknown): boolean {
  return (
    (error instanceof HearthApiError || error instanceof HearthTransportError) &&
    (error.status === 401 || error.status === 403)
  );
}

export const startupRetryDelay = (attempt: number) => (attempt === 0 ? 2_000 : 4_000);
