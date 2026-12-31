import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

async function render() {
  return readFile(new URL("../out/index.html", import.meta.url), "utf8");
}

test("exports the public app guide with accurate installation links", async () => {
  const html = await render();
  assert.match(html, /<title>Agent Tooling/);
  for (const client of ["Codex", "Claude Code", "Gemini CLI", "Kiro CLI", "Grok Build", "Antigravity CLI"]) {
    assert.ok(html.includes(client), `Missing supported client: ${client}`);
  }
  assert.match(html, /Signed and notarized 0.2.0 preview available/);
  assert.ok(html.includes('href="https://github.com/avad-technologies/agent-tooling/releases"'));
  assert.ok(html.includes('href="https://github.com/avad-technologies/agent-tooling#build-from-source"'));
  assert.match(html, /Apple Silicon/);
  assert.match(html, /macOS 26/);
});

test("provides accessible navigation and documents optional network use", async () => {
  const html = await render();
  assert.match(html, /href="#main">Skip to content/);
  assert.match(html, /<main id="main"/);
  assert.match(html, /aria-label="Main navigation"/);
  assert.match(html, /id="privacy"/);
  assert.match(html, /id="access"/);
  for (const term of ["T3 Code", "Claude Duet", "Grok Bot", "Dot", "Gemini", "Antigravity", "tool-access.md", "require 0.2.0 or later"]) {
    assert.ok(html.includes(term), `Missing access guide text: ${term}`);
  }
  assert.match(html, /services you choose/);
  assert.match(html, /Credentials remain with their owning client/);
  assert.doesNotMatch(html, /fonts\.googleapis\.com|fonts\.gstatic\.com/);
});

test("the source example works in the static export and distinguishes grants from saved switches", async () => {
  const html = await render();
  const example = html.match(/<aside class="source-example"[\s\S]*?<\/aside>/)?.[0];
  assert.ok(example);
  assert.match(example, /aria-labelledby="example-title"/);
  assert.equal(example.match(/<details name="source"/g)?.length, 4);
  assert.equal(example.match(/<summary>/g)?.length, 4);
  assert.equal(example.match(/<details [^>]*open=""/g)?.length, 1);
  for (const state of ["No registration", "On", "Source only", "Check in app"]) {
    assert.ok(example.includes(">" + state + "</span>"));
  }
  assert.match(example, /Sample settings/);
  assert.match(example, /href="#access"/);
  assert.match(html, /Review tool access before setup/);
  assert.match(html, /Privacy &amp; Security/);
});
