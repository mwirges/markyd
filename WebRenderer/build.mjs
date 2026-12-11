import { build, transform } from 'esbuild';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const srcDir = path.join(__dirname, 'src');
const outDir = path.resolve(__dirname, '../Resources/WebBundle');
const fontsOutDir = path.join(outDir, 'fonts');
const katexFontsDir = path.join(__dirname, 'node_modules/katex/dist/fonts');
const katexCssPath = path.join(__dirname, 'node_modules/katex/dist/katex.min.css');

async function ensureCleanOutput() {
  await fs.rm(outDir, { recursive: true, force: true });
  await fs.mkdir(fontsOutDir, { recursive: true });
}

async function bundleJavaScript() {
  await build({
    entryPoints: [path.join(srcDir, 'main.ts')],
    outfile: path.join(outDir, 'markyd.js'),
    bundle: true,
    format: 'iife',
    platform: 'browser',
    target: ['safari18', 'es2022'],
    minify: true,
    legalComments: 'none',
    sourcemap: false,
    define: {
      'process.env.NODE_ENV': '"production"',
    },
  });
}

async function bundleStyles() {
  const rawKatexCss = await fs.readFile(katexCssPath, 'utf8');
  // Keep only .woff2 font sources and point them explicitly to markyd-app://bundle/fonts/
  const offlineKatexCss = rawKatexCss
    .replace(
      /,url\(fonts\/[^)]+\.(?:woff|ttf)\) format\("[^"]+"\)/g,
      ''
    )
    .replace(/url\(fonts\//g, 'url(markyd-app://bundle/fonts/');

  const themesCss = await fs.readFile(path.join(srcDir, 'themes.css'), 'utf8');
  const combined = `${offlineKatexCss}\n${themesCss}`;

  const result = await transform(combined, {
    loader: 'css',
    minify: true,
    legalComments: 'none',
  });

  await fs.writeFile(path.join(outDir, 'markyd.css'), result.code, 'utf8');
}

async function copyAssets() {
  const indexHtml = await fs.readFile(path.join(srcDir, 'index.html'), 'utf8');
  await fs.writeFile(path.join(outDir, 'index.html'), indexHtml, 'utf8');

  const fontFiles = await fs.readdir(katexFontsDir);
  const woff2Files = fontFiles.filter((file) => file.endsWith('.woff2'));
  await Promise.all(
    woff2Files.map((file) =>
      fs.copyFile(path.join(katexFontsDir, file), path.join(fontsOutDir, file))
    )
  );
  return woff2Files.length;
}

async function verifyOfflineBundle() {
  const indexHtml = await fs.readFile(path.join(outDir, 'index.html'), 'utf8');
  const css = await fs.readFile(path.join(outDir, 'markyd.css'), 'utf8');
  const js = await fs.readFile(path.join(outDir, 'markyd.js'), 'utf8');

  const forbiddenPatterns = [
    /<script[^>]+src=["']https?:/i,
    /<link[^>]+href=["']https?:/i,
    /@import\s+(?:url\()?["']?https?:/i,
    /url\(["']?https?:/i,
    /cdn\.jsdelivr\.net/i,
    /cdnjs\.cloudflare\.com/i,
    /unpkg\.com/i,
    /fonts\.googleapis\.com/i,
    /fonts\.gstatic\.com/i,
  ];

  for (const [name, content] of [
    ['index.html', indexHtml],
    ['markyd.css', css],
    ['markyd.js', js],
  ]) {
    for (const pattern of forbiddenPatterns) {
      if (pattern.test(content)) {
        throw new Error(`Offline bundle check failed in ${name}: matched ${pattern}`);
      }
    }
  }
}

async function main() {
  await ensureCleanOutput();
  await Promise.all([bundleJavaScript(), bundleStyles()]);
  const fontCount = await copyAssets();
  await verifyOfflineBundle();

  const [jsStat, cssStat] = await Promise.all([
    fs.stat(path.join(outDir, 'markyd.js')),
    fs.stat(path.join(outDir, 'markyd.css')),
  ]);

  console.log(
    `Built Resources/WebBundle: markyd.js (${(jsStat.size / 1024).toFixed(1)} KB), ` +
      `markyd.css (${(cssStat.size / 1024).toFixed(1)} KB), ${fontCount} WOFF2 fonts.`
  );
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
