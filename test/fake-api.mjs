#!/usr/bin/env node
/**
 * A fake CoreAutomata API for the CI wrapper tests (Tier 1): the Bitrise step, the fastlane
 * plugin and the Codemagic, GitLab and Jenkins examples run the real CLI against it.
 *
 * Listens on 127.0.0.1 only (the CLI accepts plain http only for local hosts). The project id
 * picks the scenario, so one server serves every case:
 *
 *   pass          the run passes (2 items)
 *   fail          one item fails (a test failure: exit 1, or 0 with --fail-on never)
 *   device-error  one item hits an offline device (exit 3)
 *   not-started   409 NO_DEVICE_ONLINE on start (exit 3, COREAUTOMATA_RUN_STATUS=not_started)
 *   bad-key       401 INVALID_API_KEY on start (exit 2)
 *   slow          the run stays "running" (use --timeout 0: exit 4)
 *   busy-then-ok  409 CONCURRENCY_LIMIT on the first start, then the run passes
 *
 * Every scenario replays: a second start with an Idempotency-Key the server has seen returns
 * the same run with ``replayed: true``. Uploads (``--app``) return a build for every scenario.
 *
 * In a test: ``const api = await startFakeApi(); … api.requests …; await api.close();``
 * Standalone (the Bitrise ``test`` workflow, a sample Fastfile): ``node fake-api.mjs`` prints
 * ``FAKE_API_URL=http://127.0.0.1:<port>`` and, with ``FAKE_API_LOG=<file>``, appends one JSON
 * line per request (method, path, Idempotency-Key, client header; never the Authorization value).
 */
import { appendFileSync } from "node:fs";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

export const SCENARIOS = ["pass", "fail", "device-error", "not-started", "bad-key", "slow", "busy-then-ok"];

const APP = "https://app.test.example";

function item(n, overrides = {}) {
  return {
    id: `item-${n}`,
    device_id: "pixel-7",
    kind: "vision_case",
    case_id: `case-${n}`,
    tcms_case_id: `tc-${n}`,
    title: `Case ${n}`,
    status: "passed",
    reason: null,
    reason_code: null,
    started_at: "2026-11-26T10:00:00+00:00",
    finished_at: "2026-11-26T10:01:00+00:00",
    board_path: `/jobs/job-1?flow=case-${n}`,
    charged_actions: 1,
    refunded_actions: 0,
    ...overrides,
  };
}

function planFor(scenario, n) {
  const id = `plan-${scenario}-${n}`;
  let status = "passed";
  let items = [item(1), item(2)];
  if (scenario === "fail") {
    status = "failed";
    items = [item(1), item(2, { status: "failed", reason: "Expected the welcome screen.", reason_code: "assertion_failed" })];
  } else if (scenario === "device-error") {
    status = "failed";
    items = [item(1), item(2, { status: "failed", reason: "The device went offline.", reason_code: "device_offline" })];
  } else if (scenario === "slow") {
    status = "running";
    items = [item(1, { status: "running", finished_at: null }), item(2, { status: "queued", started_at: null, finished_at: null })];
  }
  const summary = { total: 0, queued: 0, running: 0, passed: 0, failed: 0, flaky: 0, skipped: 0, cancelled: 0 };
  for (const it of items) {
    summary.total++;
    if (it.status in summary) summary[it.status]++;
  }
  const runPath = `/projects/${scenario}/runs/run-${n}`;
  return {
    id,
    project_id: scenario,
    job_id: "job-1",
    name: `Run · ${items.length} flows · 1 device`,
    status,
    reason: null,
    device_ids: ["pixel-7"],
    tcms_run_path: runPath,
    board_url: `${APP}${runPath}`,
    replayed: false,
    charged_agent_actions: items.length,
    refunded_agent_actions: 0,
    eta_seconds: status === "running" ? 600 : null,
    poll_after_seconds: status === "running" ? 30 : null,
    created_at: "2026-11-26T10:00:00+00:00",
    started_at: "2026-11-26T10:00:00+00:00",
    finished_at: status === "running" ? null : "2026-11-26T10:05:00+00:00",
    summary,
    items,
  };
}

function build(scenario) {
  return {
    build_id: `build-${scenario}`,
    project_id: scenario,
    platform: "android",
    package_id: "com.example.app",
    status: "uploaded",
    analysis_state: "uploaded",
    case_count: 2,
    app_map_source: "carried",
    carried_from_build_id: "build-0",
    next_step: null,
    board_url: null,
  };
}

const error = (status, code, message, extra = {}) => ({ status, body: { detail: { code, message, ...extra } } });

/** Start the fake on 127.0.0.1 (port 0 = any free port). */
export function startFakeApi({ port = 0, log } = {}) {
  /** @type {{method: string, path: string, idempotencyKey: string | null, client: string | null, authorization: string | null, contentType: string | null}[]} */
  const requests = [];
  const plans = new Map();
  const byKey = new Map();
  const starts = new Map();
  let counter = 0;

  const server = createServer((req, res) => {
    const chunks = [];
    req.on("data", (c) => chunks.push(c));
    req.on("end", () => {
      const url = new URL(req.url ?? "/", "http://127.0.0.1");
      const auth = req.headers.authorization ?? null;
      const record = {
        method: req.method ?? "GET",
        path: url.pathname,
        idempotencyKey: req.headers["idempotency-key"] ?? null,
        // The CLI's client header (X-<name>-Client: coreautomata-cli/<version>).
        client: Object.entries(req.headers).find(([name]) => /^x-[a-z]+-client$/.test(name))?.[1] ?? null,
        authorization: auth,
        contentType: req.headers["content-type"] ?? null,
      };
      requests.push(record);
      if (log) {
        const { authorization, ...safe } = record;
        appendFileSync(log, `${JSON.stringify({ ...safe, bearer: Boolean(authorization) })}\n`);
      }
      const reply = handle(record);
      res.writeHead(reply.status ?? 200, { "content-type": "application/json" });
      res.end(reply.body === undefined ? "" : JSON.stringify(reply.body));
    });
  });

  function handle(r) {
    if (!r.authorization || !/^Bearer cai_\S+$/.test(r.authorization)) {
      return error(401, "INVALID_API_KEY", "Missing or invalid API key.");
    }
    let m = /^\/api\/v1\/projects\/([^/]+)\/run-plans$/.exec(r.path);
    if (m && r.method === "POST") {
      const scenario = decodeURIComponent(m[1]);
      if (!SCENARIOS.includes(scenario)) return error(404, "PROJECT_NOT_FOUND", "No such project.");
      if (scenario === "bad-key") return error(401, "INVALID_API_KEY", "The API key was revoked.");
      if (scenario === "not-started") {
        return error(409, "NO_DEVICE_ONLINE", "No device is online for this project.", {
          repair_url: `${APP}/devices`,
        });
      }
      const n = (starts.get(scenario) ?? 0) + 1;
      starts.set(scenario, n);
      if (scenario === "busy-then-ok" && n === 1) {
        return error(409, "CONCURRENCY_LIMIT", "Too many runs at once for this key.");
      }
      if (r.idempotencyKey && byKey.has(r.idempotencyKey)) {
        return { status: 200, body: { ...plans.get(byKey.get(r.idempotencyKey)), replayed: true } };
      }
      const plan = planFor(scenario, ++counter);
      plans.set(plan.id, plan);
      if (r.idempotencyKey) byKey.set(r.idempotencyKey, plan.id);
      return { status: 201, body: plan };
    }
    m = /^\/api\/v1\/projects\/([^/]+)\/builds$/.exec(r.path);
    if (m && r.method === "POST") return { status: 201, body: build(decodeURIComponent(m[1])) };
    m = /^\/api\/v1\/run-plans\/([^/]+)$/.exec(r.path);
    if (m && r.method === "GET") {
      const plan = plans.get(decodeURIComponent(m[1]));
      return plan ? { status: 200, body: plan } : error(404, "RUN_PLAN_NOT_FOUND", "No such run.");
    }
    m = /^\/api\/v1\/builds\/([^/]+)$/.exec(r.path);
    if (m && r.method === "GET") return { status: 200, body: build(decodeURIComponent(m[1]).replace(/^build-/, "")) };
    return error(404, "NOT_FOUND", `No fake for ${r.method} ${r.path}.`);
  }

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(port, "127.0.0.1", () => {
      const address = server.address();
      resolve({
        url: `http://127.0.0.1:${address.port}`,
        requests,
        close: () => new Promise((done) => server.close(() => done())),
      });
    });
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const i = process.argv.indexOf("--port");
  const port = i > 0 ? Number(process.argv[i + 1]) : 0;
  const api = await startFakeApi({ port, log: process.env.FAKE_API_LOG || undefined });
  process.stdout.write(`FAKE_API_URL=${api.url}\n`);
  const stop = () => api.close().then(() => process.exit(0));
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}
