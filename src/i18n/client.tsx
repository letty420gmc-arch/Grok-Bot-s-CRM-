"use client";
import { createContext, useContext, type ReactNode } from "react";
import { TR, type Lang } from "./core";

const LangContext = createContext<Lang>("en");
export const LangProvider = ({ lang, children }: { lang: Lang; children: ReactNode }) => <LangContext value={lang}>{children}</LangContext>;
export const useT = () => TR[useContext(LangContext)];
