import XCTest
import os
@testable import fusion_event

// Supervisor-probe contract tests (issue #20, companion to upstream
// dahai80/fusion-supervisor#216). Pins the JSON-RPC over UDS surface that
// fusion-supervisor's ProbeSpec::uds exercises:
//   - wire message: {"jsonrpc":"2.0","method":"ping","id":1}\n
//   - reply: {"jsonrpc":"2.0","id":1,"result":{"pong":true}}
// A silent drift on either side would let the supervisor mark fusion-event
// unreachable even though the daemon is healthy, so we assert both shapes
// end-to-end over a real UDS connection against an in-process IPCServer.

final class SupervisorProbeTests: XCTestCase {
    private var tmpDir: String = ""

    override func setUp() {
        super.setUp()
        tmpDir = NSTemporaryDirectory() + "fe-probe-\(getpid())/"
        try? FileManager.default.createDirectory(atPath: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if !tmpDir.isEmpty {
            try? FileManager.default.removeItem(atPath: tmpDir)
        }
        super.tearDown()
    }

    func testPingRepliesPongOverUDS() async throws {
        let nodeId = "probe-n1"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connect(ipc: ipc)
        defer { Darwin.close(sock) }
        sendLine(sock, ["jsonrpc": "2.0", "id": 1, "method": "ping"])
        let lines = await readLines(sock, maxLines: 1, timeoutSec: 5)
        guard let resp = lines.first else { return XCTFail("no pong reply") }
        XCTAssertEqual(resp["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(resp["id"] as? Int, 1)
        let result = resp["result"] as? [String: Any]
        XCTAssertEqual(result?["pong"] as? Bool, true, "supervisor probe requires result.pong == true")
    }

    func testStaleSocketFileIsUnreachable() throws {
        // Acceptance bullet #3 from issue #20: a stale socket file after a
        // crash must not count as healthy. We simulate the supervisor probe
        // against a leftover socket path that has no listener — connect()
        // must fail, so the supervisor's probe_uds_unix reports unreachable
        // (not ok).
        let stalePath = tmpDir + "stale.sock"
        FileManager.default.createFile(atPath: stalePath, contents: nil)
        defer { try? FileManager.default.removeItem(atPath: stalePath) }
        let sock = connectUDS(stalePath)
        XCTAssertEqual(sock, -1, "connect() to stale socket path must fail so probe reports unreachable")
        if sock >= 0 { Darwin.close(sock) }
    }

    func testEventHealthStillResponds() async throws {
        let nodeId = "probe-n3"
        let (ipc, bus, _) = await buildServer(nodeId: nodeId)
        defer {
            Task {
                await ipc.stop(); await bus.shutdown()
            }
        }
        let sock = try await connect(ipc: ipc)
        defer { Darwin.close(sock) }
        sendLine(sock, ["jsonrpc": "2.0", "id": 99, "method": "event.health"])
        let lines = await readLines(sock, maxLines: 1, timeoutSec: 5)
        guard let resp = lines.first else { return XCTFail("no health reply") }
        let result = resp["result"] as? [String: Any]
        XCTAssertEqual(result?["ok"] as? Bool, true, "event.health must report ok=true for diagnostics")
    }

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

    private func connect(ipc: IPCServer) async throws -> Int32 {
        let sockPath = tmpDir + "ipc.sock"
        try? await Task.sleep(nanoseconds: 200_000_000)
        var st = stat()
        try XCTSkipUnless(stat(sockPath, &st) == 0, "server socket not bound")
        let sock = connectUDS(sockPath)
        XCTAssertGreaterThanOrEqual(sock, 0, "client connect failed")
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
        pathC.withUnsafeBufferPointer { src in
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
                guard !line.isEmpty else { continue }
                if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                    out.append(json)
                } else if let arr = try? JSONSerialization.jsonObject(with: line) as? [[String: Any]] {
                    out.append(["__batch__": arr])
                }
                if out.count >= maxLines { return out }
            }
        }
        return out
    }
}
