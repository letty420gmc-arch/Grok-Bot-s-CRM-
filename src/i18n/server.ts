import { cookies, headers } from "next/headers";
import { use } from "react";
import { fromHeader, isLang, LANG_COOKIE, TR, type Lang } from "./core";

export async function getLang(): Promise<Lang> {
  const saved = (await cookies()).get(LANG_COOKIE)?.value;
  return isLang(saved) ? saved : fromHeader((await headers()).get("accept-language"));
}
/** In async server components and server functions. */
export const getT = async () => TR[await getLang()];
/** In plain server components (client components get ./client through the "#i18n" import). */
export const useT = () => {
  const saved = use(cookies()).get(LANG_COOKIE)?.value;
  return TR[isLang(saved) ? saved : fromHeader(use(headers()).get("accept-language"))];
};
/** A page's browser-tab title, in the reader's language. */
export const pageTitle = (title: string) => async () => ({ title: (await getT())(title) });
