import hljs from 'highlight.js';

const LANGUAGE_ALIASES: Record<string, string> = {
  sh: 'bash',
  zsh: 'bash',
  shell: 'bash',
  fish: 'bash',
  console: 'bash',
  terminal: 'bash',
  ts: 'typescript',
  tsx: 'typescript',
  mts: 'typescript',
  cts: 'typescript',
  js: 'javascript',
  jsx: 'javascript',
  mjs: 'javascript',
  cjs: 'javascript',
  py: 'python',
  py3: 'python',
  python3: 'python',
  yml: 'yaml',
  objc: 'objectivec',
  'obj-c': 'objectivec',
  'objective-c': 'objectivec',
  mm: 'objectivec',
  rs: 'rust',
  rb: 'ruby',
  'c++': 'cpp',
  cxx: 'cpp',
  cc: 'cpp',
  hpp: 'cpp',
  hh: 'cpp',
  h: 'c',
  cs: 'csharp',
  'c#': 'csharp',
  kt: 'kotlin',
  kts: 'kotlin',
  md: 'markdown',
  mmd: 'mermaid',
  tex: 'latex',
  ps1: 'powershell',
  pwsh: 'powershell',
  docker: 'dockerfile',
  containerfile: 'dockerfile',
  proto: 'protobuf',
  gql: 'graphql',
  tf: 'hcl',
  hcl: 'ini',
  conf: 'nginx',
  zsh_history: 'bash',
  txt: 'plaintext',
  text: 'plaintext',
  plain: 'plaintext',
  htm: 'xml',
  html: 'xml',
  svg: 'xml',
  plist: 'xml',
  ex: 'elixir',
  exs: 'elixir',
  erl: 'erlang',
  hs: 'haskell',
  ml: 'ocaml',
  pl: 'perl',
  pm: 'perl',
};

const RAW_CURATED_LANGUAGES = [
  'bash',
  'c',
  'cpp',
  'csharp',
  'css',
  'dart',
  'diff',
  'dockerfile',
  'elixir',
  'erlang',
  'go',
  'graphql',
  'groovy',
  'haskell',
  'http',
  'ini',
  'java',
  'javascript',
  'json',
  'kotlin',
  'latex',
  'less',
  'lua',
  'makefile',
  'markdown',
  'matlab',
  'nginx',
  'nix',
  'objectivec',
  'ocaml',
  'perl',
  'php',
  'powershell',
  'protobuf',
  'python',
  'r',
  'ruby',
  'rust',
  'scala',
  'scss',
  'shell',
  'sql',
  'swift',
  'typescript',
  'xml',
  'yaml',
];

export const CURATED_LANGUAGES: string[] = RAW_CURATED_LANGUAGES.filter((lang) =>
  Boolean(hljs.getLanguage(lang))
);

export const LAZY_HIGHLIGHT_THRESHOLD = 50;

export function normalizeLanguageHint(rawHint: string): string {
  const token = rawHint.trim().split(/\s+/)[0]?.toLowerCase() ?? '';
  if (!token) return '';
  return LANGUAGE_ALIASES[token] ?? token;
}

export function escapeHTML(str: string): string {
  return str
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function highlightCodeString(
  code: string,
  normalizedLang: string
): { html: string; label: string; isAuto: boolean } {
  if (normalizedLang && normalizedLang !== 'plaintext' && hljs.getLanguage(normalizedLang)) {
    const result = hljs.highlight(code, { language: normalizedLang, ignoreIllegals: true });
    return { html: result.value, label: normalizedLang, isAuto: false };
  }

  if (normalizedLang === 'plaintext') {
    return { html: escapeHTML(code), label: 'plaintext', isAuto: false };
  }

  if (normalizedLang) {
    return { html: escapeHTML(code), label: normalizedLang, isAuto: false };
  }

  // Omitted language hint: auto-detect across curated developer languages
  const trimmed = code.trim();
  if (!trimmed) {
    return { html: escapeHTML(code), label: 'text · auto', isAuto: true };
  }

  const auto = hljs.highlightAuto(code, CURATED_LANGUAGES);
  const detected = auto.language ?? 'plaintext';
  return {
    html: auto.value || escapeHTML(code),
    label: `${detected} · auto`,
    isAuto: true,
  };
}

export function renderCodeCardHTML(
  code: string,
  rawHint: string,
  sourceLine: number | null,
  deferHighlight: boolean
): string {
  const normalizedLang = normalizeLanguageHint(rawHint);
  const lineAttr = sourceLine !== null ? ` data-source-line="${sourceLine}"` : '';

  if (deferHighlight) {
    const badgeLabel = normalizedLang || 'auto';
    const pendingMode = normalizedLang ? 'explicit' : 'auto';
    return [
      `<div class="markyd-code-card"${lineAttr} data-hljs-pending="${pendingMode}" data-lang="${escapeHTML(normalizedLang)}">`,
      `<div class="markyd-code-header">`,
      `<span class="markyd-code-lang">${escapeHTML(badgeLabel)}</span>`,
      `<button type="button" class="markyd-copy-btn" aria-label="Copy code">Copy</button>`,
      `</div>`,
      `<pre><code class="hljs${normalizedLang ? ` language-${escapeHTML(normalizedLang)}` : ''}">${escapeHTML(code)}</code></pre>`,
      `</div>`,
    ].join('');
  }

  const { html, label, isAuto } = highlightCodeString(code, normalizedLang);
  const langClass = label.split(' ')[0];
  return [
    `<div class="markyd-code-card"${lineAttr} data-lang="${escapeHTML(langClass)}"${isAuto ? ' data-auto="true"' : ''}>`,
    `<div class="markyd-code-header">`,
    `<span class="markyd-code-lang">${escapeHTML(label)}</span>`,
    `<button type="button" class="markyd-copy-btn" aria-label="Copy code">Copy</button>`,
    `</div>`,
    `<pre><code class="hljs language-${escapeHTML(langClass)}">${html}</code></pre>`,
    `</div>`,
  ].join('');
}

function applyDeferredHighlight(card: HTMLElement): void {
  const pendingMode = card.getAttribute('data-hljs-pending');
  if (!pendingMode) return;

  const codeEl = card.querySelector('pre > code');
  const badgeEl = card.querySelector('.markyd-code-lang');
  if (!codeEl) return;

  const rawCode = codeEl.textContent ?? '';
  const hint = pendingMode === 'explicit' ? card.getAttribute('data-lang') ?? '' : '';
  const { html, label, isAuto } = highlightCodeString(rawCode, hint);

  codeEl.innerHTML = html;
  const langClass = label.split(' ')[0];
  codeEl.className = `hljs language-${langClass}`;
  if (badgeEl) {
    badgeEl.textContent = label;
  }
  if (isAuto) {
    card.setAttribute('data-auto', 'true');
  }
  card.setAttribute('data-lang', langClass);
  card.removeAttribute('data-hljs-pending');
}

async function copyTextToClipboard(text: string): Promise<boolean> {
  if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch {
      // Fall through to execCommand fallback
    }
  }
  const textarea = document.createElement('textarea');
  textarea.value = text;
  textarea.setAttribute('readonly', 'true');
  textarea.style.position = 'fixed';
  textarea.style.opacity = '0';
  document.body.appendChild(textarea);
  textarea.select();
  let ok = false;
  try {
    ok = document.execCommand('copy');
  } finally {
    textarea.remove();
  }
  return ok;
}

export function hydrateCodeBlocks(root: HTMLElement): () => void {
  const copyHandler = async (event: Event) => {
    const target = event.target as HTMLElement | null;
    const button = target?.closest('.markyd-copy-btn') as HTMLButtonElement | null;
    if (!button) return;

    const card = button.closest('.markyd-code-card');
    const codeEl = card?.querySelector('pre > code');
    if (!codeEl) return;

    const ok = await copyTextToClipboard(codeEl.textContent ?? '');
    if (ok) {
      button.textContent = 'Copied';
      button.classList.add('is-copied');
      window.setTimeout(() => {
        button.textContent = 'Copy';
        button.classList.remove('is-copied');
      }, 1500);
    }
  };

  root.addEventListener('click', copyHandler);

  const pendingCards = Array.from(
    root.querySelectorAll<HTMLElement>('.markyd-code-card[data-hljs-pending]')
  );

  let observer: IntersectionObserver | null = null;
  if (pendingCards.length > 0) {
    if ('IntersectionObserver' in window) {
      observer = new IntersectionObserver(
        (entries) => {
          for (const entry of entries) {
            if (!entry.isIntersecting) continue;
            const card = entry.target as HTMLElement;
            applyDeferredHighlight(card);
            observer?.unobserve(card);
          }
        },
        { rootMargin: '320px 0px' }
      );
      for (const card of pendingCards) {
        observer.observe(card);
      }
    } else {
      for (const card of pendingCards) {
        applyDeferredHighlight(card);
      }
    }
  }

  return () => {
    root.removeEventListener('click', copyHandler);
    observer?.disconnect();
  };
}
