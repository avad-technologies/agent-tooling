"""Smoke-test the packaged CLI with no account, library, or live clients."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def verify(cli, home):
    project = home / "project"
    probe = home / "must-never-run"
    # A command is evidence for the report. Even a version probe would be wrong.
    files = {
        probe: '#!/bin/sh\ntouch "$(dirname "$0")/command-was-run"\n',
        home / ".t3/userdata/settings.json": json.dumps({
            "mcpServers": {
                "sample": {"transport": {"type": "stdio", "command": str(probe), "args": ["sample-private-value"]}},
                "remote": {"transport": {"type": "http", "url": "https://example.invalid/sample-private-value"}},
                "flat": {"command": str(probe)},
            },
            "disabledAgentMcpServers": ["sample", "native"],
            "eagerMcpServers": ["sample"],
            "projectSettingsOverrides": {"sample-private-value": {"mcpServers": {"sample": {"enabled": False}}}},
        }),
        home / ".gemini/settings.json": json.dumps({
            "mcpServers": {"docs": {"httpUrl": "https://example.invalid/sample-private-value"}}
        }),
        home / ".grok/config.toml": f'[mcp_servers.sample]\ncommand = "{probe}"\nenabled = false\n',
        home / ".grokbot/settings.json": json.dumps({
            "activeAccountScope": "sample-private-value",
            "accountScopes": {"sample-private-value": {"localToolPermission": "always", "messagesEnabled": False}},
        }),
        home / ".cursor/mcp.json": json.dumps({"mcpServers": {"inherited": {"command": str(probe)}}}),
        project / ".grok/config.toml": f'[mcp_servers.local]\ncommand = "{probe}"\n',
    }
    for path, contents in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents)
    probe.chmod(0o700)

    def snapshot():
        return {p: p.read_bytes() for p in home.rglob("*") if p.is_file()}

    for imports in (False, True):
        command = [cli, "access", "--json", "--home", home, "--project", project]
        if imports:
            command.append("--grok-sources")
        output = subprocess.check_output(command, cwd=home, timeout=15, text=True)
        require(snapshot() == {p: content.encode() for p, content in files.items()}, "Access changed its fixture")
        require(not any(value in output for value in (home.name, probe.name, "sample-private-value", "example.invalid")),
                "Access disclosed a path, argument or destination")
        report = json.loads(output)
        require(report["schemaVersion"] == 1 and report["includesProject"], "Unexpected access report")
        require(report["includesGrokSources"] is imports, "Wrong Grok source scope")
        entries = {finding["app"]: finding["entries"] for finding in report["findings"]}
        require({"Claude Duet", "Grok Bot", "Dot", "Antigravity CLI"} <= entries.keys(), "Missing access views")
        expected_t3 = {("sample", "On", "stdio"), ("sample", "Off · Override", "stdio"),
                       ("remote", "On", "streamable_http"), ("flat", "On", "stdio")}
        t3 = entries["T3 Code"]
        require({(e["name"], e["value"], e["transport"]) for e in t3 if e["kind"] == "MCP"} == expected_t3,
                "Missing T3 registration or project override")
        require({(e["name"], e["value"]) for e in t3 if e["kind"] == "Agent MCP"} ==
                {("sample", "T3 takes priority"), ("native", "Off in T3")}, "Wrong T3 agent switch precedence")
        require(sum(e.get("startup") == "With session" for e in t3) == 2, "Missing T3 startup preference")
        require({(e["name"], e["value"]) for e in entries["Grok Bot"]} ==
                {("Local commands", "Always allow"), ("Messages", "Off")}, "Wrong Grok Bot execution settings")
        require(entries["Gemini CLI"][0]["name"] == "docs", "Missing Gemini registration")
        expected = {("sample", "Off"), ("local", "On")}
        if imports:
            expected.add(("inherited", "Source only"))
        require({(e["name"], e["value"]) for e in entries["Grok Build"]} == expected, "Wrong Grok registrations")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="access-check-") as directory:
        verify(Path(sys.argv[1]).resolve(strict=True), Path(directory))
    print("Verified local access reporting and opt-in imports.")
