import { useEffect, useState } from 'react';

import './PhotoAssetImage.css';

import { Icon } from './Icon';

type PhotoAssetImageProps = {
  alt: string;
  className: string;
  fetchPriority?: 'auto' | 'high' | 'low';
  height?: number;
  loading?: 'eager' | 'lazy';
  retryOnError?: boolean;
  src: string;
  width?: number;
};

export function PhotoAssetImage(props: PhotoAssetImageProps) {
  // A failure and its retry budget belong to one URL, never the next photo or variant.
  return <PhotoImageForSource key={props.src} {...props} />;
}

function PhotoImageForSource({
  alt,
  className,
  fetchPriority = 'auto',
  height,
  loading = 'lazy',
  retryOnError = false,
  src,
  width,
}: PhotoAssetImageProps) {
  const [failed, setFailed] = useState(false);
  const [retrySrc, setRetrySrc] = useState<string | null>(null);

  useEffect(() => {
    if (!retryOnError || !failed || retrySrc !== null) return;
    let timer: number | undefined;
    const schedule = () => {
      window.clearTimeout(timer);
      if (document.visibilityState !== 'visible') return;
      timer = window.setTimeout(() => {
        if (document.visibilityState !== 'visible') return;
        const url = new URL(src, window.location.href);
        if (url.origin !== window.location.origin) return;
        // Remounting the same URL can reuse a failed decoded image. Bypass that browser cache
        // once; this is still the same authenticated derivative, with no persisted URL/state.
        url.searchParams.set('_hearthPhotoRetry', String(Date.now()));
        setRetrySrc(`${url.pathname}${url.search}${url.hash}`);
        setFailed(false);
      }, 2_000);
    };
    document.addEventListener('visibilitychange', schedule);
    schedule();
    return () => {
      window.clearTimeout(timer);
      document.removeEventListener('visibilitychange', schedule);
    };
  }, [failed, retryOnError, retrySrc, src]);

  if (failed) {
    return (
      <div
        aria-label={
          alt.length === 0 ? 'This photo is unavailable.' : `${alt} This photo is unavailable.`
        }
        className={`${className} photo-image-fallback`}
        role="img"
      >
        <Icon name="image" />
        <span>Photo unavailable</span>
      </div>
    );
  }
  return (
    <img
      alt={alt}
      className={className}
      decoding="async"
      fetchPriority={fetchPriority}
      height={height}
      loading={loading}
      onError={() => setFailed(true)}
      src={retrySrc ?? src}
      width={width}
    />
  );
}
