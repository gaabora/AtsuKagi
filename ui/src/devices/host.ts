// The calls of the Device Input page. Only the Rust core answers them (native/windows/src/device_page.rs); the AutoHotkey version keeps its own windows.
import { parseHostResult, type HostResult } from "../host/HostBridge";

export interface DeviceHost {
  readonly isExample: boolean;
  call(name: string, ...args: unknown[]): Promise<HostResult>;
}

export class CoreDeviceHost implements DeviceHost {
  readonly isExample = false;

  async call(name: string, ...args: unknown[]): Promise<HostResult> {
    const method = window.chrome?.webview?.hostObjects?.sync?.[name];
    if (typeof method !== "function") throw new Error(`${name} is not available`);
    return parseHostResult(await method(...args));
  }
}
