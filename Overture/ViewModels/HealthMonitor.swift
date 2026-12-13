import Foundation
import Observation

/// Checks every running workspace service on a short interval and keeps the latest answer
/// for each, so its row can say whether it is actually working, not only alive.
///
/// Cheap at rest: with nothing running, a tick reads one counter and sleeps. Only services
/// in the running state are probed, all at once, and a service that stops loses its status.
@MainActor
@Observable
final class HealthMonitor {
    private(set) var statuses: [UUID: HealthStatus] = [:]

    private let runner: ServiceRunner
    private let prober: HealthProbing
    private let activity: ActivityLog
    /// Every saved service. Read only on ticks where something is running.
    private let services: @MainActor () throws -> [WorkspaceService]
    private let interval: Duration
    private var loopTask: Task<Void, Never>?
    /// Services that have passed at least once since they started. A failure before the
    /// first pass is a service still booting, which is not worth a message.
    private var hasPassed: Set<UUID> = []
    private var lastReadFailed = false

    init(
        runner: ServiceRunner,
        prober: HealthProbing,
        activity: ActivityLog,
        services: @escaping @MainActor () throws -> [WorkspaceService],
        interval: Duration = .seconds(5)
    ) {
        self.runner = runner
        self.prober = prober
        self.activity = activity
        self.services = services
        self.interval = interval
    }

    func status(of service: WorkspaceService) -> HealthStatus? {
        statuses[service.serviceID]
    }

    func start() {
        guard loopTask == nil else { return }
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkNow()
                guard let interval = self?.interval else { return }
                try? await Task.sleep(for: interval)
            }
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    /// One pass over every running service. Public so tests can drive it without the timer.
    func checkNow() async {
        guard runner.activeCount > 0 else {
            forgetAll(except: [])
            return
        }

        let targets: [(service: WorkspaceService, check: HealthCheck)]
        do {
            targets = try services().compactMap { service in
                guard case .running = runner.state(of: service), let check = HealthCheck(service: service) else { return nil }
                return (service, check)
            }
            lastReadFailed = false
        } catch {
            // Said once, not every five seconds while it keeps failing.
            if !lastReadFailed {
                activity.record(.failure, "Health checks paused: workspaces could not be read. \(error.localizedDescription)", about: .workspace)
            }
            lastReadFailed = true
            return
        }

        forgetAll(except: Set(targets.map(\.service.serviceID)))

        let prober = self.prober
        let results = await withTaskGroup(of: (UUID, HealthStatus).self) { group in
            for target in targets {
                let id = target.service.serviceID
                let check = target.check
                group.addTask { (id, await prober.probe(check)) }
            }
            var results: [UUID: HealthStatus] = [:]
            for await (id, status) in group { results[id] = status }
            return results
        }

        for target in targets {
            let id = target.service.serviceID
            // It may have stopped while the probe was out; its answer no longer applies.
            guard let status = results[id], case .running = runner.state(of: target.service) else {
                statuses[id] = nil
                continue
            }
            report(status, for: target.service, check: target.check)
            statuses[id] = status
        }
    }

    // MARK: Private

    /// Only changes are recorded: a service that stops answering after it had passed, and
    /// one that answers again after that.
    private func report(_ status: HealthStatus, for service: WorkspaceService, check: HealthCheck) {
        let id = service.serviceID
        let label = ServiceRunner.label(for: service)
        let subject = ServiceRunner.subject(for: service)
        let previous = statuses[id]

        if status.isHealthy {
            if hasPassed.contains(id), previous?.isHealthy == false {
                activity.record(.success, "\(label) is answering its health check again.", about: subject)
            }
            hasPassed.insert(id)
        } else if hasPassed.contains(id), previous?.isHealthy == true {
            activity.record(.warning, "\(label) stopped answering its health check at \(check.summary): \(status.detail)", about: subject, alert: .healthCheckFailed)
        }
    }

    private func forgetAll(except kept: Set<UUID>) {
        for id in statuses.keys where !kept.contains(id) { statuses[id] = nil }
        hasPassed.formIntersection(kept)
    }
}
