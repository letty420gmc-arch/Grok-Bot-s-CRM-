import { useT } from "#i18n";
import Link from "next/link";
import { Empty } from "@/components/ui";

export default function CrmNotFound() {
  const tr = useT();
  return (
    <div className="p-4 md:p-8">
      <div className="card">
        <Empty title={tr("Not found")}>
          {tr("This record doesn't exist, was removed, or your role can't see it.")}{" "}
          <Link href="/pipeline" className="text-accent-2 hover:underline">{tr("Back to the pipeline")}</Link>
        </Empty>
      </div>
    </div>
  );
}
