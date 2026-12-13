#if os(macOS)
import Foundation

extension MCPReadProjection {
    static func projectSelector(_ args: [String: Any]) throws -> (UUID?, String?) {
        let id: UUID?
        if let raw = args["projectId"] {
            guard let text = raw as? String, let parsed = UUID(uuidString: text) else {
                throw MCPTaskQueryError.invalid("Invalid projectId: expected a UUID string")
            }
            id = parsed
        } else { id = nil }
        // The shape check precedes identifier precedence so projectId cannot hide a malformed
        // project value [T-2077].
        if args["project"] != nil, !(args["project"] is String) {
            throw MCPTaskQueryError.invalid("project must be a string")
        }
        let name = (args["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id, name)
    }
}
#endif
