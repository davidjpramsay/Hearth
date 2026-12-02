// WebKit can retain a failed module fetch across a reload. Only retry assets
// that the current document actually tried to load from this release.
const failedAssets = new Set<string>();

export function observeRouteAssetFailures(): void {
  document.addEventListener(
    'error',
    (event) => {
      const link = event.target;
      if (!(link instanceof HTMLLinkElement) || !['modulepreload', 'stylesheet'].includes(link.rel))
        return;
      const url = new URL(link.href);
      if (url.origin === location.origin && /^\/assets\/[^/]+\.(?:js|css)$/.test(url.pathname)) {
        failedAssets.add(url.href);
      }
    },
    true,
  );
}

export async function refreshFailedRouteAssets(signal: AbortSignal): Promise<void> {
  await Promise.allSettled(
    Array.from(failedAssets, async (url) => {
      const response = await fetch(url, {
        cache: 'reload',
        mode: 'same-origin',
        redirect: 'error',
        signal,
      });
      if (response.ok) {
        await response.arrayBuffer();
        failedAssets.delete(url);
      }
    }),
  );
}
