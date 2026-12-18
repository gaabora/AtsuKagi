// Port of the model parts of includes/ui/dev/synthetic-workspaces.test.js.
import { expect, test } from "bun:test";
import { COLOR_ERROR, WorkspacesModel, gridCells, neighborCell, normalizeWorkspaceColor } from "./workspaces.svelte";
import { createFakeBridge } from "../../test/fake-bridge";
import type { HostResult } from "../host/HostBridge";
import type { WorkspaceSettings } from "../settings/types";

function settings(extra: Partial<WorkspaceSettings> = {}): WorkspaceSettings {
  return {
    enabled: true, running: true, status: "running", canEdit: true, canOpenOverview: true, canRestoreWindows: true, actionReason: "",
    workspaces: [
      { id: "workspace-1", badge: "⬆️", directionLabel: "Top", defaultColor: "#49A84A", customName: "", customColor: "" },
      { id: "workspace-2", badge: "➡️", directionLabel: "Right", defaultColor: "#D48A33", customName: "", customColor: "" },
    ],
    ...extra,
  };
}

function deferred() {
  let resolve!: (value: HostResult) => void;
  const promise = new Promise<HostResult>(done => { resolve = done; });
  return { promise, resolve };
}

test("an old snapshot does not invent workspace data or usable actions", () => {
  const model = new WorkspacesModel(createFakeBridge());
  model.applyState(undefined, true);
  expect(model.status).toBe("Workspace details are not in this snapshot.");
  expect(model.rows.length).toBe(0);
  expect(model.canRun("overview")).toBe(false);
});

test("appearance saves use canonical hex and returned settings", async () => {
  const calls: unknown[][] = [];
  const model = new WorkspacesModel(createFakeBridge({
    saveSyntheticWorkspaceAppearance: async (...args) => { calls.push(args); return { ok: true, settings: settings({ workspaces: [{ ...settings().workspaces![0], customName: "Work", customColor: "AABBCC" }, settings().workspaces![1]] }) }; },
  }));
  model.applyState(settings(), true);
  model.input("workspace-1", "customName", "Work");
  await model.commit("workspace-1", "customColor", "#aabbcc");
  expect(calls).toEqual([["workspace-1", "Work", "AABBCC"]]);
  expect(model.row("workspace-1")!.color).toBe("AABBCC");
  expect(normalizeWorkspaceColor("0x123abc")).toBe("123ABC");
});

test("invalid colors stay editable and never reach the host", async () => {
  const calls: unknown[] = [];
  const model = new WorkspacesModel(createFakeBridge({ saveSyntheticWorkspaceAppearance: async (...args) => { calls.push(args); return { ok: true }; } }));
  model.applyState(settings(), true);
  await model.commit("workspace-1", "customColor", "#12");
  expect(calls.length).toBe(0);
  expect(model.row("workspace-1")!.error).toBe(COLOR_ERROR);
  expect(model.row("workspace-1")!.color).toBe("#12");
});

test("a failure cannot roll back a newer draft, and queued saves keep the later value", async () => {
  const first = deferred();
  const calls: string[] = [];
  let call = 0;
  const model = new WorkspacesModel(createFakeBridge({
    saveSyntheticWorkspaceAppearance: async (_id, name) => { calls.push(name); call += 1; return call === 1 ? first.promise : { ok: true, settings: settings() }; },
  }));
  model.applyState(settings(), true);
  const pending = model.commit("workspace-1", "customName", "One");
  model.commit("workspace-1", "customName", "Two");
  first.resolve({ ok: false, error: "Disk is full." });
  await pending;
  expect(calls).toEqual(["One", "Two"]);
  expect(model.row("workspace-1")!.name).toBe("");
});

test("a failed save rolls back the unchanged field and shows the error", async () => {
  const model = new WorkspacesModel(createFakeBridge({ saveSyntheticWorkspaceAppearance: async () => ({ ok: false, error: "Disk is full." }) }));
  model.applyState(settings(), true);
  await model.commit("workspace-1", "customName", "Work");
  expect(model.row("workspace-1")!.name).toBe("");
  expect(model.row("workspace-1")!.error).toBe("Disk is full.");
});

test("a success without workspace settings is an error", async () => {
  const model = new WorkspacesModel(createFakeBridge({ saveSyntheticWorkspaceAppearance: async () => ({ ok: true }) }));
  model.applyState(settings(), true);
  await model.commit("workspace-1", "customName", "Work");
  expect(model.row("workspace-1")!.error).toBe("The application did not return updated workspace settings.");
});

test("reset uses its own host call", async () => {
  const calls: string[] = [];
  const model = new WorkspacesModel(createFakeBridge({
    resetSyntheticWorkspaceAppearance: async id => { calls.push(id); return { ok: true, settings: settings() }; },
    saveSyntheticWorkspaceAppearance: async () => { calls.push("save"); return { ok: true, settings: settings() }; },
  }));
  model.applyState(settings({ workspaces: [{ ...settings().workspaces![0], customColor: "ZZ" }] }), true);
  await model.save("workspace-1", true);
  expect(calls).toEqual(["workspace-1"]);
});

test("loading and unavailable actions never call the host, and errors stay inline once", async () => {
  const calls: string[] = [];
  const model = new WorkspacesModel(createFakeBridge({ runSyntheticWorkspaceSettingsAction: async command => { calls.push(command); return { ok: false, error: " Engine stopped. " }; } }));
  model.applyState(settings({ status: "loading", canOpenOverview: true }), true);
  await model.runAction("overview");
  expect(calls.length).toBe(0);
  expect(model.messages.reason).toBe("Wait for startup to finish before using window actions.");

  model.applyState(settings({ error: "Engine stopped.", message: "Engine stopped." }), true);
  await model.runAction("restore");
  expect(calls).toEqual(["restore"]);
  expect(model.messages.errors).toEqual(["Engine stopped."]);
  expect(model.messages.message).toBe("");
});

test("turning the plugin off removes the view and drops queued writes", async () => {
  const first = deferred();
  const calls: string[] = [];
  const model = new WorkspacesModel(createFakeBridge({ saveSyntheticWorkspaceAppearance: async (_id, name) => { calls.push(name); return first.promise; } }));
  model.applyState(settings(), true);
  const pending = model.commit("workspace-1", "customName", "One");
  model.commit("workspace-1", "customName", "Two");
  model.applyState(settings(), false);
  first.resolve({ ok: true, settings: settings() });
  await pending;
  expect(calls).toEqual(["One"]);
  expect(model.visible).toBe(false);
  expect(model.rows.length).toBe(0);
});

test("the 3 x 3 map places workspaces by slot as in the overview and keeps the middle cell empty", () => {
  const rows = ["n", "ne", "e", "se", "s", "sw", "w", "nw"].map(slot => ({ slot }));
  expect(gridCells(rows).map(cell => cell?.slot ?? null)).toEqual(["nw", "n", "ne", "w", null, "e", "sw", "s", "se"]);
  const odd = gridCells([{ slot: "n" }, { slot: "n" }, { slot: "" }]);
  expect(odd.map(cell => cell?.slot ?? null)).toEqual(["n", "n", "", null, null, null, null, null, null]);
});

test("arrow keys in the map skip the middle cell and stop at the edge", () => {
  expect(neighborCell(1, "ArrowDown")).toBe(7);
  expect(neighborCell(3, "ArrowRight")).toBe(5);
  expect(neighborCell(5, "ArrowLeft")).toBe(3);
  expect(neighborCell(0, "ArrowUp")).toBeNull();
  expect(neighborCell(8, "ArrowRight")).toBeNull();
  expect(neighborCell(0, "ArrowDown")).toBe(3);
});