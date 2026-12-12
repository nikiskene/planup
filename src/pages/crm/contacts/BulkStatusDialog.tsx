import { useEffect, useRef, useState } from "react";
export default function BulkStatusDialog({
  count,
  statuses,
  busy,
  error,
  onApply,
  onClose,
}: {
  count: number;
  statuses: { key: string; name: string }[];
  busy: boolean;
  error: string;
  onApply: (key: string | null) => void;
  onClose: () => void;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [value, setValue] = useState("");
  useEffect(() => {
    dialog.current?.showModal();
  }, []);
  return (
    <dialog
      ref={dialog}
      onCancel={(e) => {
        e.preventDefault();
        if (!busy) onClose();
      }}
      className="w-[calc(100%-2rem)] max-w-lg rounded-2xl border p-6 backdrop:bg-black/40"
    >
      <form
        onSubmit={(e) => {
          e.preventDefault();
          if (value) onApply(value === "__none" ? null : value);
        }}
      >
        <h2 className="text-xl font-semibold">
          Change category on {count} selected leads
        </h2>
        <p className="mt-2 text-sm text-gray-600">
          Sets the lead status for every selected lead. Tags remain unchanged.
          Leads may leave the current view after the change.
        </p>
        <label className="mt-4 block text-sm font-medium">
          Category / status
          <select
            aria-label="Bulk lead category"
            className="mt-2 w-full rounded-xl border p-3"
            disabled={busy}
            value={value}
            onChange={(e) => setValue(e.target.value)}
          >
            <option value="">Choose a category</option>
            {statuses.map((s) => (
              <option key={s.key} value={s.key}>
                {s.name}
              </option>
            ))}
            <option value="__none">No category / status</option>
          </select>
        </label>
        {error && (
          <p role="alert" className="mt-3 text-sm text-red-700">
            {error}
          </p>
        )}
        <div className="mt-5 flex justify-end gap-3">
          <button
            type="button"
            className="rounded-xl border px-4 py-2"
            disabled={busy}
            onClick={onClose}
          >
            Cancel
          </button>
          <button
            className="rounded-xl bg-gray-950 px-4 py-2 text-white disabled:opacity-40"
            disabled={busy || !value}
          >
            {busy ? "Updating…" : "Change category"}
          </button>
        </div>
      </form>
    </dialog>
  );
}
