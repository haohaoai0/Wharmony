// Keep only one Windows PATH key before the CLI builds its child-process env.
// devecocli spreads process.env and adds PATH; a retained Path key can win later.
import { pathToFileURL } from 'node:url';
import { existsSync } from 'node:fs';

const [cliPath, ...cliArguments] = process.argv.slice(2);
if (!cliPath || !existsSync(cliPath)) {
  throw new Error('Installed devecocli entry point was not found');
}
const executablePath = process.env.PATH || process.env.Path || '';
for (const key of Object.keys(process.env)) {
  if (key.toLowerCase() === 'path') {
    delete process.env[key];
  }
}
process.env.PATH = executablePath;
process.argv = [process.execPath, cliPath, ...cliArguments];
await import(pathToFileURL(cliPath).href);
