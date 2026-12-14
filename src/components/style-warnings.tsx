/** "style:" warnings from sales_style_check (hook, pain, cost, next step) and other review notes. */
export function StyleWarnings({ items }: { items?: string[] | null }) {
  if (!items?.length) return null;
  return (
    <ul className="mt-2 grid gap-1 rounded-lg border border-amber-400/20 bg-amber-400/5 px-3 py-2 text-[12px] text-amber-200">
      {items.map((w, i) => <li key={i}>⚠ {w.replace(/^style: /, "")}</li>)}
    </ul>
  );
}
