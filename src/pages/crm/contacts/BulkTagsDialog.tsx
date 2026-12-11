import { useEffect, useRef, useState } from 'react';
import type { BulkTagMode } from '../../../lib/leadTags';
export default function BulkTagsDialog({
  count,
  tags,
  busy,
  error,
  onApply,
  onClose,
}: {
  count: number;
  tags: { id: string; name: string }[];
  busy: boolean;
  error: string;
  onApply: (mode: BulkTagMode, tags: string[]) => void;
  onClose: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [mode, setMode] = useState<BulkTagMode>('add');
  const [chosen, setChosen] = useState<Set<string>>(new Set());
  const [query, setQuery] = useState('');
  const [tagOptions] = useState(tags);
  useEffect(() => {
    dialog.current?.showModal();
  }, []);
  const visible = tagOptions.filter((tag) => tag.name.toLowerCase().includes(query.trim().toLowerCase()));
  const action =
    mode === 'replace'
      ? chosen.size
        ? 'Replace all tags'
        : 'Clear all tags'
      : mode === 'remove'
        ? 'Remove tags'
        : 'Add tags';
  return (
    <dialog
      ref={dialog}
      onCancel={(event) => {
        event.preventDefault();
        if (!busy) onClose();
      }}
      className="w-[calc(100%-2rem)] max-w-lg rounded-2xl border p-6 backdrop:bg-black/40"
    >
      <form
        onSubmit={(event) => {
          event.preventDefault();
          onApply(mode, [...chosen]);
        }}
      >
        <h2 className="text-xl font-semibold">
          Edit tags on {count} selected lead{count === 1 ? '' : 's'}
        </h2>
        <fieldset disabled={busy} className="mt-5 space-y-4">
          <label className="block text-sm font-medium">
            Action
            <select
              aria-label="Bulk tag action"
              value={mode}
              onChange={(event) => setMode(event.target.value as BulkTagMode)}
              className="mt-2 w-full rounded-xl border px-3 py-2"
            >
              <option value="add">Add tags</option>
              <option value="remove">Remove tags</option>
              <option value="replace">Replace all tags</option>
            </select>
          </label>
          <p
            className={`rounded-xl p-3 text-sm ${mode === 'replace' ? 'bg-amber-50 text-amber-900' : 'bg-gray-50 text-gray-600'}`}
          >
            {mode === 'replace'
              ? chosen.size
                ? 'All existing tags on the selected leads will be replaced with only the checked tags.'
                : 'No tags are checked. This will remove all tags from the selected leads.'
              : mode === 'remove'
                ? 'Remove only the checked tags. Other tags stay unchanged.'
                : 'Add the checked tags. Existing tags stay unchanged.'}
          </p>
          <label className="block text-sm font-medium">
            Choose tags
            <input
              aria-label="Search bulk tags"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="Search tags…"
              className="mt-2 w-full rounded-xl border px-3 py-2 font-normal"
            />
          </label>
          <div className="max-h-60 overflow-y-auto rounded-xl border">
            {visible.length ? (
              visible.map((tag) => (
                <label key={tag.id} className="flex items-center gap-3 border-b px-3 py-3 text-sm last:border-b-0">
                  <input
                    type="checkbox"
                    checked={chosen.has(tag.id)}
                    onChange={(event) =>
                      setChosen((current) => {
                        const next = new Set(current);
                        if (event.target.checked) next.add(tag.id);
                        else next.delete(tag.id);
                        return next;
                      })
                    }
                  />
                  <span>{tag.name}</span>
                </label>
              ))
            ) : (
              <p className="p-4 text-sm text-gray-500">
                {tagOptions.length ? 'No matching tags.' : 'No tags available. Add a Lead tag in Settings first.'}
              </p>
            )}
          </div>
          {chosen.size > 0 && (
            <p className="text-xs leading-5 text-gray-600">
              Selected:{' '}
              {tagOptions
                .filter((tag) => chosen.has(tag.id))
                .map((tag) => tag.name)
                .join(', ')}
            </p>
          )}
        </fieldset>
        {error && (
          <p role="alert" className="mt-4 text-sm text-red-700">
            {error}
          </p>
        )}
        <div className="mt-6 flex flex-wrap justify-end gap-3">
          <button
            type="button"
            disabled={busy}
            onClick={onClose}
            className="rounded-xl border px-4 py-2 text-sm font-medium"
          >
            Cancel
          </button>
          <button
            disabled={busy || count === 0 || (mode !== 'replace' && chosen.size === 0)}
            className="rounded-xl bg-gray-950 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
          >
            {busy ? 'Updating…' : `${action} on ${count} lead${count === 1 ? '' : 's'}`}
          </button>
        </div>
      </form>
    </dialog>
  );
}
