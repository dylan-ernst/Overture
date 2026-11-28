import Foundation

/// A development framework or service Overture can recognize from a running process.
enum DetectedFramework: String, Sendable, Hashable, CaseIterable {
    case react
    case vite
    case nextjs
    case angular
    case vue
    case fastapi
    case flask
    case django
    case springBoot
    case express
    case node
    case postgres
    case mysql
    case redis
    case docker

    var displayName: String {
        switch self {
        case .react: "React"
        case .vite: "Vite"
        case .nextjs: "Next.js"
        case .angular: "Angular"
        case .vue: "Vue"
        case .fastapi: "FastAPI"
        case .flask: "Flask"
        case .django: "Django"
        case .springBoot: "Spring Boot"
        case .express: "Express"
        case .node: "Node.js"
        case .postgres: "PostgreSQL"
        case .mysql: "MySQL"
        case .redis: "Redis"
        case .docker: "Docker"
        }
    }

    /// SF Symbol used as the service icon. Apple ships no brand marks, so these are
    /// shape cues that stay recognizable next to the framework name.
    var symbolName: String {
        switch self {
        case .react: "atom"
        case .vite: "bolt.fill"
        case .nextjs: "chevron.left.forwardslash.chevron.right"
        case .angular: "a.square.fill"
        case .vue: "triangle.fill"
        case .fastapi: "hare.fill"
        case .flask: "flask.fill"
        case .django: "guitars.fill"
        case .springBoot: "leaf.fill"
        case .express: "arrow.right.circle.fill"
        case .node: "hexagon.fill"
        case .postgres: "cylinder.split.1x2.fill"
        case .mysql: "cylinder.fill"
        case .redis: "memorychip.fill"
        case .docker: "shippingbox.fill"
        }
    }

    var tone: AccentTone {
        switch self {
        case .react: .teal
        case .vite: .purple
        case .nextjs: .gray
        case .angular: .red
        case .vue: .green
        case .fastapi: .mint
        case .flask: .gray
        case .django: .green
        case .springBoot: .green
        case .express: .yellow
        case .node: .green
        case .postgres: .blue
        case .mysql: .orange
        case .redis: .red
        case .docker: .blue
        }
    }

    /// Datastores have no browsable web interface, so Overture never offers to open them.
    var isWebReachable: Bool {
        switch self {
        case .postgres, .mysql, .redis: false
        default: true
        }
    }
}
