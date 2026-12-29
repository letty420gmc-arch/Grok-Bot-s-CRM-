import { ProviderError } from "./providers.ts";

/** What an owner is told when the AI did not answer. */
export const message = (e: unknown) => {
  if (e instanceof ProviderError) return e.message;
  if (e instanceof Error && /abort|timed? ?out/i.test(`${e.name} ${e.message}`)) return "The AI took too long to answer. Try a shorter question or a faster model.";
  console.error("ai call", e instanceof Error ? e.name : typeof e);
  return "Could not reach the AI provider. Try again shortly.";
};
