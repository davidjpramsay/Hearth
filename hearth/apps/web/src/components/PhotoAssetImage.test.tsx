import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';

import { PhotoAssetImage } from './PhotoAssetImage';

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.restoreAllMocks();
});

describe('PhotoAssetImage', () => {
  it('loads a changed source after an earlier source failed, without remounting the parent', () => {
    const { rerender } = render(
      <PhotoAssetImage alt="First photo" className="test-photo" src="/demo/photos/first.webp" />,
    );
    const previous = screen.getByRole('img', { name: 'First photo' });
    fireEvent.error(previous);
    expect(screen.getByText('Photo unavailable')).toBeVisible();

    rerender(
      <PhotoAssetImage alt="Next photo" className="test-photo" src="/demo/photos/next.webp" />,
    );
    const current = screen.getByRole('img', { name: 'Next photo' });
    expect(current).toHaveAttribute('src', '/demo/photos/next.webp');
    fireEvent.load(current);
    fireEvent.error(previous); // A late event from the old image cannot poison the current one.
    expect(current).toBeInTheDocument();
    expect(screen.queryByText('Photo unavailable')).not.toBeInTheDocument();
  });

  it('can revisit a previously failed URL on a later slideshow turn', () => {
    const props = { alt: 'Family photo', className: 'test-photo' };
    const { rerender } = render(<PhotoAssetImage {...props} src="/demo/photos/first.webp" />);
    fireEvent.error(screen.getByRole('img'));
    rerender(<PhotoAssetImage {...props} src="/demo/photos/next.webp" />);
    rerender(<PhotoAssetImage {...props} src="/demo/photos/first.webp" />);
    expect(screen.getByRole('img')).toHaveAttribute('src', '/demo/photos/first.webp');
    expect(screen.queryByText('Photo unavailable')).not.toBeInTheDocument();
  });

  it('replaces a missing derivative with a family-readable fallback', () => {
    render(
      <PhotoAssetImage
        alt="Ezra and Maya at the park."
        className="test-photo"
        src="/demo/photos/missing.webp"
      />,
    );
    fireEvent.error(screen.getByRole('img', { name: 'Ezra and Maya at the park.' }));
    expect(
      screen.getByRole('img', {
        name: 'Ezra and Maya at the park. This photo is unavailable.',
      }),
    ).toHaveTextContent('Photo unavailable');
    expect(screen.queryByText(/missing\.webp/)).not.toBeInTheDocument();
  });

  it('retries an Ambient image once after two seconds with the same path and fresh browser resource', () => {
    vi.useFakeTimers();
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    const src = '/api/v1/households/fixture/photo-assets/fixture/display?version=2';
    render(<PhotoAssetImage alt="Family photo" className="ambient" retryOnError src={src} />);
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(1_999));
    expect(screen.getByText('Photo unavailable')).toBeVisible();
    act(() => vi.advanceTimersByTime(1));
    const image = screen.getByRole('img', { name: 'Family photo' });
    const url = new URL(image.getAttribute('src')!, window.location.href);
    expect(url.origin).toBe(window.location.origin);
    expect(url.pathname).toBe('/api/v1/households/fixture/photo-assets/fixture/display');
    expect(url.searchParams.get('version')).toBe('2');
    expect(url.searchParams.has('_hearthPhotoRetry')).toBe(true);
    fireEvent.load(image);
    act(() => vi.advanceTimersByTime(60_000));
    expect(screen.getByRole('img')).toBe(image);
    expect(vi.getTimerCount()).toBe(0);
  });

  it('keeps a permanent failure honest without a retry loop and gives the next URL a fresh budget', () => {
    vi.useFakeTimers();
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    const props = { alt: 'Family photo', className: 'ambient', retryOnError: true };
    const { rerender } = render(<PhotoAssetImage {...props} src="/demo/photos/first.webp" />);
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(2_000));
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(60_000));
    expect(screen.getByText('Photo unavailable')).toBeVisible();
    expect(vi.getTimerCount()).toBe(0);
    rerender(<PhotoAssetImage {...props} src="/demo/photos/next.webp" />);
    expect(screen.getByRole('img')).toHaveAttribute('src', '/demo/photos/next.webp');
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(2_000));
    expect(screen.getByRole('img').getAttribute('src')).toMatch(/^\/demo\/photos\/next\.webp\?/);
  });

  it('cancels a pending retry on source change and unmount', () => {
    vi.useFakeTimers();
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    const props = { alt: 'Family photo', className: 'ambient', retryOnError: true };
    const { rerender, unmount } = render(
      <PhotoAssetImage {...props} src="/demo/photos/old.webp" />,
    );
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(1_000));
    rerender(<PhotoAssetImage {...props} src="/demo/photos/new.webp" />);
    act(() => vi.advanceTimersByTime(2_000));
    expect(screen.getByRole('img')).toHaveAttribute('src', '/demo/photos/new.webp');
    fireEvent.error(screen.getByRole('img'));
    unmount();
    expect(vi.getTimerCount()).toBe(0);
  });

  it('defers the one retry while hidden and starts a fresh delay on return', () => {
    vi.useFakeTimers();
    const visibility = vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    render(
      <PhotoAssetImage
        alt="Family photo"
        className="ambient"
        retryOnError
        src="/demo/photo.webp"
      />,
    );
    fireEvent.error(screen.getByRole('img'));
    act(() => vi.advanceTimersByTime(1_000));
    visibility.mockReturnValue('hidden');
    act(() => document.dispatchEvent(new Event('visibilitychange')));
    act(() => vi.advanceTimersByTime(60_000));
    expect(screen.getByText('Photo unavailable')).toBeVisible();
    expect(vi.getTimerCount()).toBe(0);
    visibility.mockReturnValue('visible');
    act(() => document.dispatchEvent(new Event('visibilitychange')));
    act(() => vi.advanceTimersByTime(1_999));
    expect(screen.getByText('Photo unavailable')).toBeVisible();
    act(() => vi.advanceTimersByTime(1));
    expect(screen.getByRole('img')).toHaveAttribute(
      'src',
      expect.stringContaining('_hearthPhotoRetry='),
    );
  });

  it('does not automatically retry ordinary collage/management thumbnails', () => {
    vi.useFakeTimers();
    render(<PhotoAssetImage alt="" className="thumbnail" src="/demo/missing.webp" />);
    fireEvent.error(screen.getByRole('presentation'));
    act(() => vi.advanceTimersByTime(60_000));
    expect(screen.getByRole('img')).toHaveAccessibleName('This photo is unavailable.');
    expect(vi.getTimerCount()).toBe(0);
  });
});
