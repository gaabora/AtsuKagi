// Builds the development bundle in a new process and writes it to stdout as JSON. dev.ts uses it when its own build cannot resolve a
// package: Bun keeps the package paths it read at start, so after a vendor/shared update only a new process sees the new files.
import { bundle, type PageName } from "./bundle.ts";

try {
  await Bun.write(Bun.stdout, JSON.stringify(await bundle(true, process.argv[2] as PageName | undefined)));
} catch (error) {
  console.error(error instanceof Error ? error.message : `${error}`);
  process.exit(1);
}
