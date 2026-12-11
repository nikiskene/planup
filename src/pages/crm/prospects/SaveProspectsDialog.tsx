import { useEffect, useRef, useState } from 'react';
export default function SaveProspectsDialog({
  tags,
  count,
  busy,
  error,
  onSave,
  onClose,
}: {
  tags: { id: string; name: string }[];
  count: number;
  busy: boolean;
  error: string;
  onSave: (name: string) => void;
  onClose: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [name, setName] = useState('');
  useEffect(() => {
    dialog.current?.showModal();
  }, []);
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
          onSave(name.trim());
        }}
      >
        <h2 className="text-xl font-semibold">Save {count} prospects to Leads</h2>
        <label className="mt-5 block text-sm font-medium">
          List / category
          <input
            autoFocus
            list="prospect-categories"
            maxLength={80}
            value={name}
            onChange={(event) => setName(event.target.value)}
            placeholder="Choose a Lead tag or enter a new name"
            className="mt-2 w-full rounded-xl border px-3 py-2"
          />
          <datalist id="prospect-categories">
            {tags.map((tag) => (
              <option key={tag.id} value={tag.name} />
            ))}
          </datalist>
        </label>
        <p className="mt-2 text-sm text-gray-500">
          Uses your existing Lead tags. Workspace managers can create a new name. Leave empty to save without a
          category. Existing leads can be selected again to add a category; their current tags and contact details are
          kept.
        </p>
        {error && (
          <p role="alert" className="mt-3 text-sm text-red-700">
            {error}
          </p>
        )}
        <div className="mt-6 flex justify-end gap-3">
          <button type="button" disabled={busy} onClick={onClose} className="rounded-xl border px-4 py-2">
            Cancel
          </button>
          <button disabled={busy} className="rounded-xl bg-gray-950 px-4 py-2 text-white disabled:opacity-50">
            {busy ? 'Saving…' : 'Save to Leads'}
          </button>
        </div>
      </form>
    </dialog>
  );
}
