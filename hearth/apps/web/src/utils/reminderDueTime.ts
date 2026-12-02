/** Move an instant to a different household date, keeping its local clock time. */
export function reminderDueTimeOnDate(
  instant: string,
  date: string,
  timezone: string,
): string | null {
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: timezone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  });
  function localTimestamp(ms: number): number {
    const parts = Object.fromEntries(
      formatter.formatToParts(ms).map(({ type, value }) => [type, value]),
    );
    return (
      Date.parse(
        `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}:${parts.second}Z`,
      ) + new Date(ms).getUTCMilliseconds()
    );
  }
  const original = Date.parse(instant);
  const local = new Date(localTimestamp(original)).toISOString();
  const desired = Date.parse(date + local.slice(10));
  let candidate = original + desired - Date.parse(local);
  // The target date can have a different offset, or a clock change can skip this time entirely.
  for (let attempt = 0; attempt < 3; attempt++) {
    const difference = desired - localTimestamp(candidate);
    if (difference === 0) return new Date(candidate).toISOString();
    candidate += difference;
  }
  return null;
}
