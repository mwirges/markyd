import DOMPurify from 'dompurify';
import katex from 'katex';
import MarkdownIt from 'markdown-it';
import abbrPlugin from 'markdown-it-abbr';
import deflistPlugin from 'markdown-it-deflist';
import footnotePlugin from 'markdown-it-footnote';
import subPlugin from 'markdown-it-sub';
import supPlugin from 'markdown-it-sup';
import taskListsPlugin from 'markdown-it-task-lists';
import type StateBlock from 'markdown-it/lib/rules_block/state_block.mjs';
import type StateCore from 'markdown-it/lib/rules_core/state_core.mjs';
import type StateInline from 'markdown-it/lib/rules_inline/state_inline.mjs';
import type Token from 'markdown-it/lib/token.mjs';
import {
  escapeHTML,
  LAZY_HIGHLIGHT_THRESHOLD,
  normalizeLanguageHint,
  renderCodeCardHTML,
} from './syntaxHighlighter';

export type DocumentKind = 'markdown' | 'mermaid' | 'multiMarkdown' | 'tabular';

export interface TOCItem {
  id: string;
  level: number;
  title: string;
  sourceLine: number;
}

export interface MarkdownRenderOptions {
  docToken: string;
  content: string;
  kind: DocumentKind;
  allowRemoteImages: boolean;
  enableMath: boolean;
  enableCallouts: boolean;
  enableFrontmatterCard: boolean;
}

export interface MarkdownRenderResult {
  fragment: DocumentFragment;
  tocItems: TOCItem[];
}

interface FrontmatterData {
  format: 'YAML' | 'MultiMarkdown';
  entries: Array<[string, string]>;
  body: string;
  lineOffset: number;
}

const CALLOUT_ICONS: Record<string, string> = {
  note: '<svg class="markyd-callout-icon" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M0 8a8 8 0 1 1 16 0A8 8 0 0 1 0 8Zm8-6.5a6.5 6.5 0 1 0 0 13 6.5 6.5 0 0 0 0-13ZM6.5 7.75A.75.75 0 0 1 7.25 7h1a.75.75 0 0 1 .75.75v2.75h.25a.75.75 0 0 1 0 1.5h-2a.75.75 0 0 1 0-1.5h.25v-2h-.25a.75.75 0 0 1-.75-.75ZM8 6a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"/></svg>',
  tip: '<svg class="markyd-callout-icon" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 1.5c-2.363 0-4 1.69-4 3.75 0 .984.424 1.625.984 2.304l.214.253c.223.264.47.556.673.848.284.411.537.896.621 1.49a.75.75 0 0 1-1.484.211c-.04-.282-.163-.547-.37-.847a8.456 8.456 0 0 0-.542-.68c-.084-.1-.173-.205-.268-.32C3.201 7.75 2.5 6.766 2.5 5.25 2.5 2.31 4.863 0 8 0s5.5 2.31 5.5 5.25c0 1.516-.701 2.5-1.328 3.259-.095.115-.184.22-.268.319-.207.245-.383.453-.541.681-.208.3-.33.565-.37.847a.751.751 0 0 1-1.485-.212c.084-.593.337-1.078.621-1.489.203-.292.45-.584.673-.848.075-.088.147-.173.213-.253.561-.679.985-1.32.985-2.304 0-2.06-1.637-3.75-4-3.75ZM5.75 12h4.5a.75.75 0 0 1 0 1.5h-4.5a.75.75 0 0 1 0-1.5ZM6 15.25a.75.75 0 0 1 .75-.75h2.5a.75.75 0 0 1 0 1.5h-2.5a.75.75 0 0 1-.75-.75Z"/></svg>',
  important: '<svg class="markyd-callout-icon" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M0 1.75C0 .784.784 0 1.75 0h12.5C15.216 0 16 .784 16 1.75v9.5A1.75 1.75 0 0 1 14.25 13H8.06l-2.573 2.573A1.458 1.458 0 0 1 3 14.543V13H1.75A1.75 1.75 0 0 1 0 11.25Zm1.75-.25a.25.25 0 0 0-.25.25v9.5c0 .138.112.25.25.25h2a.75.75 0 0 1 .75.75v2.19l2.72-2.72a.749.749 0 0 1 .53-.22h6.5a.25.25 0 0 0 .25-.25v-9.5a.25.25 0 0 0-.25-.25Zm7 2.25v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 9a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"/></svg>',
  warning: '<svg class="markyd-callout-icon" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M6.457 1.047c.659-1.234 2.427-1.234 3.086 0l6.082 11.378A1.75 1.75 0 0 1 14.082 15H1.918a1.75 1.75 0 0 1-1.543-2.575Zm1.763.707a.25.25 0 0 0-.44 0L1.698 13.132a.25.25 0 0 0 .22.368h12.164a.25.25 0 0 0 .22-.368Zm.53 3.996v2.5a.75.75 0 0 1-1.5 0v-2.5a.75.75 0 0 1 1.5 0ZM9 11a1 1 0 1 1-2 0 1 1 0 0 1 2 0Z"/></svg>',
  caution: '<svg class="markyd-callout-icon" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M4.47.22A.749.749 0 0 1 5 0h6c.199 0 .389.079.53.22l4.25 4.25c.141.14.22.331.22.53v6a.749.749 0 0 1-.22.53l-4.25 4.25A.749.749 0 0 1 11 16H5a.749.749 0 0 1-.53-.22L.22 11.53A.749.749 0 0 1 0 11V5c0-.199.079-.389.22-.53Zm.84 1.28L1.5 5.31v5.38l3.81 3.81h5.38l3.81-3.81V5.31L10.69 1.5ZM8 4a.75.75 0 0 1 .75.75v3.5a.75.75 0 0 1-1.5 0v-3.5A.75.75 0 0 1 8 4Zm0 8a1 1 0 1 1 0-2 1 1 0 0 1 0 2Z"/></svg>',
};

function calloutIconFor(type: string): string {
  if (type === 'tip' || type === 'hint' || type === 'success' || type === 'check' || type === 'done') {
    return CALLOUT_ICONS.tip;
  }
  if (type === 'important' || type === 'abstract' || type === 'summary' || type === 'tldr' || type === 'example') {
    return CALLOUT_ICONS.important;
  }
  if (type === 'warning' || type === 'attention' || type === 'question' || type === 'help' || type === 'faq') {
    return CALLOUT_ICONS.warning;
  }
  if (type === 'caution' || type === 'danger' || type === 'error' || type === 'failure' || type === 'fail' || type === 'missing' || type === 'bug') {
    return CALLOUT_ICONS.caution;
  }
  return CALLOUT_ICONS.note;
}

function parseYAMLKeyValues(lines: string[]): Array<[string, string]> {
  const entries: Array<[string, string]> = [];
  let currentKey: string | null = null;
  let currentValues: string[] = [];

  const flush = () => {
    if (currentKey !== null) {
      entries.push([currentKey, currentValues.join(', ').trim()]);
      currentKey = null;
      currentValues = [];
    }
  };

  for (const rawLine of lines) {
    const trimmed = rawLine.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;

    const listMatch = rawLine.match(/^\s+-\s+(.*)$/);
    if (listMatch && currentKey !== null) {
      currentValues.push(listMatch[1].replace(/^['"]|['"]$/g, ''));
      continue;
    }

    const kvMatch = rawLine.match(/^([A-Za-z0-9_.-]+)\s*:\s*(.*)$/);
    if (kvMatch) {
      flush();
      currentKey = kvMatch[1];
      const val = kvMatch[2].trim();
      if (val) {
        currentValues.push(val.replace(/^['"]|['"]$/g, ''));
      }
      continue;
    }

    if (currentKey !== null && /^\s+/.test(rawLine)) {
      currentValues.push(trimmed);
    }
  }
  flush();
  return entries;
}

function extractFrontmatter(content: string, kind: DocumentKind): FrontmatterData | null {
  const normalized = content.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  const lines = normalized.split('\n');
  if (lines.length === 0) return null;

  // 1. YAML frontmatter (`--- ... ---`)
  if (/^---\s*$/.test(lines[0])) {
    for (let i = 1; i < lines.length; i++) {
      if (/^(?:---|\.\.\.)\s*$/.test(lines[i])) {
        const yamlLines = lines.slice(1, i);
        const bodyLines = lines.slice(i + 1);
        return {
          format: 'YAML',
          entries: parseYAMLKeyValues(yamlLines),
          body: bodyLines.join('\n'),
          lineOffset: i + 1,
        };
      }
    }
  }

  // 2. MultiMarkdown metadata (`Key: Value` header lines before first blank line)
  const mmdHeaderPattern = /^([A-Za-z][A-Za-z0-9 _-]{0,40}):\s+(.*)$/;
  const entries: Array<[string, string]> = [];
  let idx = 0;

  while (idx < lines.length) {
    const line = lines[idx];
    if (line.trim() === '') break;

    const match = line.match(mmdHeaderPattern);
    if (match && !/^https?$/i.test(match[1])) {
      entries.push([match[1].trim(), match[2].trim()]);
      idx += 1;
      continue;
    }
    if (entries.length > 0 && /^\s+\S/.test(line)) {
      const last = entries[entries.length - 1];
      last[1] = `${last[1]} ${line.trim()}`.trim();
      idx += 1;
      continue;
    }
    return null;
  }

  const minEntries = kind === 'multiMarkdown' ? 1 : 2;
  if (entries.length >= minEntries && (idx < lines.length || kind === 'multiMarkdown')) {
    const consumed = idx < lines.length && lines[idx].trim() === '' ? idx + 1 : idx;
    return {
      format: 'MultiMarkdown',
      entries,
      body: lines.slice(consumed).join('\n'),
      lineOffset: consumed,
    };
  }

  return null;
}

function buildFrontmatterHTML(fm: FrontmatterData): string {
  const rows = fm.entries
    .map(
      ([k, v]) =>
        `<div class="markyd-frontmatter-key">${escapeHTML(k)}</div>` +
        `<div class="markyd-frontmatter-val">${escapeHTML(v)}</div>`
    )
    .join('');

  return [
    '<details class="markyd-frontmatter" data-source-line="1">',
    '  <summary>',
    '    <span class="markyd-frontmatter-title">',
    '      <span class="markyd-frontmatter-chevron" aria-hidden="true">▸</span>',
    '      <span>Document Metadata</span>',
    '    </span>',
    `    <span class="markyd-frontmatter-badge">${fm.format} · ${fm.entries.length}</span>`,
    '  </summary>',
    `  <div class="markyd-frontmatter-grid">${rows}</div>`,
    '</details>',
  ].join('');
}

function slugifyHeading(raw: string, counts: Map<string, number>): string {
  let slug = raw
    .toLowerCase()
    .trim()
    .replace(/[^\p{L}\p{N}\s-]/gu, '')
    .replace(/\s+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '');

  if (!slug) slug = 'section';

  const seen = counts.get(slug) ?? 0;
  counts.set(slug, seen + 1);
  return seen === 0 ? slug : `${slug}-${seen}`;
}

function mathInlineRule(state: StateInline, silent: boolean): boolean {
  const start = state.pos;
  if (state.src.charCodeAt(start) !== 0x24 /* $ */) return false;
  if (start > 0 && state.src.charCodeAt(start - 1) === 0x5c /* \ */) return false;

  const isDouble = state.src.charCodeAt(start + 1) === 0x24;
  const delimLen = isDouble ? 2 : 1;
  const openNext = state.src.charCodeAt(start + delimLen);
  if (!isDouble && (openNext === 0x20 || openNext === 0x09 || Number.isNaN(openNext))) {
    return false;
  }

  let pos = start + delimLen;
  let found = -1;
  while (pos < state.posMax) {
    if (state.src.charCodeAt(pos) === 0x24) {
      if (state.src.charCodeAt(pos - 1) !== 0x5c) {
        if (isDouble) {
          if (state.src.charCodeAt(pos + 1) === 0x24) {
            found = pos;
            break;
          }
        } else {
          const prevChar = state.src.charCodeAt(pos - 1);
          const nextChar = state.src.charCodeAt(pos + 1);
          const nextIsDigit = nextChar >= 0x30 && nextChar <= 0x39;
          if (prevChar !== 0x20 && prevChar !== 0x09 && !nextIsDigit) {
            found = pos;
            break;
          }
        }
      }
    }
    pos += 1;
  }

  if (found === -1 || found === start + delimLen) return false;

  const content = state.src.slice(start + delimLen, found).trim();
  if (!content) return false;

  if (!silent) {
    const token = state.push('math_inline', 'math', 0);
    token.markup = isDouble ? '$$' : '$';
    token.content = content;
  }

  state.pos = found + delimLen;
  return true;
}

function mathBlockRule(
  state: StateBlock,
  startLine: number,
  endLine: number,
  silent: boolean
): boolean {
  let pos = state.bMarks[startLine] + state.tShift[startLine];
  let max = state.eMarks[startLine];
  if (pos + 2 > max) return false;
  if (state.src.slice(pos, pos + 2) !== '$$') return false;

  pos += 2;
  let firstLine = state.src.slice(pos, max);

  if (silent) return true;

  // Single-line $$ ... $$ block
  const singleCloseIdx = firstLine.indexOf('$$');
  if (singleCloseIdx !== -1) {
    const content = firstLine.slice(0, singleCloseIdx).trim();
    const token = state.push('math_block', 'math', 0);
    token.block = true;
    token.content = content;
    token.map = [startLine, startLine + 1];
    token.markup = '$$';
    state.line = startLine + 1;
    return true;
  }

  let nextLine = startLine;
  let foundClose = false;
  let lastLine = '';

  while (nextLine + 1 < endLine) {
    nextLine += 1;
    const lineStart = state.bMarks[nextLine] + state.tShift[nextLine];
    const lineMax = state.eMarks[nextLine];
    if (lineStart < lineMax && state.sCount[nextLine] < state.blkIndent) break;

    const lineText = state.src.slice(lineStart, lineMax);
    const closeIdx = lineText.indexOf('$$');
    if (closeIdx !== -1) {
      lastLine = lineText.slice(0, closeIdx);
      foundClose = true;
      break;
    }
  }

  if (!foundClose) return false;

  const middle = state.getLines(startLine + 1, nextLine, state.tShift[startLine], false);
  const combined = [firstLine, middle, lastLine].filter((s) => s.length > 0).join('\n').trim();

  const token = state.push('math_block', 'math', 0);
  token.block = true;
  token.content = combined;
  token.map = [startLine, nextLine + 1];
  token.markup = '$$';

  state.line = nextLine + 1;
  return true;
}

function wikilinkInlineRule(state: StateInline, silent: boolean): boolean {
  const start = state.pos;
  if (
    state.src.charCodeAt(start) !== 0x5b ||
    state.src.charCodeAt(start + 1) !== 0x5b
  ) {
    return false;
  }
  if (start > 0 && state.src.charCodeAt(start - 1) === 0x21 /* ! */) {
    return false;
  }

  const closeIdx = state.src.indexOf(']]', start + 2);
  if (closeIdx === -1) return false;

  const rawInner = state.src.slice(start + 2, closeIdx).trim();
  if (!rawInner || rawInner.includes('\n')) return false;

  const pipeIdx = rawInner.indexOf('|');
  const target = (pipeIdx === -1 ? rawInner : rawInner.slice(0, pipeIdx)).trim();
  const label = (pipeIdx === -1 ? rawInner : rawInner.slice(pipeIdx + 1)).trim();
  if (!target) return false;

  if (!silent) {
    const open = state.push('wikilink_open', 'a', 1);
    open.attrSet('class', 'markyd-wikilink');
    open.attrSet('href', `markyd-wikilink://${encodeURIComponent(target)}`);
    open.attrSet('data-wikilink', target);

    const text = state.push('text', '', 0);
    text.content = label || target;

    state.push('wikilink_close', 'a', -1);
  }

  state.pos = closeIdx + 2;
  return true;
}

function transformCallouts(state: StateCore): void {
  const tokens = state.tokens;
  for (let i = 0; i < tokens.length; i++) {
    if (tokens[i].type !== 'blockquote_open') continue;

    const openToken = tokens[i];
    const level = openToken.level;
    let closeIdx = -1;
    for (let j = i + 1; j < tokens.length; j++) {
      if (tokens[j].type === 'blockquote_close' && tokens[j].level === level) {
        closeIdx = j;
        break;
      }
    }
    if (closeIdx === -1) continue;

    // Inspect first paragraph inside blockquote
    const firstParaOpen = tokens[i + 1];
    const firstInline = tokens[i + 2];
    const firstParaClose = tokens[i + 3];
    if (
      !firstParaOpen ||
      !firstInline ||
      !firstParaClose ||
      firstParaOpen.type !== 'paragraph_open' ||
      firstInline.type !== 'inline'
    ) {
      continue;
    }

    const match = firstInline.content.match(
      /^\[!([A-Za-z0-9_-]+)\]([+-])?(?:[ \t]+([^\n]*))?(?:\n|$)/
    );
    if (!match) continue;

    const rawType = match[1].toLowerCase();
    const fold = match[2] ?? '';
    const customTitle = match[3]?.trim() ?? '';
    const title = customTitle || rawType.charAt(0).toUpperCase() + rawType.slice(1);
    const headerLength = match[0].length;

    // Strip the [!TYPE] header from the first inline token's content & children
    const remainingText = firstInline.content.slice(headerLength);
    firstInline.content = remainingText;

    if (firstInline.children && firstInline.children.length > 0) {
      let toConsume = headerLength;
      const newChildren: Token[] = [];
      for (const child of firstInline.children) {
        if (toConsume <= 0) {
          newChildren.push(child);
          continue;
        }
        if (child.type === 'softbreak' || child.type === 'hardbreak') {
          toConsume -= 1;
          continue;
        }
        if (child.content.length <= toConsume) {
          toConsume -= child.content.length;
          continue;
        }
        child.content = child.content.slice(toConsume);
        toConsume = 0;
        if (child.content.length > 0) {
          newChildren.push(child);
        }
      }
      firstInline.children = newChildren;
    }

    const emptyFirstPara = remainingText.trim().length === 0;
    const isFoldable = fold === '+' || fold === '-';
    const tag = isFoldable ? 'details' : 'div';
    const summaryTag = isFoldable ? 'summary' : 'div';

    openToken.type = 'callout_open';
    openToken.tag = tag;
    openToken.meta = {
      type: rawType,
      title,
      isFoldable,
      isOpen: fold === '+',
      summaryTag,
      sourceLine: openToken.attrGet('data-source-line'),
    };

    tokens[closeIdx].type = 'callout_close';
    tokens[closeIdx].tag = tag;

    if (emptyFirstPara) {
      tokens.splice(i + 1, 3);
    }
  }
}

function rewriteImageSource(
  rawSrc: string,
  docToken: string,
  allowRemoteImages: boolean
): { kind: 'ok'; src: string } | { kind: 'blocked-remote'; rawSrc: string } {
  const src = rawSrc.trim();
  if (!src) return { kind: 'ok', src: '' };

  if (
    src.startsWith('data:') ||
    src.startsWith('blob:') ||
    src.startsWith('markyd-app:') ||
    src.startsWith('markyd-local:')
  ) {
    return { kind: 'ok', src };
  }

  if (/^https?:\/\//i.test(src)) {
    if (!allowRemoteImages || src.toLowerCase().startsWith('http://')) {
      return { kind: 'blocked-remote', rawSrc: src };
    }
    return { kind: 'ok', src };
  }

  let localPath = src;
  if (localPath.startsWith('file://')) {
    try {
      localPath = decodeURIComponent(new URL(localPath).pathname);
    } catch {
      localPath = localPath.replace(/^file:\/\//, '');
    }
  }

  return {
    kind: 'ok',
    src: `markyd-local://doc/${encodeURIComponent(docToken)}/${encodeURI(localPath)}`,
  };
}

function createPlaceholderCard(badge: string, label: string): HTMLElement {
  const card = document.createElement('span');
  card.className = 'markyd-image-placeholder';

  const badgeEl = document.createElement('span');
  badgeEl.className = 'markyd-image-placeholder-badge';
  badgeEl.textContent = badge;

  const textEl = document.createElement('span');
  textEl.className = 'markyd-image-placeholder-text';
  textEl.textContent = label;

  card.append(badgeEl, textEl);
  return card;
}

function enhanceSanitizedDOM(
  fragment: DocumentFragment,
  docToken: string,
  allowRemoteImages: boolean
): void {
  // 1. Process images (rewriting raw HTML <img> tags, enforcing remote image block, attaching fallback)
  const images = Array.from(fragment.querySelectorAll('img'));
  for (const img of images) {
    const rawSrc = img.getAttribute('src') ?? '';
    const alt = img.getAttribute('alt') ?? '';
    const rewritten = rewriteImageSource(rawSrc, docToken, allowRemoteImages);

    if (rewritten.kind === 'blocked-remote') {
      let host = rewritten.rawSrc;
      try {
        host = new URL(rewritten.rawSrc).hostname || rewritten.rawSrc;
      } catch {
        // Keep rawSrc
      }
      const notice = createPlaceholderCard(
        'Remote Image Blocked',
        alt ? `${alt} (${host})` : host
      );
      notice.setAttribute('data-remote-blocked', 'true');
      notice.setAttribute('data-blocked-src', rewritten.rawSrc);
      img.replaceWith(notice);
      continue;
    }

    img.setAttribute('src', rewritten.src);
    img.setAttribute('loading', 'lazy');
    img.addEventListener('error', () => {
      const label = alt || rawSrc || 'Image failed to load';
      img.replaceWith(createPlaceholderCard('Missing Image', label));
    }, { once: true });
  }

  // 2. Wrap tables in responsive accessible scroll containers
  const tables = Array.from(fragment.querySelectorAll('table'));
  for (const table of tables) {
    if (table.parentElement?.classList.contains('table-wrapper')) continue;
    const wrapper = document.createElement('div');
    wrapper.className = 'table-wrapper';
    wrapper.setAttribute('tabindex', '0');
    wrapper.setAttribute('role', 'region');
    wrapper.setAttribute('aria-label', 'Table');

    const headers = Array.from(table.querySelectorAll('thead th')).map(
      (th) => th.textContent?.trim() ?? ''
    );
    if (headers.length >= 2 && headers.length <= 5) {
      wrapper.setAttribute('data-stackable', 'true');
      const rows = Array.from(table.querySelectorAll('tbody tr'));
      for (const row of rows) {
        const cells = Array.from(row.children);
        cells.forEach((cell, idx) => {
          if (cell.tagName === 'TD' && headers[idx]) {
            cell.setAttribute('data-label', headers[idx]);
          }
        });
      }
    }

    table.replaceWith(wrapper);
    wrapper.appendChild(table);
  }

  // 3. Harden external links
  const links = Array.from(fragment.querySelectorAll('a[href]'));
  for (const link of links) {
    const href = link.getAttribute('href') ?? '';
    if (/^https?:\/\//i.test(href)) {
      link.setAttribute('rel', 'noopener noreferrer');
    }
  }
}

export function renderMarkdownToFragment(options: MarkdownRenderOptions): MarkdownRenderResult {
  const frontmatter = extractFrontmatter(options.content, options.kind);
  const bodySource = frontmatter ? frontmatter.body : options.content.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');
  const lineOffset = frontmatter ? frontmatter.lineOffset : 0;

  const md = new MarkdownIt({
    html: true,
    linkify: true,
    typographer: true,
    breaks: false,
  });

  md.use(footnotePlugin);
  md.use(deflistPlugin);
  md.use(abbrPlugin);
  md.use(subPlugin);
  md.use(supPlugin);
  md.use(taskListsPlugin, { enabled: false, label: false });

  if (options.enableMath) {
    md.inline.ruler.before('escape', 'math_inline', mathInlineRule);
    md.block.ruler.before('fence', 'math_block', mathBlockRule, {
      alt: ['paragraph', 'reference', 'blockquote', 'list'],
    });
  }

  md.inline.ruler.before('link', 'wikilink', wikilinkInlineRule);

  // Add data-source-line on top-level blocks
  md.core.ruler.push('markyd_source_lines', (state: StateCore) => {
    for (const token of state.tokens) {
      if (token.level === 0 && token.map && token.nesting >= 0) {
        token.attrSet('data-source-line', String(token.map[0] + 1 + lineOffset));
      }
    }
  });

  if (options.enableCallouts) {
    md.core.ruler.push('markyd_callouts', transformCallouts);
  }

  // Heading IDs & TOC extraction
  const tocItems: TOCItem[] = [];
  const slugCounts = new Map<string, number>();

  md.core.ruler.push('markyd_headings', (state: StateCore) => {
    const tokens = state.tokens;
    for (let i = 0; i < tokens.length; i++) {
      const open = tokens[i];
      if (open.type !== 'heading_open') continue;

      const level = Number(open.tag.slice(1)) || 1;
      const inlineToken = tokens[i + 1];
      const title =
        inlineToken?.children
          ?.filter((t) => t.type === 'text' || t.type === 'code_inline')
          .map((t) => t.content)
          .join('')
          .trim() ||
        inlineToken?.content?.trim() ||
        'Section';

      const id = slugifyHeading(title, slugCounts);
      open.attrSet('id', id);

      const sourceLineAttr = open.attrGet('data-source-line');
      const sourceLine = sourceLineAttr
        ? Number(sourceLineAttr)
        : (open.map ? open.map[0] + 1 + lineOffset : 1);

      tocItems.push({ id, level, title, sourceLine });
    }
  });

  // Render rules
  md.renderer.rules.math_inline = (tokens: Token[], idx: number) => {
    try {
      return katex.renderToString(tokens[idx].content, {
        displayMode: false,
        throwOnError: false,
        strict: false,
      });
    } catch {
      return `<code>${escapeHTML(tokens[idx].content)}</code>`;
    }
  };

  md.renderer.rules.math_block = (tokens: Token[], idx: number) => {
    const token = tokens[idx];
    const lineAttr = token.attrGet('data-source-line');
    const sourceAttr = lineAttr ? ` data-source-line="${lineAttr}"` : '';
    try {
      const rendered = katex.renderToString(token.content, {
        displayMode: true,
        throwOnError: false,
        strict: false,
      });
      return `<div class="markyd-math-block"${sourceAttr}>${rendered}</div>\n`;
    } catch {
      return `<pre class="markyd-math-block"${sourceAttr}><code>${escapeHTML(token.content)}</code></pre>\n`;
    }
  };

  md.renderer.rules.callout_open = (tokens: Token[], idx: number) => {
    const meta = tokens[idx].meta as {
      type: string;
      title: string;
      isFoldable: boolean;
      isOpen: boolean;
      summaryTag: string;
      sourceLine: string | null;
    };
    const tag = meta.isFoldable ? 'details' : 'div';
    const openAttr = meta.isFoldable && meta.isOpen ? ' open' : '';
    const lineAttr = meta.sourceLine ? ` data-source-line="${meta.sourceLine}"` : '';
    return (
      `<${tag} class="markyd-callout" data-callout="${escapeHTML(meta.type)}"${openAttr}${lineAttr}>` +
      `<${meta.summaryTag} class="markyd-callout-header">` +
      `${calloutIconFor(meta.type)}` +
      `<span>${escapeHTML(meta.title)}</span>` +
      `</${meta.summaryTag}>` +
      `<div class="markyd-callout-body">`
    );
  };

  md.renderer.rules.callout_close = (tokens: Token[], idx: number) => {
    const tag = tokens[idx].tag || 'div';
    return `</div></${tag}>\n`;
  };

  // Parse tokens first so we know total code block count (>50 => lazy IntersectionObserver)
  const env: Record<string, unknown> = {};
  const tokens = md.parse(bodySource, env);
  const nonMermaidCodeCount = tokens.filter((t) => {
    if (t.type === 'code_block') return true;
    if (t.type === 'fence') {
      return normalizeLanguageHint(t.info) !== 'mermaid';
    }
    return false;
  }).length;
  const deferHighlight = nonMermaidCodeCount > LAZY_HIGHLIGHT_THRESHOLD;

  const renderCodeToken = (token: Token) => {
    const normalized = normalizeLanguageHint(token.info);
    const sourceLineAttr = token.attrGet('data-source-line');
    const sourceLine = sourceLineAttr
      ? Number(sourceLineAttr)
      : (token.map ? token.map[0] + 1 + lineOffset : null);

    if (normalized === 'mermaid') {
      const lineAttr = sourceLine !== null ? ` data-source-line="${sourceLine}"` : '';
      return `<div class="markyd-mermaid-placeholder"${lineAttr} data-mermaid-source="${encodeURIComponent(
        token.content
      )}"></div>\n`;
    }

    if (normalized === 'csv' || normalized === 'tsv') {
      const lineAttr = sourceLine !== null ? ` data-source-line="${sourceLine}"` : '';
      return `<div class="markyd-tabular-placeholder"${lineAttr} data-tabular-format="${normalized}" data-tabular-source="${encodeURIComponent(
        token.content
      )}"></div>\n`;
    }

    return `${renderCodeCardHTML(token.content, token.info, sourceLine, deferHighlight)}\n`;
  };

  md.renderer.rules.fence = (tks: Token[], idx: number) => renderCodeToken(tks[idx]);
  md.renderer.rules.code_block = (tks: Token[], idx: number) => renderCodeToken(tks[idx]);

  const bodyHTML = md.renderer.render(tokens, md.options, env);
  const frontmatterHTML =
    frontmatter && options.enableFrontmatterCard ? buildFrontmatterHTML(frontmatter) : '';

  const combinedHTML = `${frontmatterHTML}\n${bodyHTML}`;

  const sanitizedFragment = DOMPurify.sanitize(combinedHTML, {
    RETURN_DOM_FRAGMENT: true,
    ALLOWED_URI_REGEXP:
      /^(?:(?:(?:f|ht)tps?|mailto|tel|callto|sms|cid|xmpp|markyd-local|markyd-app|markyd-wikilink):|[^a-z]|[a-z+.\-]+(?:[^a-z+.\-:]|$))/i,
    ADD_TAGS: [
      'math',
      'semantics',
      'mrow',
      'mi',
      'mo',
      'mn',
      'msup',
      'msub',
      'msubsup',
      'mfrac',
      'msqrt',
      'mroot',
      'mtable',
      'mtr',
      'mtd',
      'mtext',
      'mspace',
      'annotation',
      'annotation-xml',
      'svg',
      'path',
      'g',
      'rect',
      'circle',
      'line',
      'use',
      'defs',
      'details',
      'summary',
      'input',
    ],
    ADD_ATTR: [
      'data-source-line',
      'data-lang',
      'data-auto',
      'data-callout',
      'data-wikilink',
      'data-mermaid-source',
      'data-tabular-format',
      'data-tabular-source',
      'data-hljs-pending',
      'data-label',
      'data-stackable',
      'tabindex',
      'role',
      'aria-label',
      'aria-hidden',
      'open',
      'disabled',
      'checked',
      'type',
      'viewBox',
      'xmlns',
      'd',
      'fill',
      'stroke',
      'stroke-width',
      'stroke-linecap',
      'stroke-linejoin',
      'preserveAspectRatio',
    ],
    FORBID_TAGS: ['script', 'style', 'iframe', 'object', 'embed', 'form'],
    FORBID_ATTR: ['onerror', 'onload', 'onclick', 'onmouseover', 'onfocus', 'onblur'],
  }) as unknown as DocumentFragment;

  enhanceSanitizedDOM(sanitizedFragment, options.docToken, options.allowRemoteImages);

  return {
    fragment: sanitizedFragment,
    tocItems,
  };
}
