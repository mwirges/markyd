import mermaid from 'mermaid';
import { escapeHTML } from './syntaxHighlighter';

export type ResolvedAppearance = 'light' | 'dark';

interface PanZoomState {
  scale: number;
  x: number;
  y: number;
}

interface MermaidInstance {
  container: HTMLElement;
  source: string;
  renderId: string;
  isStandalone: boolean;
  state: PanZoomState;
  svgMarkup: string;
  viewport: HTMLElement | null;
  canvas: HTMLElement | null;
  label: HTMLElement | null;
  cleanup: () => void;
}

interface MermaidThemeSpec {
  theme: 'base' | 'default' | 'dark';
  themeVariables: Record<string, string>;
}

const THEME_PALETTES: Record<string, { light: MermaidThemeSpec; dark: MermaidThemeSpec }> = {
  'liquid-glass': {
    light: {
      theme: 'default',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#e8f1ff',
        primaryTextColor: '#14171d',
        primaryBorderColor: '#007aff',
        lineColor: '#515b6d',
        secondaryColor: '#f3f6fc',
        tertiaryColor: '#eef2fa',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#1c2a42',
        primaryTextColor: '#f1f4f9',
        primaryBorderColor: '#0a84ff',
        lineColor: '#8fa2c0',
        secondaryColor: '#1e2430',
        tertiaryColor: '#161b24',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
  'frosted-paper': {
    light: {
      theme: 'base',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#faefe2',
        primaryTextColor: '#2a241d',
        primaryBorderColor: '#c05621',
        lineColor: '#675c4f',
        secondaryColor: '#f5eadc',
        tertiaryColor: '#fffcf7',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#362a20',
        primaryTextColor: '#f2ece2',
        primaryBorderColor: '#f0884d',
        lineColor: '#b5aa99',
        secondaryColor: '#2c2620',
        tertiaryColor: '#231e19',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
  'obsidian-frost': {
    light: {
      theme: 'base',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#eceeff',
        primaryTextColor: '#141726',
        primaryBorderColor: '#5b4ef0',
        lineColor: '#4e5573',
        secondaryColor: '#e6eaf7',
        tertiaryColor: '#f8f9ff',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#162038',
        primaryTextColor: '#edf1ff',
        primaryBorderColor: '#38bdf8',
        lineColor: '#9ca6cc',
        secondaryColor: '#131728',
        tertiaryColor: '#0c0f1a',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
  'nord-glass': {
    light: {
      theme: 'base',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#e5e9f0',
        primaryTextColor: '#2e3440',
        primaryBorderColor: '#5e81ac',
        lineColor: '#4c566a',
        secondaryColor: '#eceff4',
        tertiaryColor: '#d8dee9',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#3b4252',
        primaryTextColor: '#eceff4',
        primaryBorderColor: '#88c0d0',
        lineColor: '#b8c2d4',
        secondaryColor: '#2e3440',
        tertiaryColor: '#434c5e',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
  'solarized-mist': {
    light: {
      theme: 'base',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#eee8d5',
        primaryTextColor: '#243b42',
        primaryBorderColor: '#268bd2',
        lineColor: '#586e75',
        secondaryColor: '#fdf6e3',
        tertiaryColor: '#e6dfc8',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#073642',
        primaryTextColor: '#e6ebe6',
        primaryBorderColor: '#2aa198',
        lineColor: '#9cb0b3',
        secondaryColor: '#002b36',
        tertiaryColor: '#0b4452',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
  'tokyo-crystal': {
    light: {
      theme: 'base',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#e4e8f5',
        primaryTextColor: '#1f2438',
        primaryBorderColor: '#3d59a1',
        lineColor: '#4f587a',
        secondaryColor: '#eef1fb',
        tertiaryColor: '#dfe4f2',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
    dark: {
      theme: 'dark',
      themeVariables: {
        background: 'transparent',
        primaryColor: '#24283b',
        primaryTextColor: '#c0caf5',
        primaryBorderColor: '#7aa2f7',
        lineColor: '#9aa5ce',
        secondaryColor: '#1a1b26',
        tertiaryColor: '#292e42',
        fontFamily: '-apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif',
      },
    },
  },
};

let mermaidRenderCounter = 0;
let activeInstances: MermaidInstance[] = [];
let modalInitialized = false;
let modalState: PanZoomState = { scale: 1, x: 0, y: 0 };
let modalSvgMarkup = '';

function configureMermaid(themeId: string, appearance: ResolvedAppearance): void {
  const palette = THEME_PALETTES[themeId] ?? THEME_PALETTES['liquid-glass'];
  const spec = appearance === 'light' ? palette.light : palette.dark;

  mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    theme: spec.theme,
    themeVariables: spec.themeVariables,
    flowchart: { useMaxWidth: false, htmlLabels: true },
    sequence: { useMaxWidth: false },
  });
}

async function copySVG(svgMarkup: string, button: HTMLButtonElement): Promise<void> {
  if (!svgMarkup) return;
  try {
    await navigator.clipboard.writeText(svgMarkup);
  } catch {
    const textarea = document.createElement('textarea');
    textarea.value = svgMarkup;
    textarea.style.position = 'fixed';
    textarea.style.opacity = '0';
    document.body.appendChild(textarea);
    textarea.select();
    document.execCommand('copy');
    textarea.remove();
  }
  const previous = button.textContent;
  button.textContent = 'Copied';
  window.setTimeout(() => {
    button.textContent = previous;
  }, 1400);
}

function applyTransform(canvas: HTMLElement, label: HTMLElement | null, state: PanZoomState): void {
  canvas.style.transform = `translate3d(${state.x}px, ${state.y}px, 0) scale(${state.scale})`;
  if (label) {
    label.textContent = `${Math.round(state.scale * 100)}%`;
  }
}

function computeFitScale(viewport: HTMLElement, canvas: HTMLElement, maxFit = 1.35): number {
  const svg = canvas.querySelector('svg');
  if (!svg) return 1;

  const vw = Math.max(viewport.clientWidth - 48, 120);
  const vh = Math.max(viewport.clientHeight - 48, 120);

  let svgW = 0;
  let svgH = 0;
  const viewBox = svg.getAttribute('viewBox');
  if (viewBox) {
    const parts = viewBox.trim().split(/[\s,]+/).map(Number);
    if (parts.length === 4 && parts[2] > 0 && parts[3] > 0) {
      svgW = parts[2];
      svgH = parts[3];
    }
  }
  if (!svgW || !svgH) {
    const rect = svg.getBoundingClientRect();
    svgW = rect.width || vw;
    svgH = rect.height || vh;
  }

  const fit = Math.min(vw / svgW, vh / svgH, maxFit);
  return Math.max(0.2, Math.min(4, Number(fit.toFixed(3))));
}

function attachPanZoomInteractions(
  viewport: HTMLElement,
  canvas: HTMLElement,
  toolbar: HTMLElement,
  state: PanZoomState,
  getSvgMarkup: () => string,
  options: { wheelAlwaysZooms: boolean; onFullscreen?: () => void; onClose?: () => void }
): () => void {
  const label = toolbar.querySelector<HTMLElement>('.markyd-mermaid-zoom-label');
  let dragging = false;
  let startX = 0;
  let startY = 0;
  let originX = 0;
  let originY = 0;

  const setScale = (nextScale: number) => {
    state.scale = Math.max(0.15, Math.min(6, Number(nextScale.toFixed(3))));
    applyTransform(canvas, label, state);
  };

  const resetFit = () => {
    state.x = 0;
    state.y = 0;
    state.scale = computeFitScale(viewport, canvas, options.wheelAlwaysZooms ? 1.8 : 1.15);
    applyTransform(canvas, label, state);
  };

  const onPointerDown = (e: PointerEvent) => {
    if (e.button !== 0) return;
    dragging = true;
    startX = e.clientX;
    startY = e.clientY;
    originX = state.x;
    originY = state.y;
    viewport.setPointerCapture(e.pointerId);
  };

  const onPointerMove = (e: PointerEvent) => {
    if (!dragging) return;
    state.x = originX + (e.clientX - startX);
    state.y = originY + (e.clientY - startY);
    applyTransform(canvas, label, state);
  };

  const onPointerUp = (e: PointerEvent) => {
    if (!dragging) return;
    dragging = false;
    if (viewport.hasPointerCapture(e.pointerId)) {
      viewport.releasePointerCapture(e.pointerId);
    }
  };

  const onWheel = (e: WheelEvent) => {
    const shouldZoom = options.wheelAlwaysZooms || e.ctrlKey || e.metaKey;
    if (!shouldZoom) return;
    e.preventDefault();
    const factor = e.deltaY < 0 ? 1.09 : 0.92;
    setScale(state.scale * factor);
  };

  const onToolbarClick = (e: Event) => {
    const button = (e.target as HTMLElement | null)?.closest('button[data-action]') as HTMLButtonElement | null;
    if (!button) return;
    const action = button.getAttribute('data-action');
    if (action === 'zoom-in') setScale(state.scale * 1.2);
    else if (action === 'zoom-out') setScale(state.scale / 1.2);
    else if (action === 'fit') resetFit();
    else if (action === 'copy') void copySVG(getSvgMarkup(), button);
    else if (action === 'fullscreen') options.onFullscreen?.();
    else if (action === 'close') options.onClose?.();
  };

  viewport.addEventListener('pointerdown', onPointerDown);
  viewport.addEventListener('pointermove', onPointerMove);
  viewport.addEventListener('pointerup', onPointerUp);
  viewport.addEventListener('pointercancel', onPointerUp);
  viewport.addEventListener('wheel', onWheel, { passive: false });
  toolbar.addEventListener('click', onToolbarClick);

  return () => {
    viewport.removeEventListener('pointerdown', onPointerDown);
    viewport.removeEventListener('pointermove', onPointerMove);
    viewport.removeEventListener('pointerup', onPointerUp);
    viewport.removeEventListener('pointercancel', onPointerUp);
    viewport.removeEventListener('wheel', onWheel);
    toolbar.removeEventListener('click', onToolbarClick);
  };
}

function ensureModalInitialized(): void {
  if (modalInitialized) return;
  modalInitialized = true;

  const dialog = document.getElementById('markyd-mermaid-modal') as HTMLDialogElement | null;
  if (!dialog) return;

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

  const viewport = dialog.querySelector<HTMLElement>('.markyd-mermaid-modal-viewport');
  const canvas = dialog.querySelector<HTMLElement>('.markyd-mermaid-canvas');
  const toolbar = dialog.querySelector<HTMLElement>('.markyd-mermaid-modal-toolbar');
  if (!viewport || !canvas || !toolbar) return;

  attachPanZoomInteractions(
    viewport,
    canvas,
    toolbar,
    modalState,
    () => modalSvgMarkup,
    {
      wheelAlwaysZooms: true,
      onClose: () => dialog.close(),
    }
  );
}

function openMermaidFullscreen(svgMarkup: string): void {
  ensureModalInitialized();
  const dialog = document.getElementById('markyd-mermaid-modal') as HTMLDialogElement | null;
  const viewport = dialog?.querySelector<HTMLElement>('.markyd-mermaid-modal-viewport');
  const canvas = dialog?.querySelector<HTMLElement>('.markyd-mermaid-canvas');
  const label = dialog?.querySelector<HTMLElement>('.markyd-mermaid-zoom-label') ?? null;
  if (!dialog || !viewport || !canvas) return;

  modalSvgMarkup = svgMarkup;
  canvas.innerHTML = svgMarkup;
  dialog.showModal();

  requestAnimationFrame(() => {
    modalState.x = 0;
    modalState.y = 0;
    modalState.scale = computeFitScale(viewport, canvas, 2.0);
    applyTransform(canvas, label, modalState);
  });
}

function buildStageHTML(isStandalone: boolean): string {
  const fullscreenButton = isStandalone
    ? ''
    : '<button type="button" data-action="fullscreen" title="Fullscreen" aria-label="Fullscreen">⤢</button>';

  return [
    '<div class="markyd-mermaid-viewport">',
    '  <div class="markyd-mermaid-canvas"></div>',
    '</div>',
    '<div class="markyd-mermaid-toolbar">',
    '  <button type="button" data-action="zoom-out" title="Zoom Out" aria-label="Zoom Out">−</button>',
    '  <span class="markyd-mermaid-zoom-label">100%</span>',
    '  <button type="button" data-action="zoom-in" title="Zoom In" aria-label="Zoom In">+</button>',
    '  <button type="button" data-action="fit" title="Fit / Reset" aria-label="Fit or Reset">Fit</button>',
    '  <button type="button" data-action="copy" title="Copy SVG" aria-label="Copy SVG">Copy SVG</button>',
    fullscreenButton,
    '</div>',
  ].join('');
}

async function renderIntoInstance(instance: MermaidInstance, resetZoom: boolean): Promise<void> {
  const { container, source, isStandalone, state } = instance;
  instance.cleanup();

  try {
    mermaidRenderCounter += 1;
    const renderId = `markyd-mermaid-svg-${mermaidRenderCounter}`;
    instance.renderId = renderId;

    const { svg } = await mermaid.render(renderId, source);
    instance.svgMarkup = svg;

    container.className = isStandalone ? 'markyd-mermaid-stage' : 'markyd-mermaid-card';
    container.innerHTML = buildStageHTML(isStandalone);

    const viewport = container.querySelector<HTMLElement>('.markyd-mermaid-viewport')!;
    const canvas = container.querySelector<HTMLElement>('.markyd-mermaid-canvas')!;
    const toolbar = container.querySelector<HTMLElement>('.markyd-mermaid-toolbar')!;
    const label = toolbar.querySelector<HTMLElement>('.markyd-mermaid-zoom-label');

    instance.viewport = viewport;
    instance.canvas = canvas;
    instance.label = label;

    canvas.innerHTML = svg;

    instance.cleanup = attachPanZoomInteractions(
      viewport,
      canvas,
      toolbar,
      state,
      () => instance.svgMarkup,
      {
        wheelAlwaysZooms: isStandalone,
        onFullscreen: isStandalone ? undefined : () => openMermaidFullscreen(instance.svgMarkup),
      }
    );

    if (resetZoom) {
      requestAnimationFrame(() => {
        state.x = 0;
        state.y = 0;
        state.scale = computeFitScale(viewport, canvas, isStandalone ? 1.8 : 1.15);
        applyTransform(canvas, label, state);
      });
    } else {
      applyTransform(canvas, label, state);
    }
  } catch (err) {
    // Clean up any stray error node Mermaid may have appended to body
    document.getElementById(`d${instance.renderId}`)?.remove();
    instance.svgMarkup = '';
    instance.viewport = null;
    instance.canvas = null;
    instance.label = null;
    const message = err instanceof Error ? err.message : String(err);
    container.className = isStandalone ? 'markyd-mermaid-stage' : 'markyd-mermaid-card-error';
    container.innerHTML = [
      '<div class="markyd-mermaid-error">',
      '  <div class="markyd-mermaid-error-title">Mermaid Syntax Error</div>',
      `  <div class="markyd-mermaid-error-message">${escapeHTML(message)}</div>`,
      `  <pre><code>${escapeHTML(source)}</code></pre>`,
      '</div>',
    ].join('');
  }
}

export function clearMermaidInstances(): void {
  for (const instance of activeInstances) {
    instance.cleanup();
  }
  activeInstances = [];
}

export async function renderStandaloneMermaid(
  root: HTMLElement,
  source: string,
  themeId: string,
  appearance: ResolvedAppearance
): Promise<void> {
  clearMermaidInstances();
  configureMermaid(themeId, appearance);

  const stage = document.createElement('div');
  stage.className = 'markyd-mermaid-stage';
  root.replaceChildren(stage);

  const instance: MermaidInstance = {
    container: stage,
    source,
    renderId: '',
    isStandalone: true,
    state: { scale: 1, x: 0, y: 0 },
    svgMarkup: '',
    viewport: null,
    canvas: null,
    label: null,
    cleanup: () => {},
  };
  activeInstances.push(instance);
  await renderIntoInstance(instance, true);
}

export async function hydrateMermaidBlocks(
  root: HTMLElement,
  themeId: string,
  appearance: ResolvedAppearance
): Promise<void> {
  clearMermaidInstances();
  const placeholders = Array.from(
    root.querySelectorAll<HTMLElement>('.markyd-mermaid-placeholder[data-mermaid-source]')
  );
  if (placeholders.length === 0) return;

  configureMermaid(themeId, appearance);

  for (const el of placeholders) {
    const encoded = el.getAttribute('data-mermaid-source') ?? '';
    let source = '';
    try {
      source = decodeURIComponent(encoded);
    } catch {
      source = encoded;
    }
    const instance: MermaidInstance = {
      container: el,
      source,
      renderId: '',
      isStandalone: false,
      state: { scale: 1, x: 0, y: 0 },
      svgMarkup: '',
      viewport: null,
      canvas: null,
      label: null,
      cleanup: () => {},
    };
    activeInstances.push(instance);
    await renderIntoInstance(instance, true);
  }
}

function getStandaloneInstance(): MermaidInstance | undefined {
  return activeInstances.find((inst) => inst.isStandalone && inst.canvas && inst.viewport);
}

export function panActiveStage(dx: number, dy: number): boolean {
  const instance = getStandaloneInstance();
  if (!instance || !instance.canvas) return false;
  instance.state.x += dx;
  instance.state.y += dy;
  applyTransform(instance.canvas, instance.label, instance.state);
  return true;
}

export function zoomActiveStage(factor: number): boolean {
  const instance = getStandaloneInstance();
  if (!instance || !instance.canvas) return false;
  instance.state.scale = Math.max(
    0.15,
    Math.min(6, Number((instance.state.scale * factor).toFixed(3)))
  );
  applyTransform(instance.canvas, instance.label, instance.state);
  return true;
}

export function resetActiveStage(): boolean {
  const instance = getStandaloneInstance();
  if (!instance || !instance.canvas || !instance.viewport) return false;
  instance.state.x = 0;
  instance.state.y = 0;
  instance.state.scale = computeFitScale(instance.viewport, instance.canvas, 1.8);
  applyTransform(instance.canvas, instance.label, instance.state);
  return true;
}

export async function syncMermaidTheme(
  themeId: string,
  appearance: ResolvedAppearance
): Promise<void> {
  if (activeInstances.length === 0) return;
  configureMermaid(themeId, appearance);
  for (const instance of activeInstances) {
    await renderIntoInstance(instance, false);
  }
}

export function extractMermaidSVGs(): string[] {
  return activeInstances.map((item) => item.svgMarkup).filter(Boolean);
}
