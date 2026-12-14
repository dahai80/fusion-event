---
doc_id: fusion-event/event-kinds
product: fusion-event
class: platform
entry: service
doc_type: api-reference
title: {zh: "事件类型注册表", en: "Event Kind Registry"}
audience: engineer
status: draft
version: 0.1.0-rc.10
updated: 2026-12-14
owner: "@dahai"
source_of_truth:
  - docs/event-kinds.md
  - Sources/fusion-event/Types.swift
---
# Event Kind Registry

fusion-event owns the transport and schema registry for all event kinds flowing
through the stream (`event.notification` push). Emitters own emission.

## Local system kinds (sources built into this daemon)

`fileModified`, `processLaunched`, `processTerminated`, `clipboardChanged`,
`networkStatusChanged`, `systemWake`, `systemSleep` — emitted by the built-in
sources (FSEvents / NSWorkspace / NWPathMonitor / Pasteboard / ES degrade).

## Reserved external kinds (fusion-gateway, issue #19)

Companion to fusion-gateway#820–#823 (deterministic tier-routing plan). The
gateway publishes these via `event.publish` (UDS, same socket, peer-uid
gated). Metadata only — no content payloads (egress-safe rule).

### `gateway.tier.served`

A task was served by tier routing.

| Field | Type | Meaning |
|-------|------|---------|
| `task_id` | string | gateway task id |
| `tier` | string | tier that served, `L0`–`L3` |
| `model` | string | model id served |
| `receipt_reason` | string | why this tier/receipt was chosen |
| `decide_ms` | int (string-valued) | routing decision latency |
| `estimated_cost` | string | estimated cost, metadata only |

### `gateway.escalation.fired`

Consecutive failures escalated the task to a higher tier.

| Field | Type | Meaning |
|-------|------|---------|
| `task_id` | string | gateway task id |
| `consecutive_failures` | int (string-valued) | failure count that fired |
| `last_error_code` | string | last error code observed |
| `from_tier` | string | tier escalated from |
| `to_tier` | string | tier escalated to |
| `advisor_model` | string | advisor model used, empty if none |

### `gateway.budget.state`

Budget state transition for a task.

| Field | Type | Meaning |
|-------|------|---------|
| `task_id` | string | gateway task id |
| `transition` | string | `soft` or `hard` threshold crossed |
| `consumed_tokens` | string | tokens consumed |
| `max_tokens` | string | budget max |
| `consumed_cost` | string | cost consumed |
| `max_cost` | string | cost budget max |
| `action` | string | `warn` / `reject_402` / `fallback_local` |

Payload values are transported as strings (metadata-only transport; emitters
render numbers as strings). Unknown fields are passed through as-is.

## Publish

```json
{"jsonrpc":"2.0","id":1,"method":"event.publish","params":{
  "type":"gateway.tier.served",
  "payload":{"task_id":"t-1","tier":"L1","model":"qwen3-4b","receipt_reason":"fast-path","decide_ms":"3","estimated_cost":"0.0021"}
}}
```

- `type` must be a registered kind, else error `-32020`.
- `payload` values must be strings, ≤ 16 KB serialized.
- `target_path` optional (gateway kinds usually omit it), `timestamp` optional
  (ms epoch, defaults to receive time).

Published events flow to all subscribers (`event.notification`), the rule
engine (rules may target these kinds via `rule.add`), and the event log.

## Subscribe filter

`event.subscribe` accepts an optional `types` array; the connection then only
receives `event.notification` pushes for those kinds. Absent or empty = all
kinds (backward compatible with the fusion-studio #346 contract).

```json
{"jsonrpc":"2.0","id":2,"method":"event.subscribe","params":{"types":["gateway.tier.served","gateway.budget.state"]}}
```

Unknown kind strings in the filter are ignored with an error log, not a
reject — a consumer subscribing to a not-yet-registered future kind must not
break the connection.
