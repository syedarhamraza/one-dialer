"use client";

import { type ReactNode, type RefObject, useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import Link from "next/link";
import { CheckIcon, GlobeIcon, ListIcon, XIcon } from "@phosphor-icons/react";

export type MenuLink = { label: string; href: string; external?: boolean };
/** One language of the page: its own name, its code and the page's address in it. */
export type LanguageLink = { lang: string; name: string; href: string; current: boolean };

/** A header button's panel: open state, closing on Escape, a tap outside it or scrolling. */
function usePanel() {
  const [open, setOpen] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const panel = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === "Escape" && setOpen(false);
    const onDown = (e: PointerEvent) => root.current?.contains(e.target as Node) || panel.current?.contains(e.target as Node) || setOpen(false);
    // Scrolling down hides the header (Motion.tsx), so the panel goes with it.
    const onScroll = () => setOpen(false);
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown);
    window.addEventListener("scroll", onScroll, { passive: true });
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown);
      window.removeEventListener("scroll", onScroll);
    };
  }, [open]);

  return { open, setOpen, root, panel };
}

/** The panel under the header pill, in <body>: a blur nested in another blur only sees its parent, not the page. */
function Panel({ id, panel, className, children }: { id: string; panel: RefObject<HTMLDivElement | null>; className: string; children: ReactNode }) {
  return createPortal(
    <div ref={panel} id={id} className={`glass fixed top-20 right-[clamp(16px,4.4vw,64px)] z-50 rounded-[var(--radius-card)] p-2 ${className}`}>
      {children}
    </div>,
    document.body,
  );
}

/** The header's links on phones, where the pill only has room for Get the app: a round button beside it opens them, and the languages, in a glass panel. */
export function MobileMenu({ links, languages, languageLabel, open: openLabel, close: closeLabel }: { links: MenuLink[]; languages: LanguageLink[]; languageLabel: string; open: string; close: string }) {
  const { open, setOpen, root, panel } = usePanel();
  const close = () => setOpen(false);
  const item = "press block rounded-2xl px-5 py-3.5 text-[17px] font-semibold text-ink transition-colors hover:bg-white/10";
  return (
    <div ref={root} className="relative ml-1.5 md:hidden">
      <button
        type="button"
        aria-label={open ? closeLabel : openLabel}
        aria-expanded={open}
        aria-controls="mobile-menu"
        onClick={() => setOpen((o) => !o)}
        className="press grid h-10 w-10 place-items-center rounded-full bg-white/10 text-ink transition-colors hover:bg-white/[0.16]"
      >
        {open ? <XIcon size={20} weight="bold" /> : <ListIcon size={20} weight="bold" />}
      </button>
      {open && (
        <Panel id="mobile-menu" panel={panel} className="w-[min(86vw,300px)] md:hidden">
          {links.map((l) =>
            l.external ? (
              <a key={l.href} href={l.href} target="_blank" rel="noopener noreferrer" onClick={close} className={item}>
                {l.label}
              </a>
            ) : (
              <Link key={l.href} href={l.href} onClick={close} className={item}>
                {l.label}
              </Link>
            ),
          )}
          <nav aria-label={languageLabel} className="mt-1 border-t border-white/10 px-3 pt-3 pb-2">
            <p className="flex items-center gap-2 px-2 pb-2 text-[13px] text-ink-3">
              <GlobeIcon size={15} weight="bold" aria-hidden />
              {languageLabel}
            </p>
            <div className="flex flex-wrap gap-1.5">
              {languages.map((l) => (
                <Link
                  key={l.lang}
                  href={l.href}
                  lang={l.lang}
                  hrefLang={l.lang}
                  aria-current={l.current ? "page" : undefined}
                  onClick={close}
                  className="press inline-flex h-9 items-center rounded-full px-3.5 text-[15px] text-ink-2 transition-colors hover:text-ink aria-[current]:bg-white/10 aria-[current]:font-semibold aria-[current]:text-ink"
                >
                  {l.name}
                </Link>
              ))}
            </div>
          </nav>
        </Panel>
      )}
    </div>
  );
}

/** The header's language switch on tablets and computers: a globe with the current language's code, opening the list of languages. */
export function LanguageMenu({ languages, label }: { languages: LanguageLink[]; label: string }) {
  const { open, setOpen, root, panel } = usePanel();
  const current = languages.find((l) => l.current);
  return (
    <div ref={root} className="max-md:hidden">
      <button
        type="button"
        aria-label={label}
        aria-expanded={open}
        aria-controls="language-menu"
        onClick={() => setOpen((o) => !o)}
        className="press inline-flex h-10 items-center gap-1.5 rounded-full px-3 transition-colors hover:text-ink aria-expanded:text-ink"
      >
        <GlobeIcon size={17} weight="bold" aria-hidden />
        <span className="text-[14px] font-semibold uppercase">{current?.lang}</span>
      </button>
      {open && (
        <Panel id="language-menu" panel={panel} className="w-56 max-md:hidden">
          <nav aria-label={label}>
            {languages.map((l) => (
              <Link
                key={l.lang}
                href={l.href}
                lang={l.lang}
                hrefLang={l.lang}
                aria-current={l.current ? "page" : undefined}
                onClick={() => setOpen(false)}
                className="press flex items-center justify-between rounded-2xl px-4 py-3 text-[16px] text-ink-2 transition-colors hover:bg-white/10 hover:text-ink aria-[current]:font-semibold aria-[current]:text-ink"
              >
                {l.name}
                {l.current && <CheckIcon size={16} weight="bold" aria-hidden />}
              </Link>
            ))}
          </nav>
        </Panel>
      )}
    </div>
  );
}
