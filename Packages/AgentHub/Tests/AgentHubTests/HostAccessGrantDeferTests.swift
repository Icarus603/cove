import XCTest
import CodeIslandCore
@testable import AgentHub

/// A computer-use access request is granted in the host app's own dialog, so
/// the island must not show an approval card for it (its Allow did nothing).
final class HostAccessGrantDeferTests: XCTestCase {
    private func permissionEvent(_ tool: String) throws -> HookEvent {
        let payload: [String: Any] = [
            "hook_event_name": "PermissionRequest",
            "session_id": "s1",
            "tool_name": tool,
            "tool_input": ["apps": ["飛書"], "clipboardRead": true, "reason": "x"],
        ]
        return try XCTUnwrap(HookEvent(from: JSONSerialization.data(withJSONObject: payload)))
    }

    func testComputerUseAccessRequestsDeferToHost() throws {
        for tool in [
            "mcp__computer-use__request_access",
            "mcp__computer-use__request_full_control",
            "mcp__remote-devices__request_access",
            "mcp__Claude_Browser__request_access",
        ] {
            XCTAssertTrue(HookServer.shouldDeferPermissionRequestToProvider(try permissionEvent(tool)), tool)
        }
    }

    func testOrdinaryToolsStillGetACard() throws {
        for tool in ["Bash", "request_access", "mcp__computer-use__left_click", "mcp__github__create_issue"] {
            XCTAssertFalse(HookServer.shouldDeferPermissionRequestToProvider(try permissionEvent(tool)), tool)
        }
    }
}
