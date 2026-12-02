import { useEffect, useRef, useState, type FormEvent } from 'react';

import './RemindersScreen.css';

import type { DemoScenario, HearthReminder, UpdateReminderRequest } from '@hearth/shared';
import { reminderDueTimeOnDate } from '../utils/reminderDueTime';
import { HearthApiError } from '../api/core';

import { Icon } from '../components/Icon';
import { ScreenHeader } from '../components/ScreenHeader';
import { EmptyState, FailureState, LoadingState, StatusBanner } from '../components/Status';
import {
  useCreateReminder,
  useDeleteReminder,
  useRemindersQuery,
  useSetReminderCompletion,
  useUpdateReminder,
} from '../hooks/useReminderQueries';
import { useOnlineStatus } from '../hooks/useOnlineStatus';
import { useHearthRuntime } from '../runtime/context';
import { useUnsavedChanges } from '../hooks/useUnsavedChanges';

type ReminderFilter = 'open' | 'all';

export function RemindersScreen({
  preparing,
  scenario,
}: {
  preparing: boolean;
  scenario: DemoScenario | 'offline';
}) {
  const [filter, setFilter] = useState<ReminderFilter>('open');
  const [draft, setDraft] = useState({ title: '', dueLocalDate: '' });
  const { title, dueLocalDate } = draft;
  // Both views use one projection so switching filters never removes the focused controls.
  const query = useRemindersQuery(true, !preparing);
  const createReminder = useCreateReminder();
  const updateReminder = useUpdateReminder();
  const completion = useSetReminderCompletion();
  const deleteReminder = useDeleteReminder();
  const runtime = useHearthRuntime();
  const online = useOnlineStatus(scenario === 'offline');
  useUnsavedChanges(title.length > 0 || dueLocalDate.length > 0);

  if (preparing || query.isPending) return <LoadingState />;
  if (query.data === undefined) return <FailureState onRetry={() => void query.refetch()} />;

  const overview = query.data;
  const visibleReminders = overview.reminders.filter(
    (reminder) => filter === 'all' || !reminder.isCompleted,
  );
  const visibleLists = overview.lists.filter((list) =>
    visibleReminders.some((reminder) => reminder.listId === list.id),
  );
  const visibleReminderIds = visibleReminders.map((reminder) => reminder.id);
  const firstReminderFocusId =
    visibleReminderIds[0] === undefined
      ? 'reminder-create-title'
      : reminderFocusId(visibleReminderIds[0]);
  const openCount = overview.lists.reduce((total, list) => total + list.incompleteCount, 0);
  const commandError =
    createReminder.error ?? updateReminder.error ?? completion.error ?? deleteReminder.error;
  const editConflict =
    commandError instanceof HearthApiError &&
    commandError === updateReminder.error &&
    commandError.payload.error.code === 'CONFLICT';

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const cleanTitle = title.trim();
    if (cleanTitle.length === 0) return;
    const submittedDate = dueLocalDate;
    createReminder.mutate(
      { title: cleanTitle, dueLocalDate: submittedDate.length === 0 ? null : submittedDate },
      {
        onSuccess: () => {
          setDraft((current) =>
            current.title.trim() === cleanTitle && current.dueLocalDate === submittedDate
              ? { title: '', dueLocalDate: '' }
              : current,
          );
        },
      },
    );
  }

  return (
    <div className="screen reminders-screen">
      <ScreenHeader title="Reminders" meta={`${openCount} open`} />
      {overview.hasMore ? (
        <StatusBanner kind="unavailable">
          Showing the first 1,000 · Remove old reminders to see more.
        </StatusBanner>
      ) : null}

      {!online ? (
        <StatusBanner kind="offline">Offline · Showing saved reminders.</StatusBanner>
      ) : null}

      <form className="reminder-create" onSubmit={submit}>
        <label>
          <span>Reminder</span>
          <input
            autoComplete="off"
            className="focusable"
            data-focus-id="reminder-create-title"
            data-focus-left="nav-reminders"
            data-focus-right="reminder-create-date"
            data-focus-up="reminders-filter-open"
            data-focus-down={firstReminderFocusId}
            maxLength={240}
            onChange={(event) => setDraft((current) => ({ ...current, title: event.target.value }))}
            placeholder="Add a reminder"
            value={title}
          />
        </label>
        <label>
          <span>Due date</span>
          <input
            className="focusable"
            data-focus-id="reminder-create-date"
            data-focus-left="reminder-create-title"
            data-focus-right="reminder-create-submit"
            data-focus-up="reminders-filter-open"
            data-focus-down={firstReminderFocusId}
            onChange={(event) =>
              setDraft((current) => ({ ...current, dueLocalDate: event.target.value }))
            }
            type="date"
            value={dueLocalDate}
          />
        </label>
        <button
          className="admin-primary focusable"
          data-focus-id="reminder-create-submit"
          data-focus-left="reminder-create-date"
          data-focus-right="reminder-create-submit"
          data-focus-up="reminders-filter-all"
          data-focus-down={firstReminderFocusId}
          disabled={createReminder.isPending || title.trim().length === 0}
          type="submit"
        >
          {createReminder.isPending ? 'Adding…' : 'Add'}
        </button>
      </form>

      <div aria-label="Reminder filter" className="reminders-filter" role="group">
        <button
          aria-pressed={filter === 'open'}
          className="focusable"
          data-focus-entry="true"
          data-focus-id="reminders-filter-open"
          onClick={() => setFilter('open')}
          type="button"
        >
          Open
        </button>
        <button
          aria-pressed={filter === 'all'}
          className="focusable"
          data-focus-id="reminders-filter-all"
          onClick={() => setFilter('all')}
          type="button"
        >
          All
        </button>
      </div>

      {commandError === null ? null : (
        <StatusBanner kind="unavailable">
          {commandError.message}{' '}
          <button
            className="text-action"
            type="button"
            onClick={() => {
              if (editConflict) {
                updateReminder.reset();
                return;
              }
              const failed = [createReminder, updateReminder, completion, deleteReminder].find(
                (command) => command.isError,
              );
              failed?.retryCommand();
            }}
          >
            {editConflict ? 'Dismiss' : 'Try again'}
          </button>
        </StatusBanner>
      )}

      {visibleLists.length === 0 ? (
        <EmptyState
          title={filter === 'open' ? 'No open reminders' : 'No reminders'}
          description={filter === 'open' ? 'Everything is done.' : 'Add your first reminder above.'}
        />
      ) : (
        <div className="reminders-list-grid">
          {visibleLists.map((list) => {
            const reminders = visibleReminders.filter((reminder) => reminder.listId === list.id);
            return (
              <section className="reminder-list-card" key={list.id}>
                <header>
                  <span className="reminder-list-card__icon">
                    <Icon name="list" />
                  </span>
                  <div>
                    <h2>{list.title}</h2>
                    <p>{list.incompleteCount} open</p>
                  </div>
                </header>
                <div className="reminder-items">
                  {reminders.map((reminder) => {
                    const reminderIndex = visibleReminderIds.indexOf(reminder.id);
                    const previousReminderId = visibleReminderIds[reminderIndex - 1];
                    const nextReminderId = visibleReminderIds[reminderIndex + 1];
                    return (
                      <ReminderRow
                        busy={
                          updateReminder.isPending ||
                          completion.isPending ||
                          deleteReminder.isPending
                        }
                        key={reminder.id}
                        locale={runtime.locale}
                        localDate={runtime.localDate}
                        nextFocusId={
                          nextReminderId === undefined
                            ? reminderFocusId(reminder.id)
                            : reminderFocusId(nextReminderId)
                        }
                        onDelete={() => deleteReminder.mutate(reminder.id)}
                        onSave={(details, onSuccess) =>
                          updateReminder.mutate(
                            { reminderId: reminder.id, ...details },
                            {
                              onSuccess,
                              onError: (error) => {
                                if (
                                  error instanceof HearthApiError &&
                                  error.payload.error.code === 'CONFLICT'
                                )
                                  void query.refetch();
                              },
                            },
                          )
                        }
                        onToggle={() =>
                          completion.mutate({
                            reminderId: reminder.id,
                            isCompleted: !reminder.isCompleted,
                          })
                        }
                        previousFocusId={
                          previousReminderId === undefined
                            ? 'reminder-create-title'
                            : reminderFocusId(previousReminderId)
                        }
                        reminder={reminder}
                        timezone={runtime.household?.timezone ?? 'Australia/Perth'}
                      />
                    );
                  })}
                </div>
              </section>
            );
          })}
        </div>
      )}
    </div>
  );
}

function ReminderRow({
  reminder,
  localDate,
  locale,
  timezone,
  busy,
  onToggle,
  onSave,
  onDelete,
  previousFocusId,
  nextFocusId,
}: {
  reminder: HearthReminder;
  localDate: string;
  locale: string;
  timezone: string;
  busy: boolean;
  onToggle: () => void;
  onSave: (details: Omit<UpdateReminderRequest, 'requestId'>, onSuccess: () => void) => void;
  onDelete: () => void;
  previousFocusId: string;
  nextFocusId: string;
}) {
  const [original, setOriginal] = useState<NonNullable<
    UpdateReminderRequest['expectedDetails']
  > | null>(null);
  const editing = original !== null;
  const [dateError, setDateError] = useState(false);
  const [confirmingDelete, setConfirmingDelete] = useState(false);
  const [title, setTitle] = useState(reminder.title);
  const [dueLocalDate, setDueLocalDate] = useState(reminder.dueLocalDate ?? '');
  const editTitleRef = useRef<HTMLInputElement>(null);
  const removeButtonRef = useRef<HTMLButtonElement>(null);
  useUnsavedChanges(
    editing && (title !== original.title || dueLocalDate !== (original.dueLocalDate ?? '')),
  );

  useEffect(() => {
    if (editing) editTitleRef.current?.focus();
    else if (confirmingDelete) removeButtonRef.current?.focus();
  }, [confirmingDelete, editing]);

  if (editing) {
    return (
      <form
        className="reminder-row reminder-row--editing"
        onSubmit={(event) => {
          event.preventDefault();
          if (title.trim().length === 0) return;
          const date = dueLocalDate || null;
          let dueAt = date === null ? null : original.dueAt;
          if (date !== null && dueAt !== null && date !== original.dueLocalDate) {
            dueAt = reminderDueTimeOnDate(dueAt, date, timezone);
            if (dueAt === null) {
              setDateError(true);
              return;
            }
          }
          onSave(
            {
              title: title.trim(),
              dueLocalDate: date,
              dueAt,
              hasDueTime: dueAt !== null,
              expectedDetails: original,
            },
            () => setOriginal(null),
          );
        }}
      >
        <input
          aria-label="Reminder title"
          disabled={busy}
          className="focusable"
          data-focus-id={`${reminderFocusId(reminder.id)}-edit-title`}
          data-focus-left="nav-reminders"
          data-focus-right={`${reminderFocusId(reminder.id)}-edit-date`}
          data-focus-up={previousFocusId}
          data-focus-down={nextFocusId}
          maxLength={240}
          onChange={(event) => setTitle(event.target.value)}
          ref={editTitleRef}
          value={title}
        />
        <input
          aria-label="Due date"
          disabled={busy}
          className="focusable"
          data-focus-id={`${reminderFocusId(reminder.id)}-edit-date`}
          data-focus-left={`${reminderFocusId(reminder.id)}-edit-title`}
          data-focus-right={`${reminderFocusId(reminder.id)}-edit-save`}
          data-focus-up={previousFocusId}
          data-focus-down={nextFocusId}
          onChange={(event) => {
            setDueLocalDate(event.target.value);
            setDateError(false);
          }}
          type="date"
          value={dueLocalDate}
        />
        <div className="reminder-row__actions">
          <button
            className="admin-primary focusable"
            data-focus-id={`${reminderFocusId(reminder.id)}-edit-save`}
            data-focus-left={`${reminderFocusId(reminder.id)}-edit-date`}
            data-focus-right={`${reminderFocusId(reminder.id)}-edit-cancel`}
            data-focus-up={previousFocusId}
            data-focus-down={nextFocusId}
            disabled={busy || title.trim().length === 0}
            type="submit"
          >
            Save
          </button>
          <button
            className="admin-secondary focusable"
            data-focus-id={`${reminderFocusId(reminder.id)}-edit-cancel`}
            data-focus-left={`${reminderFocusId(reminder.id)}-edit-save`}
            data-focus-right={`${reminderFocusId(reminder.id)}-edit-cancel`}
            data-focus-up={previousFocusId}
            data-focus-down={nextFocusId}
            disabled={busy}
            onClick={() => setOriginal(null)}
            type="button"
          >
            Cancel
          </button>
        </div>
        {dateError ? (
          <p role="alert">The clock skips this time on that date. Choose another date.</p>
        ) : null}
      </form>
    );
  }

  return (
    <article className={`reminder-row${reminder.isCompleted ? ' reminder-row--completed' : ''}`}>
      <button
        aria-label={
          reminder.isCompleted ? `Reopen ${reminder.title}` : `Complete ${reminder.title}`
        }
        className="reminder-row__state focusable"
        data-focus-id={reminderFocusId(reminder.id)}
        data-focus-left="nav-reminders"
        data-focus-right={`${reminderFocusId(reminder.id)}-edit`}
        data-focus-up={previousFocusId}
        data-focus-down={nextFocusId}
        disabled={busy}
        onClick={onToggle}
        type="button"
      >
        {reminder.isCompleted ? <Icon name="check" /> : null}
      </button>
      <div className="reminder-row__content">
        <h3>{reminder.title}</h3>
        <p>{formatDue(reminder, localDate, locale, timezone)}</p>
      </div>
      <div className="reminder-row__actions">
        {confirmingDelete ? (
          <>
            <button
              className="admin-danger focusable"
              data-focus-id={`${reminderFocusId(reminder.id)}-remove`}
              data-focus-left={reminderFocusId(reminder.id)}
              data-focus-right={`${reminderFocusId(reminder.id)}-keep`}
              data-focus-up={previousFocusId}
              data-focus-down={nextFocusId}
              disabled={busy}
              onClick={onDelete}
              ref={removeButtonRef}
              type="button"
            >
              Remove
            </button>
            <button
              className="admin-secondary focusable"
              data-focus-id={`${reminderFocusId(reminder.id)}-keep`}
              data-focus-left={`${reminderFocusId(reminder.id)}-remove`}
              data-focus-right={`${reminderFocusId(reminder.id)}-keep`}
              data-focus-up={previousFocusId}
              data-focus-down={nextFocusId}
              onClick={() => setConfirmingDelete(false)}
              type="button"
            >
              Keep
            </button>
          </>
        ) : (
          <>
            <button
              className="admin-secondary focusable"
              data-focus-id={`${reminderFocusId(reminder.id)}-edit`}
              data-focus-left={reminderFocusId(reminder.id)}
              data-focus-right={`${reminderFocusId(reminder.id)}-delete`}
              data-focus-up={previousFocusId}
              data-focus-down={nextFocusId}
              onClick={() => {
                const { title, dueLocalDate, dueAt, hasDueTime } = reminder;
                setOriginal({ title, dueLocalDate, dueAt, hasDueTime });
                setTitle(title);
                setDueLocalDate(dueLocalDate ?? '');
                setDateError(false);
              }}
              type="button"
            >
              Edit
            </button>
            <button
              className="admin-secondary focusable"
              data-focus-id={`${reminderFocusId(reminder.id)}-delete`}
              data-focus-left={`${reminderFocusId(reminder.id)}-edit`}
              data-focus-right={`${reminderFocusId(reminder.id)}-delete`}
              data-focus-up={previousFocusId}
              data-focus-down={nextFocusId}
              onClick={() => setConfirmingDelete(true)}
              type="button"
            >
              Delete
            </button>
          </>
        )}
      </div>
    </article>
  );
}

function formatDue(
  reminder: HearthReminder,
  localDate: string,
  locale: string,
  timezone: string,
): string {
  if (reminder.isCompleted) return 'Completed';
  if (reminder.dueDateUnavailable) return 'Date unavailable · Edit to correct';
  if (reminder.dueLocalDate === null) return 'No due date';
  const dateLabel = relativeDateLabel(reminder.dueLocalDate, localDate, locale);
  if (!reminder.hasDueTime || reminder.dueAt === null) return dateLabel;
  const time = new Intl.DateTimeFormat(locale, {
    hour: 'numeric',
    minute: '2-digit',
    timeZone: timezone,
  }).format(new Date(reminder.dueAt));
  return `${dateLabel} · ${time}`;
}

function reminderFocusId(reminderId: string): string {
  return `reminder-${reminderId}-toggle`;
}

function relativeDateLabel(dueDate: string, localDate: string, locale: string): string {
  if (dueDate === localDate) return 'Today';
  if (dueDate === shiftLocalDate(localDate, 1)) return 'Tomorrow';
  if (dueDate < localDate) return 'Overdue';
  return new Intl.DateTimeFormat(locale, {
    weekday: 'short',
    day: 'numeric',
    month: 'short',
    timeZone: 'UTC',
  }).format(new Date(`${dueDate}T00:00:00.000Z`));
}

function shiftLocalDate(localDate: string, days: number): string {
  const date = new Date(`${localDate}T00:00:00.000Z`);
  date.setUTCDate(date.getUTCDate() + days);
  return date.toISOString().slice(0, 10);
}
