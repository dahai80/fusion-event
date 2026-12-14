import XCTest
import os
@testable import fusion_event

// External event kinds + ingestion (issue #19, companion to fusion-gateway
// #820-#823). Runs in the default suite: in-process IPCServer on a temp
// socket, raw NDJSON UDS client (same pattern as E2ESubscribePushTests).
// Covers:
//   - event.publish rejects unknown kinds and non-string payloads (-32020)
//   - published gateway.* kind reaches an unfiltered subscriber
//   - event.subscribe types filter drops non-matching kinds, passes matches
//   - reserved kind raw values are stable and Codable round-trip

final class ExternalKindsTests: XCTestCase {
    private var tmpDir: String = ""

    override func setUp() {
        super.setUp()
        tmpDir = NSTemporaryDirectory() + "fe-kinds-\(getpid())/"
        try? FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if !tmpDir.isEmpty {
            try? FileManager.default.removeItem(atPath: tmpDir)
        }
        super.tearDown()
    }

    func testExternalKindRawValuesStable() throws {
        XCTAssertEqual(SystemEventType.gatewayTierServed.rawValue, "gateway.tier.served")
        XCTAssertEqual(SystemEventType.gatewayEscalationFired.rawValue, "gateway.escalation.fired")
        XCTAssertEqual(SystemEventType.gatewayBudgetState.rawValue, "gateway.budget.state")
        XCTAssertTrue(SystemEventType.gatewayTierServed.isExternalKind)
        XCTAssertFalse(SystemEventType.fileModified.isExternalKind)
        for kind in [SystemEventType.gatewayTierServed, .gatewayEscalationFired, .gatewayBudgetState] {
            let data = try JSONEncoder().encode(kind)
            let back = try JSONDecoder().decode(SystemEventType.self, from: data)
            XCTAssertEqual(back, kind)
        }
    }

    func testPublishUnknownKindRejected() async throws {
        let nodeId = "kinds-n1"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connectAndSubscribe(ipc: ipc, bus: bus, types: nil)
        defer { Darwin.close(sock) }
        sendLine(
            sock,
            [
                "jsonrpc": "2.0", "id": 10, "method": "event.publish",
                "params": ["type": "gateway.unknown.kind", "payload": ["task_id": "t-1"]]
            ])
        let lines = await readLines(sock, maxLines: 1, timeoutSec: 5)
        guard let resp = lines.first else { return XCTFail("no response") }
        let error = resp["error"] as? [String: Any]
        XCTAssertEqual(error?["code"] as? Int, -32020, "unknown kind must be rejected with ruleValidation")
    }

    func testPublishNonStringPayloadRejected() async throws {
        let nodeId = "kinds-n2"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connectAndSubscribe(ipc: ipc, bus: bus, types: nil)
        defer { Darwin.close(sock) }
        sendLine(
            sock,
            [
                "jsonrpc": "2.0", "id": 10, "method": "event.publish",
                "params": ["type": "gateway.tier.served", "payload": ["decide_ms": 3]]
            ])
        let lines = await readLines(sock, maxLines: 1, timeoutSec: 5)
        guard let resp = lines.first else { return XCTFail("no response") }
        let error = resp["error"] as? [String: Any]
        XCTAssertEqual(error?["code"] as? Int, -32020, "non-string payload values must be rejected (metadata-only)")
    }

    func testPublishReachesUnfilteredSubscriber() async throws {
        let nodeId = "kinds-n3"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connectAndSubscribe(ipc: ipc, bus: bus, types: nil)
        defer { Darwin.close(sock) }
        sendLine(
            sock,
            [
                "jsonrpc": "2.0", "id": 10, "method": "event.publish",
                "params": [
                    "type": "gateway.tier.served",
                    "payload": ["task_id": "t-9", "tier": "L1", "model": "qwen3-4b", "estimated_cost": "0.0021"]
                ]
            ])
        let lines = await readLines(sock, maxLines: 2, timeoutSec: 5)
        let notif = lines.first { $0["method"] as? String == "event.notification" }
        guard let params = notif?["params"] as? [String: Any],
            let event = params["event"] as? [String: Any]
        else { return XCTFail("no event.notification push, lines=\(lines.count)") }
        XCTAssertEqual(params["source"] as? String, "gateway.tier.served")
        XCTAssertEqual(event["type"] as? String, "gateway.tier.served")
        XCTAssertEqual(event["nodeId"] as? String, nodeId)
        let payload = event["payload"] as? [String: String]
        XCTAssertEqual(payload?["task_id"], "t-9")
        XCTAssertEqual(payload?["tier"], "L1")
    }

    func testSubscribeTypeFilterDropsNonMatching() async throws {
        let nodeId = "kinds-n4"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connectAndSubscribe(
            ipc: ipc, bus: bus, types: ["gateway.tier.served"])
        defer { Darwin.close(sock) }
        sendLine(
            sock,
            [
                "jsonrpc": "2.0", "id": 10, "method": "event.publish",
                "params": ["type": "gateway.escalation.fired", "payload": ["task_id": "t-1", "from_tier": "L1"]]
            ])
        sendLine(
            sock,
            [
                "jsonrpc": "2.0", "id": 11, "method": "event.publish",
                "params": ["type": "gateway.tier.served", "payload": ["task_id": "t-2", "tier": "L2"]]
            ])
        let lines = await readLines(sock, maxLines: 3, timeoutSec: 5)
        let notifs = lines.filter { $0["method"] as? String == "event.notification" }
        XCTAssertEqual(notifs.count, 1, "filter must pass exactly the matching kind, got \(notifs.count)")
        guard let params = notifs.first?["params"] as? [String: Any],
            let event = params["event"] as? [String: Any]
        else { return XCTFail("no notification for matching kind") }
        XCTAssertEqual(params["source"] as? String, "gateway.tier.served")
        let payload = event["payload"] as? [String: String]
        XCTAssertEqual(payload?["task_id"], "t-2")
    }

    // MARK: - fixture

    private func buildServer(nodeId: String) async -> (IPCServer, EventBus, RPCMethods) {
        let store = RuleStore(dbPath: tmpDir + "r.db", nodeId: nodeId)
        let ruleEngine = RuleEngine(store: store, nodeId: nodeId)
        let eventLog = EventLog(logPath: tmpDir + "e.log")
        await ruleEngine.setEventLog(eventLog)
        await ruleEngine.loadFromStore()
        let metrics = MetricsCollector()
        let dispatcher = Dispatcher(
            sockPath: tmpDir + "studio.sock", timeoutSec: 2,
            tokenBucketMax: 64, queueMax: 2048,
            eventLog: eventLog, outboxDir: tmpDir
        )
        let audit = AuditBridge(sockPath: tmpDir + "g.sock", timeoutSec: 1)
        let ctx = ContextBridge(sockPath: tmpDir + "m.sock", timeoutSec: 1, ttlSec: 60)
        await dispatcher.setBridges(audit: audit, context: ctx)
        await dispatcher.setMetrics(metrics)
        await ruleEngine.setSink(dispatcher)
        let bus = EventBus(ruleEngine: ruleEngine)
        await bus.setMetrics(metrics)
        await bus.start()
        let registry = SourceRegistry()
        let config = FusionEventConfig.load(dataDir: tmpDir)
        let methods = RPCMethods(
            ruleEngine: ruleEngine, eventLog: eventLog,
            dispatcher: dispatcher, registry: registry, config: config,
            metrics: metrics, bus: bus
        )
        let sockPath = tmpDir + "ipc.sock"
        let ipc = IPCServer(
            sockPath: sockPath, methods: methods, bus: bus,
            heartbeatSec: 15, deadSec: 45, nodeId: nodeId
        )
        await ipc.start()
        return (ipc, bus, methods)
    }

    private func connectAndSubscribe(ipc: IPCServer, bus: EventBus, types: [String]?) async throws -> Int32 {
        let sockPath = tmpDir + "ipc.sock"
        try? await Task.sleep(nanoseconds: 200_000_000)
        var st = stat()
        try XCTSkipUnless(stat(sockPath, &st) == 0, "server socket not bound")
        let sock = connectUDS(sockPath)
        XCTAssertGreaterThanOrEqual(sock, 0, "client connect failed")
        guard sock >= 0 else { return -1 }
        var params: [String: Any] = [:]
        if let types { params["types"] = types }
        sendLine(sock, ["jsonrpc": "2.0", "id": 1, "method": "event.subscribe", "params": params])
        let lines = await readLines(sock, maxLines: 1, timeoutSec: 5)
        XCTAssertEqual((lines.first?["result"] as? [String: Any])?["subscribed"] as? Bool, true)
        return sock
    }

    private func connectUDS(_ path: String) -> Int32 {
        let sock = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard sock >= 0 else { return -1 }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        _ = Darwin.setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathC = path.utf8CString
        let pathLen = min(pathC.count, MemoryLayout.size(ofValue: addr.sun_path))
        _ = pathC.withUnsafeBufferPointer { src in
            withUnsafeMutableBytes(of: &addr.sun_path) { dst in
                dst.copyMemory(
                    from: UnsafeRawBufferPointer(
                        start: UnsafeRawPointer(src.baseAddress!),
                        count: pathLen
                    ))
            }
        }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(sock, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { Darwin.close(sock); return -1 }
        return sock
    }

    private func sendLine(_ sock: Int32, _ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return }
        var buf = data
        buf.append(0x0A)
        _ = buf.withUnsafeBytes { Darwin.write(sock, $0.baseAddress, buf.count) }
    }

    private func readLines(_ sock: Int32, maxLines: Int, timeoutSec: Double) async -> [[String: Any]] {
        var out: [[String: Any]] = []
        var lineBuf = Data()
        var readBuf = [UInt8](repeating: 0, count: 8192)
        let deadline = Date().addingTimeInterval(timeoutSec)
        while out.count < maxLines && Date() < deadline {
            let n = readBuf.withUnsafeMutableBufferPointer { Darwin.read(sock, $0.baseAddress!, $0.count) }
            if n <= 0 {
                try? await Task.sleep(nanoseconds: 3_000_000)
                continue
            }
            lineBuf.append(contentsOf: readBuf[0..<n])
            while let nl = lineBuf.firstIndex(of: 0x0A) {
                let line = lineBuf.subdata(in: 0..<nl)
                lineBuf.removeSubrange(0...nl)
                guard !line.isEmpty,
                    let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
                else { continue }
                out.append(json)
                if out.count >= maxLines { return out }
            }
        }
        return out
    }
}
