import Foundation

#if os(iOS)
import MetricKit

// MARK: Regram — MetricKit crash diagnostics (`pastDiagnosticPayloads`, `MXDiagnosticPayload`) are iOS 14.0+,
// so the subscriber lives behind `@available` and the public facade degrades to a no-op below that.
@available(iOS 14.0, *)
private final class CrashReportCollectorImpl: NSObject, MXMetricManagerSubscriber {
    private var started = false

    func start() {
        precondition(Thread.isMainThread)
        guard !self.started else {
            return
        }
        self.started = true
        let manager = MXMetricManager.shared
        manager.add(self)
        let pastPayloads = manager.pastDiagnosticPayloads
        DispatchQueue.global(qos: .utility).async {
            self.didReceive(pastPayloads)
        }
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let inputs = (payload.crashDiagnostics ?? []).map { diagnostic in
                return CrashReportInput(diagnosticJSON: diagnostic.jsonRepresentation(), metadata: CrashReportMetadata(
                    applicationVersion: diagnostic.applicationVersion,
                    buildVersion: diagnostic.metaData.applicationBuildVersion,
                    osVersion: diagnostic.metaData.osVersion,
                    deviceType: diagnostic.metaData.deviceType,
                    architecture: diagnostic.metaData.platformArchitecture
                ))
            }
            do {
                try CrashReportStore.shared.importDiagnostics(inputs, intervalStart: payload.timeStampBegin, intervalEnd: payload.timeStampEnd)
            } catch {
                NSLog("MetricKit: could not persist crash diagnostics (%@)", String(describing: type(of: error)))
            }
        }
    }
}

public final class CrashReportCollector {
    public static let shared = CrashReportCollector()

    private let impl: AnyObject?

    private init() {
        if #available(iOS 14.0, *) {
            self.impl = CrashReportCollectorImpl()
        } else {
            self.impl = nil
        }
    }

    public func start() {
        if #available(iOS 14.0, *) {
            (self.impl as? CrashReportCollectorImpl)?.start()
        }
    }
}
#endif
