import { AskPage } from "@/components/ask-page";

export const metadata = { title: "Ask an agent" };

export default async function Page({ searchParams }: { searchParams: Promise<{ agent?: string }> }) {
  return <AskPage team="agency" agent={(await searchParams).agent} />;
}
