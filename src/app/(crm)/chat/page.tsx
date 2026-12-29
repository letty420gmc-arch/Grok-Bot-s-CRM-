import { pageTitle } from "@/i18n/server";
import { ChatView } from "@/components/chat-view";

export const generateMetadata = pageTitle("Team chat");

export default async function ChatPage({ searchParams }: { searchParams: Promise<{ channel?: string }> }) {
  const sp = await searchParams;
  return <ChatView team="agency" channel={sp.channel} />;
}
