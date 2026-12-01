import {
  chmod,
  mkdir,
  mkdtemp,
  realpath,
  rm,
  symlink,
  writeFile,
} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  openAgentToolingRoute,
  searchAgentTooling,
} from "../src/lib/agent-tooling";

const raycast = vi.hoisted(() => ({
  environment: { isDevelopment: true },
  preferences: { cliPath: "", allowDevelopmentHelperOverride: true },
  getApplications: vi.fn(async () => []),
  open: vi.fn(async () => {}),
}));

vi.mock("@raycast/api", () => ({
  environment: raycast.environment,
  getPreferenceValues: () => raycast.preferences,
  getApplications: raycast.getApplications,
  open: raycast.open,
}));

let root: string;
let appPath: string;

beforeEach(async () => {
  root = await mkdtemp(path.join(os.tmpdir(), "agent-tooling-bridge-"));
  appPath = path.join(root, "Agent Tooling.app");
  const helper = path.join(appPath, "Contents", "Helpers", "agent-tooling");
  await mkdir(path.dirname(helper), { recursive: true });
  await writeFile(
    path.join(appPath, "Contents", "Info.plist"),
    plist("dev.agenttooling.app"),
  );
  // Model the shared search contract: type selection precedes the result cap.
  // Earlier kinds fill the unfiltered first page before the lone skill.
  await writeFile(
    helper,
    `#!${process.execPath}
const args = process.argv.slice(2);
const kindIndex = args.indexOf("--kind");
const entries = Array.from({ length: 101 }, (_, index) => ({
  id: "item-" + index, name: "Item " + index,
  kind: index < 100 ? "mcp-server" : "skill", targets: [],
}));
const matches = kindIndex < 0 ? entries : entries.filter(item => item.kind === args[kindIndex + 1]);
process.stdout.write(JSON.stringify({ schemaVersion: 1, results: matches.slice(0, 100), totalResults: matches.length, truncated: matches.length > 100 }));
`,
  );
  await chmod(helper, 0o700);
  raycast.environment.isDevelopment = true;
  raycast.preferences.cliPath = helper;
  raycast.preferences.allowDevelopmentHelperOverride = true;
  vi.clearAllMocks();
});

afterEach(async () => {
  await rm(root, { recursive: true, force: true });
});

describe("Raycast process bridge", () => {
  it("passes the selected kind to the helper before its result limit", async () => {
    const all = await searchAgentTooling("");
    expect(all.results).toHaveLength(100);
    expect(all.truncated).toBe(true);
    expect(all.results.some((result) => result.kind === "skill")).toBe(false);

    const skills = await searchAgentTooling("", undefined, "skill");
    expect(skills.results.map((result) => result.id)).toEqual(["item-100"]);
    expect(skills.totalResults).toBe(1);
    expect(skills.truncated).toBe(false);
  });

  it("opens the selected development app for a review without a release signing team", async () => {
    await searchAgentTooling("");
    await openAgentToolingRoute({
      kind: "request",
      id: "00000000-0000-4000-8000-000000000001",
    });
    expect(raycast.open).toHaveBeenCalledOnce();
    expect(raycast.open).toHaveBeenCalledWith(
      "agent-tooling://requests/00000000-0000-4000-8000-000000000001",
      await realpath(appPath),
    );
    expect(raycast.getApplications).not.toHaveBeenCalled();
  });

  it.each([
    [false, true],
    [true, false],
  ])(
    "rejects development overrides without both mode and opt-in (%s, %s)",
    async (development, optedIn) => {
      raycast.environment.isDevelopment = development;
      raycast.preferences.allowDevelopmentHelperOverride = optedIn;
      await expect(
        openAgentToolingRoute({ kind: "overview" }),
      ).rejects.toMatchObject({ code: "helper-invalid" });
      await expect(searchAgentTooling("")).rejects.toMatchObject({
        code: "helper-invalid",
      });
      expect(raycast.open).not.toHaveBeenCalled();
    },
  );

  it("keeps production navigation on the verified installation path", async () => {
    raycast.environment.isDevelopment = false;
    raycast.preferences.cliPath = "";
    await expect(
      openAgentToolingRoute({ kind: "overview" }),
    ).rejects.toMatchObject({ code: "app-not-found" });
    expect(raycast.getApplications).toHaveBeenCalledOnce();
    expect(raycast.open).not.toHaveBeenCalled();
  });

  it("rejects a helper outside a matching app bundle", async () => {
    const standalone = path.join(root, "agent-tooling");
    await writeFile(standalone, "#!/bin/sh\nexit 0\n");
    await chmod(standalone, 0o700);
    raycast.preferences.cliPath = standalone;
    await expect(
      openAgentToolingRoute({ kind: "overview" }),
    ).rejects.toMatchObject({ code: "app-invalid" });
    expect(raycast.open).not.toHaveBeenCalled();
  });

  it("rejects a helper link that resolves outside its selected app", async () => {
    const outside = path.join(root, "outside-helper");
    await writeFile(outside, "#!/bin/sh\nexit 0\n");
    await chmod(outside, 0o700);
    await rm(raycast.preferences.cliPath);
    await symlink(outside, raycast.preferences.cliPath);
    await expect(
      openAgentToolingRoute({ kind: "overview" }),
    ).rejects.toMatchObject({ code: "app-invalid" });
    expect(raycast.open).not.toHaveBeenCalled();
  });

  it("rejects a lookalike bundle identifier", async () => {
    await writeFile(
      path.join(appPath, "Contents", "Info.plist"),
      plist("example.other-app"),
    );
    await expect(
      openAgentToolingRoute({ kind: "overview" }),
    ).rejects.toMatchObject({ code: "app-invalid" });
    expect(raycast.open).not.toHaveBeenCalled();
  });
});

function plist(identifier: string): string {
  return `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>${identifier}</string></dict></plist>`;
}
