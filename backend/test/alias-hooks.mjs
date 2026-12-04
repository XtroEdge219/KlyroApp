import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const src = join(dirname(fileURLToPath(import.meta.url)), '..', 'src');

export async function resolve(specifier, context, nextResolve) {
  if (specifier.startsWith('@/')) {
    let file = join(src, specifier.slice(2));
    if (!/\.[cm]?js(on)?$/.test(file) && existsSync(`${file}.js`)) file += '.js';
    return nextResolve(pathToFileURL(file).href, context);
  }
  // Next's own entry points are CommonJS without an exports map: plain Node ESM needs the extension.
  if (/^next\/(server|headers|navigation)$/.test(specifier)) return nextResolve(`${specifier}.js`, context);
  return nextResolve(specifier, context);
}
