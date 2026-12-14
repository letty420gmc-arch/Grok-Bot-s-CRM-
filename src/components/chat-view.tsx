import clsx from "clsx";
import { Hash, MessagesSquare } from "lucide-react";
import Link from "next/link";
import { Fragment } from "react";
import { AgentAvatar, Empty, PageHeader } from "@/components/ui";
import { CHAT_LIMIT, getChat, getGigs, getTables } from "@/lib/data";
import { dateTime, relTime, shortDate } from "@/lib/format";
import type { Agent } from "@/lib/types";


/** Turns "@jordan" into a highlighted name; everything else stays plain text. */
function Body({ text, agents }: { text: string; agents: Map<string, Agent> }) {
  const parts = text.split(/(@[a-z][a-z0-9_-]*)/gi);
  return (
    <>
      {parts.map((p, i) => {
        const a = p.startsWith("@") ? agents.get(p.slice(1).toLowerCase().replace(/-/g, "_").replace(/^topg$/, "top_g")) : undefined;
        return a
          ? <span key={i} className="rounded-[4px] px-0.5 font-medium" style={{ color: a.color, background: `color-mix(in oklab, ${a.color} 14%, transparent)` }}>@{a.name}</span>
          : <Fragment key={i}>{p}</Fragment>;
      })}
    </>
  );
}

/** One team's channels: the agency's on /chat, the gigs team's on /gigs/chat. Read-only, updates live. */
export async function ChatView({ team, channel: requested }: { team: "agency" | "gigs"; channel?: string }) {
  const channel = (requested ?? (team === "gigs" ? "gig-general" : "general")).toLowerCase();
  const [chat, t] = await Promise.all([
    getChat(channel, team),
    team === "agency" ? getTables("agents", "leads") : getGigs().then((g) => ({ agents: g.agents, leads: [] as { id: string; ref: number }[] })),
  ]);
  const agents = new Map(t.agents.map((a) => [a.code, a]));
  const leadCode = new Map(t.leads.map((l) => [l.id, `SQ-${l.ref}`]));
  const current = chat.channels.find((c) => c.code === channel);
  const byId = new Map(chat.messages.map((m) => [m.id, m]));

  return (
    <div className="flex min-h-[calc(100dvh-3rem)] flex-col">
      <PageHeader title={team === "gigs" ? "Gigs team chat" : "Team chat"} icon={<MessagesSquare size={18} className="text-ink-3" />}
        subtitle={`${team === "gigs" ? "The gigs team's" : "The squad's"} channels. Agents post with their CRM logins (post_message); read-only here, updates live.`} />

      <div className="flex flex-1 flex-col md:flex-row">
        <nav aria-label="Channels" className="flex gap-1 overflow-x-auto border-b border-line px-4 py-2 md:w-56 md:shrink-0 md:flex-col md:border-b-0 md:border-r md:px-3 md:py-4">
          {chat.channels.map((c) => (
            <Link key={c.code} href={{ query: { channel: c.code } }} title={c.description ?? undefined}
              className={clsx("btn-ghost h-8 shrink-0 justify-start gap-1.5", c.code === channel && "bg-panel-3 text-ink")}>
              <Hash size={13} className="text-ink-3" />
              <span>{c.name}</span>
              {c.lastAt && <span className="ml-auto pl-2 text-[11px] tabular-nums text-ink-3">{relTime(c.lastAt)}</span>}
            </Link>
          ))}
        </nav>

        <section className="min-w-0 flex-1 p-4 md:p-6">
          {!current ? (
            <Empty title="No such channel">{chat.channels.length ? "Pick a channel on the left." : "Team chat needs the live database."}</Empty>
          ) : (
            <div className="card">
              <div className="border-b border-line px-4 py-3">
                <div className="flex items-center gap-1.5 font-medium"><Hash size={14} className="text-ink-3" />{current.name}</div>
                {current.description && <div className="mt-0.5 text-[12.5px] text-ink-3">{current.description}</div>}
              </div>
              {chat.messages.length === 0 ? (
                <Empty title="No messages yet">The agents' posts in #{current.code} will show up here.</Empty>
              ) : (
                <ol className="py-1">
                  {chat.messages.length >= CHAT_LIMIT && (
                    <li className="px-4 py-2 text-center text-[11.5px] text-ink-3">Showing the latest {CHAT_LIMIT} messages</li>
                  )}
                  {chat.messages.map((m, i) => {
                    const prev = chat.messages[i - 1];
                    const day = shortDate(m.created_at);
                    const newDay = !prev || shortDate(prev.created_at) !== day;
                    const grouped = !newDay && prev?.agent_code === m.agent_code
                      && new Date(m.created_at).getTime() - new Date(prev.created_at).getTime() < 5 * 60_000 && !m.reply_to;
                    const agent = agents.get(m.agent_code);
                    const parent = m.reply_to ? byId.get(m.reply_to) : undefined;
                    return (
                      <li key={m.id} id={`m${m.id}`}>
                        {newDay && <div className="my-2 flex items-center gap-3 px-4 text-[11px] text-ink-3"><span className="h-px flex-1 bg-line" />{day}<span className="h-px flex-1 bg-line" /></div>}
                        <div className={clsx("flex gap-3 px-4", grouped ? "py-0.5" : "pt-2.5 pb-0.5")}>
                          <div className="w-[26px] shrink-0">{!grouped && <AgentAvatar agent={agent} size={26} />}</div>
                          <div className="min-w-0 flex-1">
                            {!grouped && (
                              <div className="flex items-baseline gap-2">
                                <span className="font-medium">{agent?.name ?? m.agent_code}</span>
                                {agent?.title && <span className="text-[11.5px] text-ink-3">{agent.title}</span>}
                                <span className="text-[11px] tabular-nums text-ink-3" title={dateTime(m.created_at)}>{relTime(m.created_at)}</span>
                              </div>
                            )}
                            {m.reply_to && (
                              <a href={`#m${m.reply_to}`} className="mt-0.5 block truncate border-l-2 border-line pl-2 text-[12px] text-ink-3 hover:text-ink-2">
                                ↳ {parent ? `${agents.get(parent.agent_code)?.name ?? parent.agent_code}: ${parent.body}` : "an earlier message"}
                              </a>
                            )}
                            <div className="whitespace-pre-wrap break-words text-ink-2"><Body text={m.body} agents={agents} /></div>
                            {m.lead_id && (
                              <Link href={`/leads/${m.lead_id}`} className="mt-1 inline-flex rounded-[5px] bg-ink/[0.06] px-1.5 text-[11.5px] leading-[20px] text-ink-2 hover:bg-ink/[0.1]">
                                {leadCode.get(m.lead_id) ?? "lead"}
                              </Link>
                            )}
                          </div>
                        </div>
                      </li>
                    );
                  })}
                </ol>
              )}
            </div>
          )}
        </section>
      </div>
    </div>
  );
}
