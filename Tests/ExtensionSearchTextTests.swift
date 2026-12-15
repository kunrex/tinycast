import Foundation

// RenderValue's host-call argument decoder is unused by these search-state checks.
enum ExtensionRuntime {
    static func jsonArray(from json: String) -> [Any] { [] }
}

@main
struct ExtensionSearchTextTests {
    private static func check(_ condition: Bool, _ message: String) {
        guard condition else { fatalError(message) }
    }

    private static func search(_ type: String, value: String?) -> ExtensionSearchState.SearchText {
        var props: [String: RenderValue] = ["onSearchTextChange": .handler("search")]
        if let value { props["searchText"] = .string(value) }
        return ExtensionSearchState.SearchText(
            tree: RenderTree(screens: [RenderNode(id: 2, type: "__screen", children: [
                RenderNode(id: 1, type: type, props: props)
            ])]))
    }

    static func main() {
        for type in ["List", "Grid"] {
            let constant = search(type, value: "")
            var query = constant.query(afterEditing: "startup")
            var edits: [String] = []
            for key in ["w", "w", "s"] {
                let proposed = query + key
                edits.append(proposed)
                query = constant.query(afterEditing: proposed)
            }
            check(edits == ["w", "w", "s"] && query == "", "\(type) constant empty accumulates input")
            check(constant.handler == "search", "\(type) controlled callback missing")
            check(search(type, value: "GUESS").value == "GUESS", "\(type) state update lost")
            check(search(type, value: "").value == "", "\(type) programmatic clear lost")
            let uncontrolled = search(type, value: nil)
            check(uncontrolled.value == nil, "\(type) absent prop became controlled")
            check(uncontrolled.query(afterEditing: "ww") == "ww", "\(type) uncontrolled edit lost")
            check(
                uncontrolled.handler(afterClearing: "ww") == "search",
                "\(type) clearing nonempty uncontrolled search must notify")
            check(
                uncontrolled.handler(afterClearing: "") == nil,
                "\(type) clearing empty uncontrolled search must not notify")
            for value in ["", "GUESS"] {
                check(
                    search(type, value: value).handler(afterClearing: "ww") == nil,
                    "\(type) controlled clear reconciliation must not notify")
            }
            var navigation = ExtensionSearchState()
            _ = navigation.navigate(to: 2, current: .init(query: "old", selection: 2))
            let restored = navigation.navigate(to: 1, current: .init())!
            check(restored.query == "old" && restored.selection == 2, "uncontrolled restoration changed")
            check(
                search(type, value: "new").query(afterEditing: restored.query) == "new",
                "\(type) controlled value must win over restored query")
            check(
                constant.query(afterEditing: restored.query).isEmpty,
                "\(type) constant empty must win over restored query")
        }
        check(search("Detail", value: "ignored").value == nil, "Detail must ignore searchText")
        check(search("Form", value: "ignored").handler == nil, "Form must not claim search edits")
        print("Extension search text tests passed")
    }
}
