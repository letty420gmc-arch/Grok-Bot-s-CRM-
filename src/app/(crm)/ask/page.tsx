import { pageTitle } from "@/i18n/server";
import { AskPage } from "@/components/ask-page";

export const generateMetadata = pageTitle("Ask an agent");

export default async function Page({ searchParams }: { searchParams: Promise<{ agent?: string }> }) {
  return <AskPage team="agency" agent={(await searchParams).agent} />;
}
