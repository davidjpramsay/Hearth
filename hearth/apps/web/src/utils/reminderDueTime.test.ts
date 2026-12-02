import { describe, expect, it } from 'vitest';
import { reminderDueTimeOnDate } from './reminderDueTime';

describe('moving a timed reminder to a household date', () => {
  it('keeps local time and precision across daylight saving and fractional offsets', () => {
    expect(
      reminderDueTimeOnDate('2026-10-02T23:00:15.123Z', '2026-10-05', 'Australia/Sydney'),
    ).toBe('2026-10-04T22:00:15.123Z');
    expect(reminderDueTimeOnDate('2026-08-04T18:25:00Z', '2026-08-06', 'Asia/Kathmandu')).toBe(
      '2026-08-05T18:25:00.000Z',
    );
  });

  it('leaves a skipped local time for the adult to resolve', () => {
    expect(
      reminderDueTimeOnDate('2026-10-02T16:30:00Z', '2026-10-04', 'Australia/Sydney'),
    ).toBeNull();
  });
});
