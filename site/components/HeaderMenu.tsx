"use client";

import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import Link from "next/link";
import { ListIcon, XIcon } from "@phosphor-icons/react";

export type MenuLink = { label: string; href: string; external?: boolean };

/** The header's links on phones, where the pill only has room for Get the app: a round button beside it opens them in a glass panel. */
export function MobileMenu({ links, open: openLabel, close: closeLabel }: { links: MenuLink[]; open: string; close: string }) {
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
      {open &&
        // In <body>, not the header pill: a blur nested in another blur only sees its parent, not the page.
        createPortal(
          <div
            ref={panel}
            id="mobile-menu"
            className="glass fixed top-20 right-[clamp(16px,4.4vw,64px)] z-50 w-[min(78vw,280px)] rounded-[var(--radius-card)] p-2 md:hidden"
          >
            {links.map((l) =>
              l.external ? (
                <a key={l.href} href={l.href} target="_blank" rel="noopener noreferrer" onClick={() => setOpen(false)} className={item}>
                  {l.label}
                </a>
              ) : (
                <Link key={l.href} href={l.href} onClick={() => setOpen(false)} className={item}>
                  {l.label}
                </Link>
              ),
            )}
          </div>,
          document.body,
        )}
    </div>
  );
}
