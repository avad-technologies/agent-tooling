import AgentToolingTestSupport
import Foundation
import Testing

@testable import AgentToolingCore
@testable import AgentToolingMCP

@Suite("MCP effective settings")
struct EffectiveSettingsTests {
    @Test func managedPolicyOverridesLowerLayersAndMatchesTheAppsResolver() throws {
        let home = try FixtureHome("mcp-effective-policy")
        defer { home.remove() }
        try home.plant(".claude/settings.json", #"{"model":"user-model"}"#)
        try home.plant("project/.claude/settings.json", #"{"model":"project-model"}"#)
        try home.plant("policy/managed-settings.json", #"{"model":"policy-model"}"#)
        let project = home.appending("project")
        let policy = home.appending("policy/managed-settings.json")
        let before = try Data(contentsOf: policy)
        let harness = try MCPTestHarness(homeRoot: home.url, managedPolicyPath: policy)
        try harness.initialize()

        let result = try harness.callTool(
            "get_effective_settings",
            arguments: ["client": .string("claude-code"), "project_path": .string(project.path)])
        let row = try #require(result["settings"]?.arrayValue?.first { $0.objectValue?["key"]?.stringValue == "model" }?.objectValue)
        let resolved = EffectiveConfigurationResolver.resolve(
            adapter: ClaudeCodeConfigurationAdapter(), installedClientVersion: nil,
            layers: try ConfigurationLayerReader().claudeCodeLayers(
                homeRoot: home.url, projectRoot: project, managedPolicyPath: policy))
        let appRow = try #require(resolved.rows.first { $0.key == "model" })

        #expect(row["value"]?.stringValue == "policy-model")
        #expect(row["value"]?.stringValue == appRow.value.displayText)
        #expect(row["defined_by"]?.stringValue == appRow.definedBy.rawValue)
        #expect(row["fixed_by_higher_layer"]?.boolValue == true)
        #expect(row["overridden_in"]?.arrayValue == [.string("project"), .string("user")])
        #expect(!JSONValue.object(result).allStrings.contains { $0.contains(home.root.path) || $0.contains("managed-settings.json") })
        #expect(try Data(contentsOf: policy) == before)
    }

    @Test func absentPolicyStillReportsUserSettingsAndUnreadablePolicyDoesNotClaimTheyAreEffective() throws {
        let home = try FixtureHome("mcp-effective-unreadable-policy")
        defer { home.remove() }
        try home.plant(".claude/settings.json", #"{"model":"user-model"}"#)
        let policy = home.appending("policy/managed-settings.json")
        let harness = try MCPTestHarness(homeRoot: home.url, managedPolicyPath: policy)
        try harness.initialize()

        let absent = try harness.callTool("get_effective_settings", arguments: ["client": .string("claude-code")])
        let row = try #require(absent["settings"]?.arrayValue?.first { $0.objectValue?["key"]?.stringValue == "model" }?.objectValue)
        #expect(row["value"]?.stringValue == "user-model")
        #expect(row["fixed_by_higher_layer"]?.boolValue == false)

        try home.plant("policy/managed-settings.json", "{invalid-json")
        let unreadable = try harness.callTool("get_effective_settings", arguments: ["client": .string("claude-code")])
        #expect(unreadable["readable"]?.boolValue == false)
        #expect(unreadable["settings"] == nil)
    }

    @Test func individualSettingValuesStayBoundedWithoutBreakingTheSerializedPayload() throws {
        let home = try FixtureHome("mcp-effective-long-value")
        defer { home.remove() }
        let model = String(repeating: "m", count: ResponseRedaction.maximumStringCharacters + 100)
        try home.plant(".claude/settings.json", #"{"model":"\#(model)"}"#)
        let harness = try MCPTestHarness(homeRoot: home.url)
        try harness.initialize()

        let result = try harness.send(
            method: "tools/call",
            params: .object([
                "name": .string("get_effective_settings"),
                "arguments": .object(["client": .string("claude-code")]),
            ]))
        let structured = try #require(result["structuredContent"])
        let row = try #require(structured.objectValue?["settings"]?.arrayValue?.first?.objectValue)
        let text = try #require(result["content"]?.arrayValue?.last?.objectValue?["text"]?.stringValue)

        #expect(row["value"]?.stringValue?.count == ResponseRedaction.maximumStringCharacters)
        #expect(try AgentToolingCoding.decoder().decode(JSONValue.self, from: Data(text.utf8)) == structured)
    }
}
