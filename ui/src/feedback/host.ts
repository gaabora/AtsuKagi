// The calls of the page Action Feedback to the Rust version. The AutoHotkey version has no such page, so they are not in HostBridge.ts.
import { hasWebViewHost, isOk, parseHostResult } from "../host/HostBridge";

export interface FeedbackHost {
  /** Plays, shows and speaks the rule. The answer is a problem, or "". */
  test(rule: string): Promise<string>;
  /** Opens the file dialog of Windows. "" without a choice. */
  chooseWav(currentPath: string): Promise<string>;
}

class RustFeedbackHost implements FeedbackHost {
  private async call(name: string, ...args: string[]): Promise<unknown> {
    const host = window.chrome?.webview?.hostObjects?.sync;
    const run = host?.[name];
    if (typeof run !== "function") throw new Error(`${name} is not available in this version`);
    return run.apply(host, args);
  }

  async test(rule: string) {
    const result = parseHostResult(await this.call("TestFeedback", rule));
    return isOk(result) ? "" : result.error || "The rule was not tested.";
  }

  async chooseWav(currentPath: string) { return `${await this.call("BrowseForFile", currentPath, "wav") ?? ""}`; }
}

/** The browser preview makes no sound and has no file dialog. */
class ExampleFeedbackHost implements FeedbackHost {
  async test(rule: string) { console.info(`[Browser preview] Test feedback ${rule}`); return ""; }
  async chooseWav() { return "C:\\Sounds\\bell.wav"; }
}

export const createFeedbackHost = (): FeedbackHost => hasWebViewHost() ? new RustFeedbackHost() : new ExampleFeedbackHost();
