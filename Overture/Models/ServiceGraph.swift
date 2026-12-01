import Foundation

/// The services of one workspace and what each must wait for, as plain values, so start and
/// stop order and cycle detection are testable without SwiftData or a process.
///
/// A dependency pointing at a service that is not in the graph (deleted, or in another
/// workspace) is ignored rather than treated as unmet, since nothing could ever satisfy it.
struct ServiceGraph {
    struct Node: Equatable {
        let id: UUID
        let name: String
        /// The user's order, used only to break ties between services that could start together.
        let order: Int
        let dependencies: [UUID]
    }

    /// A loop of services that each wait on the next, first service repeated at the end.
    struct Cycle: LocalizedError, Equatable {
        let names: [String]

        var path: String { names.joined(separator: " → ") }

        var errorDescription: String? {
            "These services wait on each other, so none of them can start first: \(path)."
        }
    }

    private let nodes: [UUID: Node]
    /// Every id, in the user's order, so every walk visits services the same way each time.
    private let ids: [UUID]

    init(nodes: [Node]) {
        let known = Set(nodes.map(\.id))
        var byID: [UUID: Node] = [:]
        for node in nodes {
            var seen = Set<UUID>()
            let dependencies = node.dependencies.filter { $0 != node.id && known.contains($0) && seen.insert($0).inserted }
            byID[node.id] = Node(id: node.id, name: node.name, order: node.order, dependencies: dependencies)
        }
        self.nodes = byID
        self.ids = byID.values.sorted(by: Self.precedes).map(\.id)
    }

    init(workspace: Workspace) {
        self.init(nodes: workspace.services.map {
            Node(id: $0.serviceID, name: $0.name, order: $0.startupOrder, dependencies: $0.dependencyIDs)
        })
    }

    func name(of id: UUID) -> String { nodes[id]?.name ?? "A service" }

    /// What `id` waits for directly.
    func dependencies(of id: UUID) -> [UUID] { nodes[id]?.dependencies ?? [] }

    /// What waits for `id` directly.
    func dependents(of id: UUID) -> [UUID] {
        ids.filter { nodes[$0]?.dependencies.contains(id) ?? false }
    }

    /// The first loop found, or nil when every service can be ordered. When `start` is in the
    /// loop, the names begin there, so the editor can name the service being edited first.
    func cycle(startingAt start: UUID? = nil) -> Cycle? {
        enum Mark { case visiting, done }
        var marks: [UUID: Mark] = [:]
        var path: [UUID] = []

        // Depth first. Meeting a service still on the path means the path loops back to it.
        func visit(_ id: UUID) -> [UUID]? {
            marks[id] = .visiting
            path.append(id)
            for dependency in dependencies(of: id) {
                switch marks[dependency] {
                case .visiting?:
                    let start = path.firstIndex(of: dependency) ?? 0
                    return Array(path[start...]) + [dependency]
                case .done?:
                    continue
                case nil:
                    if let loop = visit(dependency) { return loop }
                }
            }
            path.removeLast()
            marks[id] = .done
            return nil
        }

        for id in ids where marks[id] == nil {
            if let loop = visit(id) {
                // Walked along dependencies, so reverse it to read in start order:
                // "API → Frontend" means Frontend waits for API.
                var ordered = Array(loop.reversed().dropLast())
                if let start, let index = ordered.firstIndex(of: start) {
                    ordered = Array(ordered[index...] + ordered[..<index])
                }
                return Cycle(names: (ordered + [ordered[0]]).map(name(of:)))
            }
        }
        return nil
    }

    /// `targets` plus everything they wait for, directly or not.
    func withDependencies(_ targets: some Sequence<UUID>) -> Set<UUID> {
        var result = Set<UUID>()
        var pending = targets.filter { nodes[$0] != nil }
        // Bounded by the number of services: each is added at most once.
        while let id = pending.popLast() {
            guard result.insert(id).inserted else { continue }
            pending += dependencies(of: id)
        }
        return result
    }

    /// Every service in an order where each comes after everything it waits for. Services
    /// that could go at the same time keep the user's order. Pass `targets` to order only
    /// those and what they need.
    func startOrder(for targets: Set<UUID>? = nil) throws -> [UUID] {
        if let cycle = cycle() { throw cycle }
        let included = targets.map(withDependencies) ?? Set(ids)

        var waitingOn: [UUID: Int] = [:]
        for id in included {
            waitingOn[id] = dependencies(of: id).filter(included.contains).count
        }

        var order: [UUID] = []
        // Kahn's algorithm, taking the earliest ready service in the user's order each time.
        while let next = ids.first(where: { waitingOn[$0] == 0 }) {
            order.append(next)
            waitingOn[next] = nil
            for dependent in dependents(of: next) where waitingOn[dependent] != nil {
                waitingOn[dependent]! -= 1
            }
        }
        return order
    }

    /// The reverse of the start order: everything that waits for a service stops before it.
    func stopOrder() -> [UUID] {
        // A loop can only come from data edited outside Overture. Stopping is still safe in
        // any order, so it falls back to the user's order rather than refusing.
        ((try? startOrder()) ?? ids).reversed()
    }

    private static func precedes(_ a: Node, _ b: Node) -> Bool {
        if a.order != b.order { return a.order < b.order }
        if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return a.id.uuidString < b.id.uuidString
    }
}
