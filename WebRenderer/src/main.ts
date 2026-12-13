import {
  type DocumentKind,
  renderMarkdownToFragment,
  type TOCItem,
} from './markdownPipeline';
import {
  clearMermaidInstances,
  extractMermaidSVGs,
  hydrateMermaidBlocks,
  panActiveStage,
  renderStandaloneMermaid,
  resetActiveStage,
  type ResolvedAppearance,
  syncMermaidTheme,
  zoomActiveStage,
} from './mermaidZoom';
import { hydrateCodeBlocks } from './syntaxHighlighter';

export interface RenderDocumentPayload {
  docToken: string;
  content: string;
  kind?: DocumentKind;
  themeId?: string;
  resolvedAppearance?: ResolvedAppearance;
  glassOpacity?: number;
  fontScale?: number;
  allowRemoteImages?: boolean;
  enableMath?: boolean;
  enableCallouts?: boolean;
  enableFrontmatterCard?: boolean;
  preserveScroll?: boolean;
}

export interface ThemeOptions {
  themeId?: string;
  resolvedAppearance?: ResolvedAppearance | 'system';
  glassOpacity?: number;
  fontScale?: number;
}

interface ScrollAnchor {
  sourceLine: number | null;
  offsetTop: number;
  scrollY: number;
}

interface WebKitMessageHandler {
  postMessage: (message: unknown) => void;
}

declare global {
  interface Window {
    webkit?: {
      messageHandlers?: {
        markyd?: WebKitMessageHandler;
      };
    };
    MarkydBridge: {
      renderDocument: (payload: RenderDocumentPayload) => Promise<void>;
      applyTheme: (opts: ThemeOptions) => Promise<void>;
      scrollToHeading: (id: string) => void;
      scrollBy: (dx: number, dy: number) => void;
      scrollPages: (pages: number) => void;
      scrollToEdge: (edge: 'top' | 'bottom') => void;
      jumpHeading: (delta: number) => void;
      findInPage: (query: string, forward?: boolean) => void;
      clearFind: () => void;
      getRenderedHTML: () => string;
      extractMermaidSVGs: () => string[];
    };
  }
}

let currentThemeId = 'liquid-glass';
let currentAppearance: ResolvedAppearance = 'dark';
let cleanupCodeBlocks: () => void = () => {};
let headingObserver: IntersectionObserver | null = null;
let lastActiveHeadingId: string | null = null;
let currentTOCItems: TOCItem[] = [];

// Find-in-page state
let lastFindQuery = '';
let findHitElements: HTMLElement[] = [];
let activeFindIndex = 0;

function postToSwift(payload: Record<string, unknown>): void {
  try {
    window.webkit?.messageHandlers?.markyd?.postMessage(payload);
  } catch {
    // No-op when previewed outside WKWebView
  }
}

function getRoot(): HTMLElement {
  return document.getElementById('markyd-root') as HTMLElement;
}

function resolveAppearance(value?: ResolvedAppearance | 'system'): ResolvedAppearance {
  if (value === 'light' || value === 'dark') return value;
  return window.matchMedia?.('(prefers-color-scheme: light)').matches ? 'light' : 'dark';
}

async function applyTheme(opts: ThemeOptions = {}): Promise<void> {
  const html = document.documentElement;
  const nextTheme = opts.themeId || currentThemeId;
  const nextAppearance = resolveAppearance(opts.resolvedAppearance ?? currentAppearance);

  const themeChanged = nextTheme !== currentThemeId || nextAppearance !== currentAppearance;
  currentThemeId = nextTheme;
  currentAppearance = nextAppearance;

  html.dataset.theme = nextTheme;
  html.dataset.appearance = nextAppearance;
  html.style.colorScheme = nextAppearance;

  if (typeof opts.glassOpacity === 'number' && Number.isFinite(opts.glassOpacity)) {
    const clamped = Math.max(0.1, Math.min(1, opts.glassOpacity));
    html.style.setProperty('--glass-opacity', String(clamped));
  }

  if (typeof opts.fontScale === 'number' && Number.isFinite(opts.fontScale)) {
    const clamped = Math.max(0.5, Math.min(3, opts.fontScale));
    html.style.setProperty('--font-scale', String(clamped));
  }

  if (themeChanged) {
    await syncMermaidTheme(currentThemeId, currentAppearance);
  }
}

function captureScrollAnchor(root: HTMLElement): ScrollAnchor {
  const blocks = Array.from(root.querySelectorAll<HTMLElement>('[data-source-line]'));
  for (const el of blocks) {
    const rect = el.getBoundingClientRect();
    if (rect.bottom >= 20) {
      return {
        sourceLine: Number(el.getAttribute('data-source-line')) || null,
        offsetTop: rect.top,
        scrollY: window.scrollY,
      };
    }
  }
  return { sourceLine: null, offsetTop: 0, scrollY: window.scrollY };
}

function restoreScrollAnchor(root: HTMLElement, anchor: ScrollAnchor): void {
  if (anchor.sourceLine !== null) {
    const blocks = Array.from(root.querySelectorAll<HTMLElement>('[data-source-line]'));
    let match: HTMLElement | null = null;
    for (const el of blocks) {
      const line = Number(el.getAttribute('data-source-line')) || 0;
      if (line >= anchor.sourceLine) {
        match = el;
        break;
      }
    }
    if (match) {
      const rect = match.getBoundingClientRect();
      const targetY = Math.max(0, window.scrollY + rect.top - anchor.offsetTop);
      window.scrollTo({ top: targetY, behavior: 'instant' as ScrollBehavior });
      return;
    }
  }
  window.scrollTo({ top: anchor.scrollY, behavior: 'instant' as ScrollBehavior });
}

function setupHeadingScrollSpy(root: HTMLElement, tocItems: TOCItem[]): void {
  headingObserver?.disconnect();
  headingObserver = null;
  lastActiveHeadingId = null;
  currentTOCItems = tocItems;

  if (tocItems.length === 0) return;

  const headings = tocItems
    .map((item) => document.getElementById(item.id))
    .filter((el): el is HTMLElement => el !== null);
  if (headings.length === 0) return;

  const updateActiveFromViewport = () => {
    let chosen: string | null = null;
    const threshold = 96;
    for (const h of headings) {
      if (h.getBoundingClientRect().top <= threshold) {
        chosen = h.id;
      } else {
        break;
      }
    }
    if (!chosen && headings.length > 0) {
      chosen = headings[0].id;
    }
    if (chosen && chosen !== lastActiveHeadingId) {
      lastActiveHeadingId = chosen;
      postToSwift({ type: 'activeHeadingChanged', id: chosen });
    }
  };

  if ('IntersectionObserver' in window) {
    headingObserver = new IntersectionObserver(
      () => {
        updateActiveFromViewport();
      },
      { rootMargin: '-56px 0px -70% 0px', threshold: [0, 1] }
    );
    for (const h of headings) {
      headingObserver.observe(h);
    }
  }

  updateActiveFromViewport();
}

let lastGPressTime = 0;

function isMermaidStage(): boolean {
  return document.body.classList.contains('is-mermaid-stage');
}

function scrollByOffset(dx: number, dy: number): void {
  if (isMermaidStage()) {
    panActiveStage(-dx, -dy);
    return;
  }
  window.scrollBy({ left: dx, top: dy, behavior: 'smooth' });
}

function scrollPages(pages: number): void {
  const dy = pages * window.innerHeight;
  if (isMermaidStage()) {
    panActiveStage(0, -dy);
    return;
  }
  window.scrollBy({ left: 0, top: dy, behavior: 'smooth' });
}

function scrollToEdge(edge: 'top' | 'bottom'): void {
  if (isMermaidStage()) {
    if (edge === 'top') {
      resetActiveStage();
    }
    return;
  }
  const top = edge === 'top' ? 0 : Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
  window.scrollTo({ top, behavior: 'smooth' });
}

function jumpHeading(delta: number): void {
  if (currentTOCItems.length === 0 || delta === 0) return;

  let currentIdx = -1;
  if (lastActiveHeadingId) {
    currentIdx = currentTOCItems.findIndex((item) => item.id === lastActiveHeadingId);
  }
  if (currentIdx === -1) {
    const threshold = 96;
    for (let i = 0; i < currentTOCItems.length; i++) {
      const el = document.getElementById(currentTOCItems[i].id);
      if (el && el.getBoundingClientRect().top <= threshold) {
        currentIdx = i;
      }
    }
  }

  const step = delta > 0 ? 1 : -1;
  const baseIdx = currentIdx === -1 ? (step > 0 ? -1 : currentTOCItems.length) : currentIdx;
  const targetIdx = Math.max(0, Math.min(currentTOCItems.length - 1, baseIdx + step));
  const target = currentTOCItems[targetIdx];
  if (target) {
    scrollToHeading(target.id);
  }
}

function scrollToHeading(id: string): void {
  if (!id) return;
  const target = document.getElementById(id);
  if (!target) return;

  // Expand collapsed details ancestors if necessary
  let parent: HTMLElement | null = target.parentElement;
  while (parent) {
    if (parent.tagName === 'DETAILS') {
      (parent as HTMLDetailsElement).open = true;
    }
    parent = parent.parentElement;
  }

  target.scrollIntoView({ behavior: 'smooth', block: 'start' });
  if (id !== lastActiveHeadingId) {
    lastActiveHeadingId = id;
    postToSwift({ type: 'activeHeadingChanged', id });
  }
}

function clearFindMarks(root: HTMLElement): void {
  const marks = Array.from(root.querySelectorAll('mark.markyd-find-hit'));
  for (const mark of marks) {
    const parent = mark.parentNode;
    if (!parent) continue;
    parent.replaceChild(document.createTextNode(mark.textContent ?? ''), mark);
    parent.normalize();
  }
  findHitElements = [];
  activeFindIndex = 0;
}

function clearFind(): void {
  const root = getRoot();
  clearFindMarks(root);
  lastFindQuery = '';
  postToSwift({ type: 'findResults', activeIndex: 0, totalCount: 0 });
}

function activateFindHit(index: number): void {
  if (findHitElements.length === 0) return;

  for (const el of findHitElements) {
    el.classList.remove('is-active');
  }
  const safeIdx = ((index % findHitElements.length) + findHitElements.length) % findHitElements.length;
  activeFindIndex = safeIdx;
  const activeEl = findHitElements[safeIdx];
  activeEl.classList.add('is-active');

  let parent: HTMLElement | null = activeEl.parentElement;
  while (parent) {
    if (parent.tagName === 'DETAILS') {
      (parent as HTMLDetailsElement).open = true;
    }
    parent = parent.parentElement;
  }

  activeEl.scrollIntoView({ behavior: 'smooth', block: 'center' });
  postToSwift({
    type: 'findResults',
    activeIndex: activeFindIndex,
    totalCount: findHitElements.length,
  });
}

function findInPage(query: string, forward = true): void {
  const root = getRoot();
  const normalized = query;

  if (!normalized) {
    clearFind();
    return;
  }

  if (normalized === lastFindQuery && findHitElements.length > 0) {
    const next = forward ? activeFindIndex + 1 : activeFindIndex - 1;
    activateFindHit(next);
    return;
  }

  clearFindMarks(root);
  lastFindQuery = normalized;
  const lowerQuery = normalized.toLowerCase();

  const textNodes: Text[] = [];
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode(node) {
      const parent = node.parentElement;
      if (!parent) return NodeFilter.FILTER_REJECT;
      if (
        parent.closest(
          '.markyd-code-header, .markyd-mermaid-toolbar, .katex-mathml, script, style, svg'
        )
      ) {
        return NodeFilter.FILTER_REJECT;
      }
      return node.nodeValue && node.nodeValue.toLowerCase().includes(lowerQuery)
        ? NodeFilter.FILTER_ACCEPT
        : NodeFilter.FILTER_REJECT;
    },
  });

  let currentNode = walker.nextNode();
  while (currentNode) {
    textNodes.push(currentNode as Text);
    currentNode = walker.nextNode();
  }

  const hits: HTMLElement[] = [];
  const queryLen = normalized.length;

  for (const textNode of textNodes) {
    const text = textNode.nodeValue ?? '';
    const lowerText = text.toLowerCase();
    const frag = document.createDocumentFragment();
    let cursor = 0;

    while (cursor < text.length) {
      const matchIdx = lowerText.indexOf(lowerQuery, cursor);
      if (matchIdx === -1) {
        frag.appendChild(document.createTextNode(text.slice(cursor)));
        break;
      }
      if (matchIdx > cursor) {
        frag.appendChild(document.createTextNode(text.slice(cursor, matchIdx)));
      }
      const mark = document.createElement('mark');
      mark.className = 'markyd-find-hit';
      mark.textContent = text.slice(matchIdx, matchIdx + queryLen);
      frag.appendChild(mark);
      hits.push(mark);
      cursor = matchIdx + queryLen;
    }

    textNode.parentNode?.replaceChild(frag, textNode);
  }

  findHitElements = hits;
  if (hits.length === 0) {
    activeFindIndex = 0;
    postToSwift({ type: 'findResults', activeIndex: 0, totalCount: 0 });
    return;
  }

  activateFindHit(forward ? 0 : hits.length - 1);
}

async function renderDocument(payload: RenderDocumentPayload): Promise<void> {
  const root = getRoot();
  const preserveScroll = Boolean(payload.preserveScroll);
  const anchor = preserveScroll ? captureScrollAnchor(root) : null;

  try {
    clearFindMarks(root);
    lastFindQuery = '';
    cleanupCodeBlocks();
    cleanupCodeBlocks = () => {};
    clearMermaidInstances();
    headingObserver?.disconnect();
    headingObserver = null;

    await applyTheme({
      themeId: payload.themeId ?? currentThemeId,
      resolvedAppearance: payload.resolvedAppearance ?? currentAppearance,
      glassOpacity: payload.glassOpacity,
      fontScale: payload.fontScale,
    });

    const kind: DocumentKind = payload.kind ?? 'markdown';

    if (kind === 'mermaid') {
      document.body.classList.add('is-mermaid-stage');
      currentTOCItems = [];
      postToSwift({ type: 'tocUpdated', items: [] });
      await renderStandaloneMermaid(
        root,
        payload.content ?? '',
        currentThemeId,
        currentAppearance
      );
      return;
    }

    document.body.classList.remove('is-mermaid-stage');
    const { fragment, tocItems } = renderMarkdownToFragment({
      docToken: payload.docToken ?? '',
      content: payload.content ?? '',
      kind,
      allowRemoteImages: Boolean(payload.allowRemoteImages),
      enableMath: payload.enableMath !== false,
      enableCallouts: payload.enableCallouts !== false,
      enableFrontmatterCard: payload.enableFrontmatterCard !== false,
    });

    root.replaceChildren(fragment);
    cleanupCodeBlocks = hydrateCodeBlocks(root);
    setupHeadingScrollSpy(root, tocItems);
    postToSwift({ type: 'tocUpdated', items: tocItems });

    await hydrateMermaidBlocks(root, currentThemeId, currentAppearance);

    if (anchor) {
      requestAnimationFrame(() => restoreScrollAnchor(root, anchor));
    } else {
      window.scrollTo({ top: 0, behavior: 'instant' as ScrollBehavior });
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    postToSwift({ type: 'renderError', message });
  }
}

function setupLightbox(): void {
  const dialog = document.getElementById('markyd-lightbox') as HTMLDialogElement | null;
  const img = document.getElementById('markyd-lightbox-img') as HTMLImageElement | null;
  const caption = document.getElementById('markyd-lightbox-caption');
  const zoomBtn = document.getElementById('markyd-lightbox-zoom');
  const closeBtn = document.getElementById('markyd-lightbox-close');
  if (!dialog || !img) return;

  const toggleZoom = () => {
    const actual = dialog.classList.toggle('is-actual-size');
    if (zoomBtn) zoomBtn.textContent = actual ? 'Fit' : '100%';
  };

  closeBtn?.addEventListener('click', () => dialog.close());
  zoomBtn?.addEventListener('click', toggleZoom);
  img.addEventListener('click', toggleZoom);

  // Light-dismiss fallback for WebKit when closedby="any" is unsupported
  if (!('closedBy' in HTMLDialogElement.prototype)) {
    dialog.addEventListener('click', (event) => {
      if (event.target !== dialog) return;
      const rect = dialog.getBoundingClientRect();
      const inside =
        rect.top <= event.clientY &&
        event.clientY <= rect.top + rect.height &&
        rect.left <= event.clientX &&
        event.clientX <= rect.left + rect.width;
      if (!inside) dialog.close();
    });
  }

  getRoot().addEventListener('click', (event) => {
    const target = event.target as HTMLElement | null;
    if (!target || target.tagName !== 'IMG') return;
    if (target.closest('a')) return;

    const clickedImg = target as HTMLImageElement;
    if (!clickedImg.src) return;

    dialog.classList.remove('is-actual-size');
    if (zoomBtn) zoomBtn.textContent = '100%';
    img.src = clickedImg.src;
    img.alt = clickedImg.alt;
    if (caption) {
      caption.textContent = clickedImg.alt || clickedImg.getAttribute('src') || 'Image Preview';
    }
    dialog.showModal();
  });
}

function setupLinkInterception(): void {
  getRoot().addEventListener('click', (event) => {
    const target = event.target as HTMLElement | null;
    const link = target?.closest('a[href]') as HTMLAnchorElement | null;
    if (!link) return;

    const href = link.getAttribute('href') ?? '';
    if (!href) return;

    const newTab = event.metaKey || event.ctrlKey || event.shiftKey || event.button === 1;

    if (link.classList.contains('markyd-wikilink') || href.startsWith('markyd-wikilink://')) {
      event.preventDefault();
      const wikiTarget =
        link.getAttribute('data-wikilink') ||
        decodeURIComponent(href.replace(/^markyd-wikilink:\/\//, ''));
      postToSwift({ type: 'openLink', href: wikiTarget, kind: 'wikilink', newTab });
      return;
    }

    if (href.startsWith('#')) {
      event.preventDefault();
      const headingId = decodeURIComponent(href.slice(1));
      scrollToHeading(headingId);
      return;
    }

    if (/^https?:\/\//i.test(href) || /^mailto:/i.test(href)) {
      event.preventDefault();
      postToSwift({ type: 'openLink', href, kind: 'external', newTab });
      return;
    }

    event.preventDefault();
    postToSwift({ type: 'openLink', href, kind: 'localDocument', newTab });
  });
}

function isEditableOrDialogActive(target: EventTarget | null): boolean {
  if (document.querySelector('dialog[open]')) {
    return true;
  }
  const element = target instanceof Element ? target : document.activeElement;
  if (!element) return false;
  return Boolean(element.closest('input, textarea, select, [contenteditable], dialog[open]'));
}

function setupKeyboardNavigation(): void {
  document.addEventListener('keydown', (event: KeyboardEvent) => {
    if (event.defaultPrevented || event.metaKey || event.altKey) return;
    if (isEditableOrDialogActive(event.target)) return;

    const key = event.key;
    const standaloneMermaid = isMermaidStage();

    if (key !== 'g' || event.shiftKey || event.ctrlKey) {
      lastGPressTime = 0;
    }

    if ((key === 'j' && !event.shiftKey && !event.ctrlKey) || (key === 'ArrowDown' && !event.ctrlKey)) {
      event.preventDefault();
      if (standaloneMermaid) panActiveStage(0, -72);
      else scrollByOffset(0, 72);
      return;
    }

    if ((key === 'k' && !event.shiftKey && !event.ctrlKey) || (key === 'ArrowUp' && !event.ctrlKey)) {
      event.preventDefault();
      if (standaloneMermaid) panActiveStage(0, 72);
      else scrollByOffset(0, -72);
      return;
    }

    if ((key === 'h' && !event.shiftKey && !event.ctrlKey) || (key === 'ArrowLeft' && !event.ctrlKey)) {
      event.preventDefault();
      if (standaloneMermaid) panActiveStage(72, 0);
      else scrollByOffset(-72, 0);
      return;
    }

    if ((key === 'l' && !event.shiftKey && !event.ctrlKey) || (key === 'ArrowRight' && !event.ctrlKey)) {
      event.preventDefault();
      if (standaloneMermaid) panActiveStage(-72, 0);
      else scrollByOffset(72, 0);
      return;
    }

    if (key === 'd' && !event.shiftKey) {
      event.preventDefault();
      scrollPages(0.5);
      return;
    }

    if (key === 'u' && !event.shiftKey) {
      event.preventDefault();
      scrollPages(-0.5);
      return;
    }

    if (key === ' ' && !event.ctrlKey) {
      const targetEl = event.target instanceof Element ? event.target : null;
      if (targetEl?.closest('button, a, summary')) return;
      event.preventDefault();
      scrollPages(event.shiftKey ? -0.85 : 0.85);
      return;
    }

    if (key === 'PageDown' && !event.ctrlKey) {
      event.preventDefault();
      scrollPages(0.85);
      return;
    }

    if (key === 'PageUp' && !event.ctrlKey) {
      event.preventDefault();
      scrollPages(-0.85);
      return;
    }

    if (key === 'g' && !event.shiftKey && !event.ctrlKey) {
      const now = Date.now();
      if (lastGPressTime > 0 && now - lastGPressTime <= 450) {
        event.preventDefault();
        lastGPressTime = 0;
        scrollToEdge('top');
      } else {
        lastGPressTime = now;
      }
      return;
    }

    if (key === 'Home' && !event.ctrlKey) {
      event.preventDefault();
      scrollToEdge('top');
      return;
    }

    if ((key === 'G' || (key === 'g' && event.shiftKey)) && !event.ctrlKey) {
      event.preventDefault();
      scrollToEdge('bottom');
      return;
    }

    if (key === 'End' && !event.ctrlKey) {
      event.preventDefault();
      scrollToEdge('bottom');
      return;
    }

    if (key === ']' && !event.ctrlKey) {
      event.preventDefault();
      jumpHeading(1);
      return;
    }

    if (key === '[' && !event.ctrlKey) {
      event.preventDefault();
      jumpHeading(-1);
      return;
    }

    if (key === '/' && !event.ctrlKey) {
      event.preventDefault();
      postToSwift({ type: 'openFind' });
      return;
    }

    if (key === 'n' && !event.shiftKey && !event.ctrlKey && lastFindQuery) {
      event.preventDefault();
      findInPage(lastFindQuery, true);
      return;
    }

    if ((key === 'N' || (key === 'n' && event.shiftKey)) && !event.ctrlKey && lastFindQuery) {
      event.preventDefault();
      findInPage(lastFindQuery, false);
      return;
    }

    if (standaloneMermaid && !event.ctrlKey) {
      if (key === '+' || key === '=') {
        event.preventDefault();
        zoomActiveStage(1.2);
      } else if (key === '-' || key === '_') {
        event.preventDefault();
        zoomActiveStage(1 / 1.2);
      } else if (key === '0') {
        event.preventDefault();
        resetActiveStage();
      }
    }
  });
}

function formatErrorArg(value: unknown): string {
  if (value instanceof Error) {
    return value.stack || value.message || String(value);
  }
  if (typeof value === 'string') {
    return value;
  }
  if (typeof value === 'object' && value !== null) {
    try {
      return JSON.stringify(value);
    } catch {
      return String(value);
    }
  }
  return String(value);
}

let errorForwardingInstalled = false;

function setupErrorForwarding(): void {
  if (errorForwardingInstalled) return;
  errorForwardingInstalled = true;

  let forwarding = false;
  const emitConsoleError = (message: string) => {
    if (forwarding || !message) return;
    forwarding = true;
    try {
      postToSwift({ type: 'consoleError', message });
    } finally {
      forwarding = false;
    }
  };

  const originalConsoleError = console.error.bind(console);
  console.error = (...args: unknown[]) => {
    originalConsoleError(...args);
    const formatted = args.map(formatErrorArg).join(' ').trim();
    if (formatted) {
      emitConsoleError(formatted);
    }
  };

  window.addEventListener('error', (event: ErrorEvent) => {
    const location =
      event.filename && event.lineno
        ? ` (${event.filename}:${event.lineno}:${event.colno})`
        : '';
    const detail = event.error ? formatErrorArg(event.error) : event.message || 'Runtime error';
    emitConsoleError(`${detail}${location}`);
  });

  window.addEventListener('unhandledrejection', (event: PromiseRejectionEvent) => {
    const detail = formatErrorArg(event.reason);
    emitConsoleError(`Unhandled promise rejection: ${detail}`);
  });
}

function initializeBridge(): void {
  setupErrorForwarding();
  window.MarkydBridge = {
    renderDocument,
    applyTheme,
    scrollToHeading,
    scrollBy: scrollByOffset,
    scrollPages,
    scrollToEdge,
    jumpHeading,
    findInPage,
    clearFind,
    getRenderedHTML: () => getRoot().innerHTML,
    extractMermaidSVGs,
  };

  setupLightbox();
  setupLinkInterception();
  setupKeyboardNavigation();

  // Keep system appearance changes synced if resolvedAppearance is not explicitly pinned
  const media = window.matchMedia?.('(prefers-color-scheme: dark)');
  media?.addEventListener('change', () => {
    if (document.documentElement.dataset.appearance === 'system') {
      void syncMermaidTheme(currentThemeId, resolveAppearance('system'));
    }
  });

  postToSwift({ type: 'ready' });
}

setupErrorForwarding();

if (document.readyState === 'loading') {
  document.addEventListener('DOMContentLoaded', initializeBridge, { once: true });
} else {
  initializeBridge();
}
