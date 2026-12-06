import Foundation
import NotchUsageCore

@MainActor
enum DidaMCPManifestTests {
    static func run() {
        TestCase.run("Dida MCP manifest accepts the required task bindings") {
            let bindings = try DidaMCPToolManifest(tools: validTools()).validatedBindings()
            TestCase.expectEqual(bindings.filterTasks, "filter_tasks")
            TestCase.expectEqual(bindings.createTask, "create_task")
            TestCase.expectEqual(bindings.completeTask, "complete_task")
        }
        TestCase.run("Dida MCP manifest rejects missing tools or unsafe filter fields") {
            let missingTool = DidaMCPToolManifest(tools: Array(validTools().dropLast()))
            let invalidFilter = DidaMCPToolManifest(tools: validTools(filterProperties: ["status"]))

            TestCase.expectEqual(validationError(for: missingTool), .incompatibleTools)
            TestCase.expectEqual(validationError(for: invalidFilter), .incompatibleTools)
        }
        TestCase.run("Dida MCP manifest resolves local input-schema references") {
            let bindings = try DidaMCPToolManifest(tools: referencedValidTools()).validatedBindings()
            TestCase.expectEqual(bindings.createTask, "create_task")
            TestCase.expectEqual(bindings.filterTasks, "filter_tasks")
        }
        TestCase.run("Dida MCP manifest accepts root and composed schema references") {
            let bindings = try DidaMCPToolManifest(tools: composedReferenceTools()).validatedBindings()
            TestCase.expectEqual(bindings.listProjects, "list_projects")
            TestCase.expectEqual(bindings.completeTask, "complete_task")
        }
    }

    static func validTools(filterProperties: Set<String> = ["status", "endDate"]) -> [MCPToolDefinition] {
        [
            tool("list_projects", properties: []),
            tool("filter_tasks", properties: ["filter"], nested: ["filter": filterProperties]),
            tool("create_task", properties: ["task"], nested: ["task": ["title", "projectId", "startDate", "isAllDay"]]),
            tool("complete_task", properties: ["project_id", "task_id"]),
        ]
    }

    private static func referencedValidTools() -> [MCPToolDefinition] {
        var tools = validTools()
        for index in tools.indices where tools[index].name == "filter_tasks" || tools[index].name == "create_task" {
            guard let schema = tools[index].inputSchema.objectValue,
                  let propertyName = tools[index].name == "filter_tasks" ? "filter" : "task",
                  let childSchema = schema["properties"]?.objectValue?[propertyName] else {
                continue
            }
            let definitionName = tools[index].name == "filter_tasks" ? "FilterInput" : "TaskInput"
            tools[index] = MCPToolDefinition(
                name: tools[index].name,
                description: tools[index].description,
                inputSchema: .object([
                    "type": .string("object"),
                    "$defs": .object([definitionName: childSchema]),
                    "properties": .object([propertyName: .object(["$ref": .string("#/$defs/\(definitionName)")])]),
                ])
            )
        }
        return tools
    }

    private static func composedReferenceTools() -> [MCPToolDefinition] {
        var tools = validTools()
        for index in tools.indices {
            guard let schema = tools[index].inputSchema.objectValue else { continue }
            let definitionName = "\(tools[index].name)Input"
            tools[index] = MCPToolDefinition(
                name: tools[index].name,
                description: tools[index].description,
                inputSchema: .object([
                    "$defs": .object([
                        definitionName: .object([
                            "allOf": .array([.object(schema)]),
                        ]),
                    ]),
                    "$ref": .string("#/$defs/\(definitionName)"),
                ])
            )
        }
        return tools
    }

    private static func tool(_ name: String, properties: Set<String>, nested: [String: Set<String>] = [:]) -> MCPToolDefinition {
        let schemaProperties = Dictionary(uniqueKeysWithValues: properties.map { property in
            let childProperties = nested[property] ?? []
            return (property, JSONValue.object([
                "type": .string(childProperties.isEmpty ? "string" : "object"),
                "properties": .object(Dictionary(uniqueKeysWithValues: childProperties.map { ($0, .object(["type": .string("string")])) })),
            ]))
        })
        return MCPToolDefinition(
            name: name,
            description: nil,
            inputSchema: .object(["type": .string("object"), "properties": .object(schemaProperties)])
        )
    }

    private static func validationError(for manifest: DidaMCPToolManifest) -> MCPClientError? {
        do {
            _ = try manifest.validatedBindings()
            return nil
        } catch let error as MCPClientError {
            return error
        } catch {
            return nil
        }
    }
}
