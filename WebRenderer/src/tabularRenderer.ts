export type DelimiterKind = ',' | '\t';

export interface ParsedTabularData {
  headers: string[];
  rows: string[][];
  delimiter: DelimiterKind;
}

export function detectDelimiter(text: string): DelimiterKind {
  const firstLine = text.split(/\r?\n/, 1)[0] ?? '';
  const tabCount = (firstLine.match(/\t/g) ?? []).length;
  const commaCount = (firstLine.match(/,/g) ?? []).length;
  return tabCount > commaCount ? '\t' : ',';
}

export function parseDelimitedText(
  text: string,
  explicitDelimiter?: DelimiterKind
): ParsedTabularData {
  const delimiter = explicitDelimiter ?? detectDelimiter(text);
  const normalized = text.replace(/^\uFEFF/, '').replace(/\r\n?/g, '\n');

  const allRows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let inQuotes = false;

  for (let i = 0; i < normalized.length; i++) {
    const ch = normalized[i];
    if (inQuotes) {
      if (ch === '"') {
        if (normalized[i + 1] === '"') {
          field += '"';
          i += 1;
        } else {
          inQuotes = false;
        }
      } else {
        field += ch;
      }
    } else {
      if (ch === '"' && field.length === 0) {
        inQuotes = true;
      } else if (ch === delimiter) {
        row.push(field);
        field = '';
      } else if (ch === '\n') {
        row.push(field);
        if (!(row.length === 1 && row[0] === '')) {
          allRows.push(row);
        }
        row = [];
        field = '';
      } else {
        field += ch;
      }
    }
  }

  if (field.length > 0 || row.length > 0) {
    row.push(field);
    allRows.push(row);
  }

  if (allRows.length === 0) {
    return { headers: [], rows: [], delimiter };
  }

  const maxCols = allRows.reduce((acc, r) => Math.max(acc, r.length), 0);
  const pad = (r: string[]): string[] => {
    if (r.length >= maxCols) return r;
    return [...r, ...Array(maxCols - r.length).fill('')];
  };

  const headers = pad(allRows[0]);
  const rows = allRows.slice(1).map(pad);
  return { headers, rows, delimiter };
}

function toMarkdownTable(headers: string[], rows: string[][]): string {
  const esc = (cell: string) => cell.replace(/\|/g, '\\|').replace(/\r?\n/g, ' ');
  const headerLine = `| ${headers.map(esc).join(' | ')} |`;
  const sepLine = `| ${headers.map(() => '---').join(' | ')} |`;
  const bodyLines = rows.map((r) => `| ${r.map(esc).join(' | ')} |`);
  return [headerLine, sepLine, ...bodyLines].join('\n');
}

function compareCells(a: string, b: string): number {
  const trimA = a.trim();
  const trimB = b.trim();
  if (trimA === '' && trimB === '') return 0;
  if (trimA === '') return 1;
  if (trimB === '') return -1;

  const numA = Number(trimA.replace(/,/g, ''));
  const numB = Number(trimB.replace(/,/g, ''));
  if (Number.isFinite(numA) && Number.isFinite(numB)) {
    return numA - numB;
  }
  return trimA.localeCompare(trimB, undefined, { numeric: true, sensitivity: 'base' });
}

export function renderTabularCardElement(
  text: string,
  explicitDelimiter?: DelimiterKind,
  labelOverride?: string
): HTMLElement {
  const parsed = parseDelimitedText(text, explicitDelimiter);
  const card = document.createElement('section');
  card.className = 'markyd-tabular-card';

  const headerBar = document.createElement('div');
  headerBar.className = 'markyd-tabular-header';

  const badge = document.createElement('span');
  badge.className = 'markyd-tabular-badge';
  const kindLabel = labelOverride || (parsed.delimiter === '\t' ? 'TSV' : 'CSV');
  badge.textContent = `${kindLabel} · ${parsed.rows.length} rows × ${parsed.headers.length} cols`;

  const copyBtn = document.createElement('button');
  copyBtn.type = 'button';
  copyBtn.className = 'markyd-copy-btn';
  copyBtn.textContent = 'Copy Markdown';
  copyBtn.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(toMarkdownTable(parsed.headers, parsed.rows));
      copyBtn.textContent = 'Copied';
      copyBtn.classList.add('is-copied');
      window.setTimeout(() => {
        copyBtn.textContent = 'Copy Markdown';
        copyBtn.classList.remove('is-copied');
      }, 1500);
    } catch {
      // Ignore clipboard failure
    }
  });

  headerBar.append(badge, copyBtn);
  card.appendChild(headerBar);

  if (parsed.headers.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'markyd-tabular-empty';
    empty.textContent = 'Empty table';
    card.appendChild(empty);
    return card;
  }

  const wrapper = document.createElement('div');
  wrapper.className = 'table-wrapper markyd-tabular-wrapper';
  wrapper.setAttribute('tabindex', '0');
  wrapper.setAttribute('role', 'region');
  wrapper.setAttribute('aria-label', `${kindLabel} Table`);

  const table = document.createElement('table');
  const thead = document.createElement('thead');
  const headRow = document.createElement('tr');
  const tbody = document.createElement('tbody');

  let sortCol: number | null = null;
  let sortAsc = true;

  const renderRows = (rowsToRender: string[][]) => {
    const frag = document.createDocumentFragment();
    for (const row of rowsToRender) {
      const tr = document.createElement('tr');
      for (const cell of row) {
        const td = document.createElement('td');
        td.textContent = cell;
        tr.appendChild(td);
      }
      frag.appendChild(tr);
    }
    tbody.replaceChildren(frag);
  };

  const thButtons: HTMLButtonElement[] = [];

  parsed.headers.forEach((heading, colIdx) => {
    const th = document.createElement('th');
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'markyd-tabular-sort-btn';
    btn.textContent = heading || `Col ${colIdx + 1}`;
    btn.addEventListener('click', () => {
      if (sortCol === colIdx) {
        sortAsc = !sortAsc;
      } else {
        sortCol = colIdx;
        sortAsc = true;
      }

      thButtons.forEach((other, idx) => {
        other.dataset.sortDir = idx === colIdx ? (sortAsc ? 'asc' : 'desc') : '';
      });

      const sorted = [...parsed.rows].sort((a, b) => {
        const cmp = compareCells(a[colIdx] ?? '', b[colIdx] ?? '');
        return sortAsc ? cmp : -cmp;
      });
      renderRows(sorted);
    });
    thButtons.push(btn);
    th.appendChild(btn);
    headRow.appendChild(th);
  });

  thead.appendChild(headRow);
  renderRows(parsed.rows);
  table.append(thead, tbody);
  wrapper.appendChild(table);
  card.appendChild(wrapper);
  return card;
}

export function hydrateTabularBlocks(root: HTMLElement): void {
  const placeholders = Array.from(
    root.querySelectorAll<HTMLElement>('.markyd-tabular-placeholder')
  );
  for (const el of placeholders) {
    const format = el.getAttribute('data-tabular-format') ?? 'csv';
    const encoded = el.getAttribute('data-tabular-source') ?? '';
    let source = '';
    try {
      source = decodeURIComponent(encoded);
    } catch {
      source = encoded;
    }
    const delimiter: DelimiterKind = format === 'tsv' ? '\t' : ',';
    const card = renderTabularCardElement(source, delimiter, format.toUpperCase());
    const sourceLine = el.getAttribute('data-source-line');
    if (sourceLine) {
      card.setAttribute('data-source-line', sourceLine);
    }
    el.replaceWith(card);
  }
}
