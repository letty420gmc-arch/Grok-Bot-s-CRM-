import { pageTitle } from "@/i18n/server";
import { ChatView } from "@/components/chat-view";

export const generateMetadata = pageTitle("Gigs team chat");

export default async function GigChatPage({ searchParams }: { searchParams: Promise<{ channel?: string }> }) {
  const sp = await searchParams;
  return <ChatView team="gigs" channel={sp.channel} />;
}
