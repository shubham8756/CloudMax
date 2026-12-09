// MOCKED — in-memory backend fallback for AI Studio preview (FastAPI/Postgres/Redis not running in container)
import type { IncomingMessage, ServerResponse } from 'http';
import type { Plugin } from 'vite';

interface MockUser {
  id: number;
  email: string;
  username: string;
  admin: boolean;
  created_at: string;
  updated_at: string;
}

function base64UrlEncode(obj: Record<string, unknown>): string {
  return Buffer.from(JSON.stringify(obj))
    .toString('base64')
    .replace(/=/g, '')
    .replace(/\+/g, '-')
    .replace(/\//g, '_');
}

function createMockJwt(user: MockUser, type: 'access' | 'refresh'): string {
  const now = Math.floor(Date.now() / 1000);
  const header = base64UrlEncode({ alg: 'HS256', typ: 'JWT' });
  const payload = base64UrlEncode({
    sub: String(user.id),
    admin: user.admin,
    username: user.username,
    email: user.email,
    iat: now,
    exp: now + (type === 'access' ? 3600 * 12 : 3600 * 24 * 7),
    type,
  });
  return `${header}.${payload}.mock-signature`;
}

function readJsonBody(req: IncomingMessage): Promise<any> {
  return new Promise((resolve) => {
    const chunks: Buffer[] = [];
    req.on('data', (chunk) => chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)));
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      if (!raw) return resolve({});
      try {
        resolve(JSON.parse(raw));
      } catch {
        resolve({ raw });
      }
    });
    req.on('error', () => resolve({}));
  });
}

function sendJson(res: ServerResponse, status: number, data: unknown) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify(data));
}

export function mockBackendPlugin(): Plugin {
  const nowIso = new Date().toISOString();
  const hoursAgo = (h: number) => new Date(Date.now() - h * 3600 * 1000).toISOString();

  const users: MockUser[] = [
    {
      id: 1,
      email: 'admin@cloudmax.local',
      username: 'sre-admin',
      admin: true,
      created_at: hoursAgo(72),
      updated_at: nowIso,
    },
    {
      id: 2,
      email: 'oncall@cloudmax.local',
      username: 'oncall-eng',
      admin: false,
      created_at: hoursAgo(48),
      updated_at: nowIso,
    },
  ];
  let nextUserId = 3;

  const alerts: any[] = [
    {
      id: '101',
      name: 'Kafka Booking DLQ Spike',
      severity: 'P1',
      alert_status: 'firing',
      description: 'Dead-letter queue messages on booking-events-dlq exceeded threshold (>50 msgs/5m).',
      started_at: hoursAgo(2),
      last_updated_at: hoursAgo(1),
      labels: { service: 'booking-service', topic: 'booking-events-dlq', env: 'prod' },
      annotations: { summary: 'Schema deserialization failures detected in booking consumer group' },
      triage_status: 'success',
      evaluation_status: 'success',
      evaluation_score: 92,
      fingerprint: 'fp-kafka-dlq-101',
      alert_source: 'Grafana',
      group_id: '1',
    },
    {
      id: '102',
      name: 'Search Service High Memory Usage',
      severity: 'P2',
      alert_status: 'firing',
      description: 'Container memory utilization on search-service pod exceeded 90% for 10 minutes.',
      started_at: hoursAgo(4),
      last_updated_at: hoursAgo(2),
      labels: { service: 'search-service', cluster: 'prod-us-east', env: 'prod' },
      annotations: { summary: 'Heap pressure rising during Elasticsearch aggregation queries' },
      triage_status: 'success',
      evaluation_status: 'success',
      evaluation_score: 88,
      fingerprint: 'fp-mem-search-102',
      alert_source: 'Prometheus',
      group_id: null,
    },
    {
      id: '103',
      name: 'PostgreSQL Max Connections Near Limit',
      severity: 'P1',
      alert_status: 'resolved',
      description: 'Active PostgreSQL connections reached 96% of max_connections on bookings-db.',
      started_at: hoursAgo(6),
      last_updated_at: hoursAgo(5),
      resolved_at: hoursAgo(5),
      labels: { service: 'postgres-primary', db: 'bookings', env: 'prod' },
      annotations: { summary: 'Connection pool exhaustion triggered by unclosed idle transactions' },
      triage_status: 'success',
      evaluation_status: 'success',
      evaluation_score: 95,
      fingerprint: 'fp-pg-conn-103',
      alert_source: 'Grafana',
      group_id: '1',
    },
  ];
  let nextAlertId = 104;

  const alertGroups: any[] = [
    {
      id: 1,
      group_name: 'Booking Pipeline & Database Saturation',
      alert_count: 2,
      severity: 'P1',
      triage_status: 'success',
      status: 'active',
      grouping_confidence: 0.91,
      grouping_reasoning: 'Correlated Kafka DLQ surge with PostgreSQL connection pool exhaustion in the booking pipeline.',
      evaluation_score: 93,
      created_at: hoursAgo(6),
      updated_at: hoursAgo(1),
      alert_ids: ['101', '103'],
    },
  ];
  let nextGroupId = 2;

  const runbooks: any[] = [
    {
      id: 'rb-1',
      name: 'DLQ Alert Triage Runbook',
      source_type: 'file',
      created_at: hoursAgo(120),
      updated_at: hoursAgo(24),
      content_size_bytes: 640,
      content: '# DLQ Alert Triage Runbook\n\n## Overview\nInvestigate dead-letter queue spikes on Kafka booking topics.\n\n## Steps\n1. Inspect recent DLQ payloads for schema mismatch errors.\n2. Check consumer lag across `booking-consumer` partitions.\n3. Verify database write locks and connection pool saturation.\n4. Replay failed messages once schema compatibility is restored.\n',
    },
    {
      id: 'rb-2',
      name: 'High Memory Usage Mitigation',
      source_type: 'file',
      created_at: hoursAgo(96),
      updated_at: hoursAgo(12),
      content_size_bytes: 520,
      content: '# High Memory Usage Mitigation\n\n## Overview\nRespond to sustained memory pressure (>85%) on microservices.\n\n## Steps\n1. Check pod RSS and JVM/heap metrics in Grafana.\n2. Correlate with recent deployments or query volume spikes.\n3. Capture heap profile before restarting impacted pods.\n',
    },
    {
      id: 'rb-3',
      name: 'PostgreSQL Connection Pool Exhaustion',
      source_type: 'confluence',
      created_at: hoursAgo(80),
      updated_at: hoursAgo(10),
      content_size_bytes: 580,
      content: '# PostgreSQL Connection Pool Exhaustion\n\n## Overview\nResolve alerts when active PostgreSQL connections approach `max_connections` on the bookings database.\n\n## Steps\n1. Inspect `pg_stat_activity` for idle-in-transaction sessions.\n2. Terminate long-running blocked queries holding write locks.\n3. Verify PgBouncer pool limits and application connection leak metrics.\n',
    },
  ];
  let nextRunbookId = 4;

  const runbookDrafts: any[] = [
    {
      id: 'draft-1',
      name: 'Kafka Booking DLQ Spike - Response Runbook',
      created_at: hoursAgo(2),
      updated_at: hoursAgo(1),
      content: '# Kafka Booking DLQ Spike - Response Runbook\n\n> AI-generated draft from incident triage. Review and complete the operator procedure before approval.\n\n## Trigger\nDead-letter queue messages on `booking-events-dlq` exceeded threshold (>50 msgs/5m).\n\n## Root cause and investigation\nSchema deserialization failures in the `booking-consumer` group combined with elevated consumer lag across booking partitions.\n\n## Additional Remediation Notes\n- Validate Avro/JSON schema registry version for `booking-events`.\n- Drain poisoned messages into staging topic before replaying the DLQ.\n',
    },
    {
      id: 'draft-2',
      name: 'Redis Cache Eviction Surge - Response Runbook',
      created_at: hoursAgo(1),
      updated_at: hoursAgo(1),
      content: '# Redis Cache Eviction Surge - Response Runbook\n\n> AI-generated draft from incident triage.\n\n## Trigger\n`redis_evicted_keys_total` increased sharply on session-cache cluster.\n\n## Operator procedure\n1. Inspect `INFO memory` and `maxmemory-policy` configuration.\n2. Identify large key prefixes using `redis-cli --bigkeys`.\n3. Increase cluster memory limit or shorten TTL on ephemeral session entries.\n',
    },
  ];
  let nextDraftId = 3;

  const STOP_WORDS = new Set([
    'a', 'an', 'and', 'are', 'as', 'at', 'be', 'by', 'for', 'from', 'has', 'have',
    'in', 'is', 'it', 'of', 'on', 'or', 'that', 'the', 'this', 'to', 'with', 'when',
    'before', 'after', 'into', 'across', 'during', 'using', 'should', 'will', 'can',
    'response', 'runbook', 'alert', 'guide', 'overview', 'steps', 'verification',
    'operator', 'procedure', 'trigger', 'root', 'cause', 'investigation', 'triage',
    'ai', 'generated', 'draft', 'incident', 'review', 'complete', 'approval',
    'check', 'verify', 'confirm', 'inspect', 'ensure', 'mitigation', 'remediation',
  ]);

  const normalizeToken = (token: string): string => {
    if (token.length > 4 && token.endsWith('ies')) return token.slice(0, -3) + 'y';
    if (token.length > 3 && token.endsWith('s') && !token.endsWith('ss')) return token.slice(0, -1);
    return token;
  };

  const tokenize = (text: string): Set<string> => {
    const tokens = (text || '').toLowerCase().match(/[a-z0-9]+/g) || [];
    const normalized = tokens.filter((t) => t.length > 1).map(normalizeToken);
    return new Set(normalized.filter((t) => !STOP_WORDS.has(t)));
  };

  const findSimilarRunbooks = (
    title: string,
    content: string,
    threshold = 0.35,
    excludeId?: string,
    includeDrafts = true
  ) => {
    const normTitle = (title || '').trim().toLowerCase();
    const draftTitleTokens = tokenize(title);
    const draftAllTokens = tokenize(`${title} ${content}`);

    const candidates = [
      ...runbooks.map((rb) => ({ ...rb, is_draft: false })),
      ...(includeDrafts
        ? runbookDrafts.map((d) => ({
            ...d,
            source_type: d.source_type || 'ai_generated',
            content_size_bytes: d.content_size_bytes ?? Buffer.byteLength(d.content || '', 'utf8'),
            is_draft: true,
          }))
        : []),
    ];

    const matches = candidates
      .filter((rb) => !excludeId || rb.id !== excludeId)
      .map((rb) => {
        const existingNormTitle = (rb.name || '').trim().toLowerCase();
        if (normTitle && normTitle === existingNormTitle) {
          return {
            id: rb.id,
            name: rb.name,
            source_type: rb.source_type,
            is_draft: Boolean(rb.is_draft),
            similarity_score: 0.98,
            content_size_bytes: rb.content_size_bytes,
            updated_at: rb.updated_at,
            content_preview: rb.content.split('\n').filter(Boolean).slice(0, 3).join(' ').slice(0, 240),
            content: rb.content,
            matched_reasons: ['Exact title match'],
          };
        }

        const existingTitleTokens = tokenize(rb.name);
        const existingAllTokens = tokenize(`${rb.name} ${rb.content}`);

        const titleOverlap = [...draftTitleTokens].filter((t) => existingTitleTokens.has(t));
        const titleUnionSize = new Set([...draftTitleTokens, ...existingTitleTokens]).size;
        const titleJaccard = titleUnionSize ? titleOverlap.length / titleUnionSize : 0;
        const titleMin = Math.min(draftTitleTokens.size, existingTitleTokens.size);
        const titleContainment = titleMin ? titleOverlap.length / titleMin : 0;

        const draftTitleInExisting = draftTitleTokens.size
          ? [...draftTitleTokens].filter((t) => existingAllTokens.has(t)).length / draftTitleTokens.size
          : 0;
        const existingTitleInDraft = existingTitleTokens.size
          ? [...existingTitleTokens].filter((t) => draftAllTokens.has(t)).length / existingTitleTokens.size
          : 0;
        const titleCrossScore = 0.5 * (draftTitleInExisting + existingTitleInDraft);

        const bodyOverlap = [...draftAllTokens].filter((t) => existingAllTokens.has(t));
        const bodyUnionSize = new Set([...draftAllTokens, ...existingAllTokens]).size;
        const bodyJaccard = bodyUnionSize ? bodyOverlap.length / bodyUnionSize : 0;
        const bodyMin = Math.min(draftAllTokens.size, existingAllTokens.size);
        const bodyContainment = bodyMin ? bodyOverlap.length / bodyMin : 0;

        const score = Math.min(
          0.96,
          Number(
            (
              0.2 * titleJaccard +
              0.15 * titleContainment +
              0.3 * titleCrossScore +
              0.15 * bodyJaccard +
              0.2 * bodyContainment
            ).toFixed(3)
          )
        );

        const reasons: string[] = [];
        if (titleOverlap.length > 0) {
          reasons.push(`Title keywords overlap: ${titleOverlap.slice(0, 5).join(', ')}`);
        }
        const sharedBody = bodyOverlap.filter((t) => !titleOverlap.includes(t)).slice(0, 6);
        if (sharedBody.length > 0) {
          reasons.push(`Shared technical topics: ${sharedBody.join(', ')}`);
        }

        return {
          id: rb.id,
          name: rb.name,
          source_type: rb.source_type,
          is_draft: Boolean(rb.is_draft),
          similarity_score: score,
          content_size_bytes: rb.content_size_bytes,
          updated_at: rb.updated_at,
          content_preview: rb.content.split('\n').filter(Boolean).slice(0, 3).join(' ').slice(0, 240),
          content: rb.content,
          matched_reasons: reasons.length > 0 ? reasons : ['High content similarity'],
        };
      })
      .filter((m) => m.similarity_score >= threshold)
      .sort((a, b) => b.similarity_score - a.similarity_score)
      .slice(0, 5);

    return matches;
  };

  let appConfig: any = {
    alert_triage_config: { enabled_severities: ['P1', 'P2'] },
    deployment: 'custom',
    custom_deployment: {
      primary_llm_config: {
        llm_type: 'azure-openai',
        api_key: '',
        endpoint_url: '',
        deployment_name: '',
        api_version: '2024-02-15-preview',
      },
      secondary_llm_config: { same_as_primary: true, llm_config: {} },
      embedding_config: {
        embedding_type: 'azure-openai',
        api_key: '',
        endpoint_url: '',
        deployment_name: '',
        api_version: '2024-02-15-preview',
      },
    },
    mcp_connections: { systems: [] },
    diagnostic_mcp_servers: { servers: [] },
    external_runbook_config: {
      confluence: { enabled: false, base_url: '', username: '', api_token: '' },
    },
    code_triaging_agent: {
      enabled: false,
      base_url: '',
      timeout_seconds: 30,
      max_retries: 3,
    },
    orchestrator_agents: 2,
    chaos_system_enabled: false,
    automatic_triage: true,
    alert_grouping_enabled: true,
    default_config: true,
  };

  const buildStats = () => {
    const now = Date.now();
    const points = Array.from({ length: 8 }, (_, i) => ({
      timestamp: now - (7 - i) * 3600 * 1000,
      value: 20 + ((i * 7) % 18),
    }));
    const latencyPoints = Array.from({ length: 8 }, (_, i) => ({
      timestamp: now - (7 - i) * 3600 * 1000,
      value: Number((1.8 + ((i * 3) % 5) * 0.25).toFixed(2)),
    }));
    return {
      kpi_metrics: [
        {
          label: 'Total Alerts',
          value: String(alerts.length),
          delta: { value: 12, isPositive: false, period: 'vs last period' },
          tooltip: 'Total alerts received in the selected time range',
        },
        {
          label: 'Auto-Triaged',
          value: '100%',
          delta: { value: 8, isPositive: true, period: 'vs last period' },
          tooltip: 'Percentage of alerts triaged automatically',
        },
        {
          label: 'Avg Triage Latency',
          value: '2.4s',
          delta: { value: 15, isPositive: true, period: 'vs last period' },
          tooltip: 'Average time to complete root cause analysis',
        },
        {
          label: 'Avg Evaluation Score',
          value: '91.7%',
          delta: { value: 4, isPositive: true, period: 'vs last period' },
          tooltip: 'Average root cause accuracy evaluation score',
        },
      ],
      plots: [
        {
          title: 'Alert Severity Breakdown',
          tooltip: 'Distribution of alerts by severity level',
          plot_details: {
            plot_type: 'pie',
            data: [
              { name: 'P1 Critical', value: 67, count: alerts.filter((a) => a.severity === 'P1').length, color: '#DC2626' },
              { name: 'P2 Warning', value: 33, count: alerts.filter((a) => a.severity === 'P2').length, color: '#D97706' },
            ],
          },
        },
        {
          title: 'Triage Evaluation Score Trend',
          tooltip: 'Average triage latency over time',
          plot_details: {
            plot_type: 'line',
            color: '#3B8B63',
            average: 2.4,
            data_points: latencyPoints,
          },
        },
        {
          title: 'Alert Volume Over Time',
          tooltip: 'Number of incoming alerts over time',
          plot_details: {
            plot_type: 'line',
            color: '#037aac',
            average: 28,
            data_points: points,
          },
        },
      ],
    };
  };

  return {
    name: 'mock-backend-api',
    configureServer(server) {
      server.middlewares.use(async (req, res, next) => {
        if (!req.url || !req.url.startsWith('/v1/')) {
          return next();
        }

        const url = new URL(req.url, 'http://localhost:3000');
        const path = url.pathname.replace(/^\/v1/, '');
        const method = (req.method || 'GET').toUpperCase();

        // Auth endpoints
        if (method === 'POST' && path === '/auth/users/login') {
          const body = await readJsonBody(req);
          const email = body.email || 'admin@cloudmax.local';
          let user = users.find((u) => u.email.toLowerCase() === String(email).toLowerCase());
          if (!user) {
            user = {
              id: nextUserId++,
              email,
              username: String(email).split('@')[0] || 'sre-user',
              admin: true,
              created_at: new Date().toISOString(),
              updated_at: new Date().toISOString(),
            };
            users.push(user);
          }
          return sendJson(res, 200, {
            access_token: createMockJwt(user, 'access'),
            refresh_token: createMockJwt(user, 'refresh'),
            token_type: 'bearer',
            user_id: String(user.id),
          });
        }

        if (method === 'POST' && path === '/auth/users/register') {
          const body = await readJsonBody(req);
          const newUser: MockUser = {
            id: nextUserId++,
            email: body.email || `user${nextUserId}@cloudmax.local`,
            username: body.username || 'new-user',
            admin: false,
            created_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
          };
          users.push(newUser);
          return sendJson(res, 201, { message: 'User registered successfully', user_id: String(newUser.id) });
        }

        if (method === 'POST' && path === '/auth/users/logout') {
          return sendJson(res, 200, { message: 'Logged out' });
        }

        if (method === 'POST' && path === '/auth/users/refresh') {
          const user = users[0];
          return sendJson(res, 200, {
            access_token: createMockJwt(user, 'access'),
            refresh_token: createMockJwt(user, 'refresh'),
            token_type: 'bearer',
            user_id: String(user.id),
          });
        }

        if (method === 'PUT' && path === '/auth/users/update-password') {
          return sendJson(res, 200, { message: 'Password updated' });
        }

        // Users endpoints
        if (method === 'GET' && path === '/auth/users') {
          const page = Number(url.searchParams.get('page') || 1);
          const pageSize = Number(url.searchParams.get('page_size') || 10);
          return sendJson(res, 200, {
            users,
            pagination: { current_page: page, page_size: pageSize, total_items: users.length },
          });
        }

        const profileMatch = path.match(/^\/users\/([^/]+)\/profile$/);
        if (method === 'GET' && profileMatch) {
          const found = users.find((u) => String(u.id) === profileMatch[1]) || users[0];
          return sendJson(res, 200, {
            id: String(found.id),
            email: found.email,
            username: found.username,
            is_admin: found.admin,
            created_at: found.created_at,
            updated_at: found.updated_at,
          });
        }

        const userActionMatch = path.match(/^\/auth\/users\/([^/]+)(?:\/(make-admin|remove-admin|reset-password))?$/);
        if (userActionMatch) {
          const targetId = Number(userActionMatch[1]);
          const action = userActionMatch[2];
          const user = users.find((u) => u.id === targetId);
          if (method === 'DELETE' && !action) {
            const idx = users.findIndex((u) => u.id === targetId);
            if (idx >= 0) users.splice(idx, 1);
            return sendJson(res, 200, { message: 'Deleted' });
          }
          if (method === 'PUT' && action === 'make-admin' && user) {
            user.admin = true;
            return sendJson(res, 200, { message: 'Updated' });
          }
          if (method === 'PUT' && action === 'remove-admin' && user) {
            user.admin = false;
            return sendJson(res, 200, { message: 'Updated' });
          }
          if (method === 'PUT' && action === 'reset-password') {
            return sendJson(res, 200, { message: 'Password reset' });
          }
        }

        // Stats
        if (method === 'GET' && path === '/stats/summary') {
          return sendJson(res, 200, buildStats());
        }

        // Alerts
        if (method === 'GET' && (path === '/alerts' || path === '/alerts/all')) {
          const page = Number(url.searchParams.get('page') || 1);
          const pageSize = Number(url.searchParams.get('page_size') || 10);
          const severity = url.searchParams.get('severity');
          const ungroupedOnly = url.searchParams.get('ungrouped_only') === 'true';
          const nameContains = (url.searchParams.get('name_contains') || url.searchParams.get('search_string') || '').toLowerCase();

          let filtered = alerts.slice();
          if (ungroupedOnly) filtered = filtered.filter((a) => !a.group_id);
          if (severity) filtered = filtered.filter((a) => a.severity === severity);
          if (nameContains) filtered = filtered.filter((a) => a.name.toLowerCase().includes(nameContains));

          return sendJson(res, 200, {
            alerts: filtered,
            pagination: { current_page: page, page_size: pageSize, total_items: filtered.length },
          });
        }

        if (method === 'POST' && path === '/alerts') {
          const body = await readJsonBody(req);
          const id = String(nextAlertId++);
          const created = {
            id,
            name: body.alert_name || 'Manual Alert',
            severity: body.severity || 'P2',
            alert_status: body.alert_status || 'firing',
            description: body.description || '',
            started_at: new Date().toISOString(),
            last_updated_at: new Date().toISOString(),
            labels: body.labels || {},
            annotations: body.annotations || {},
            triage_status: body.trigger_triage ? 'success' : 'pending',
            evaluation_status: 'pending',
            fingerprint: `fp-manual-${id}`,
            alert_source: 'Manual',
            group_id: null,
          };
          alerts.unshift(created);
          return sendJson(res, 201, {
            success: true,
            message: 'Alert created',
            alert_id: id,
            triage_triggered: Boolean(body.trigger_triage),
          });
        }

        const alertDetailMatch = path.match(/^\/alerts\/([^/]+)(?:\/(triage|root-cause|evaluation))?$/);
        if (alertDetailMatch) {
          const alertId = alertDetailMatch[1];
          const sub = alertDetailMatch[2];
          const found = alerts.find((a) => a.id === alertId) || alerts[0];
          if (!sub && method === 'GET') return sendJson(res, 200, found);
          if (sub === 'triage' && method === 'GET') {
            return sendJson(res, 200, {
              alert_id: alertId,
              messages: [
                {
                  timestamp: hoursAgo(1),
                  agent_name: 'Orchestrator',
                  content: `Investigating alert "${found.name}" (${found.severity}). Consulting runbooks and observability telemetry.`,
                },
                {
                  timestamp: hoursAgo(1),
                  agent_name: 'ObservabilityAgent',
                  tool_name: 'check_service_metrics',
                  tool_args: JSON.stringify({ service: found.labels?.service || 'booking-service' }),
                  tool_response: 'Elevated error rate and latency correlated with downstream saturation.',
                },
              ],
            });
          }
          if (sub === 'triage' && (method === 'POST' || method === 'DELETE')) {
            found.triage_status = method === 'POST' ? 'success' : 'pending';
            return sendJson(res, 200, { status: found.triage_status });
          }
          if (sub === 'root-cause' && method === 'GET') {
            return sendJson(res, 200, {
              id: `rca-${alertId}`,
              alert_id: alertId,
              analysis: `### Root Cause Summary\n\nPrimary issue identified for **${found.name}**: ${found.description}\n\n### Recommended Mitigation\n1. Verify service resource limits and connection pools.\n2. Replay dead-letter queue or drain stuck workers.\n3. Confirm metrics normalize across dashboards.`,
              content: `### Root Cause Summary\n\nPrimary issue identified for **${found.name}**: ${found.description}`,
              confidence_score: 0.92,
              created_at: hoursAgo(1),
              updated_at: hoursAgo(1),
            });
          }
          if (sub === 'evaluation' && method === 'GET') {
            return sendJson(res, 200, {
              average_score_percent: found.evaluation_score ?? 90,
              reason: 'Root cause matches telemetry evidence and actionable runbook steps.',
              status: 'success',
              score_criteria_cards: [
                { title: 'Root Cause Accuracy', score_percent: 94, description: 'Correctly identified primary service fault.' },
                { title: 'Evidence Grounding', score_percent: 90, description: 'Cited metrics and logs from affected components.' },
              ],
            });
          }
        }

        // Alert Groups
        if (method === 'GET' && path === '/alert-groups') {
          const page = Number(url.searchParams.get('page') || 1);
          const pageSize = Number(url.searchParams.get('page_size') || 10);
          return sendJson(res, 200, {
            groups: alertGroups.map((g) => ({
              ...g,
              id: String(g.id),
              alert_count: g.alert_ids.length,
            })),
            pagination: { current_page: page, page_size: pageSize, total_items: alertGroups.length },
          });
        }

        if (method === 'POST' && path === '/alert-groups') {
          const body = await readJsonBody(req);
          const newGroup = {
            id: nextGroupId++,
            group_name: body.group_name || `Alert Group ${nextGroupId}`,
            alert_count: (body.alert_ids || []).length,
            severity: body.severity || 'P2',
            triage_status: 'pending',
            status: 'active',
            grouping_confidence: 1.0,
            grouping_reasoning: body.reasoning || 'Manually created alert group.',
            evaluation_score: null,
            created_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
            alert_ids: (body.alert_ids || []).map(String),
          };
          alertGroups.unshift(newGroup);
          return sendJson(res, 201, newGroup);
        }

        const groupMatch = path.match(/^\/alert-groups\/([^/]+)(?:\/(triage|triage-journey|root-cause|evaluation|add-alerts|remove-alerts))?$/);
        if (groupMatch) {
          const groupId = groupMatch[1];
          const sub = groupMatch[2];
          const group = alertGroups.find((g) => String(g.id) === groupId) || alertGroups[0];
          if (!sub && method === 'GET') {
            const memberAlerts = alerts
              .filter((a) => group.alert_ids.includes(String(a.id)))
              .map((a) => ({
                id: Number(a.id),
                alert_name: a.name,
                severity: a.severity,
                alert_source: a.alert_source || 'Grafana',
                created_at: a.started_at,
              }));
            return sendJson(res, 200, { ...group, alerts: memberAlerts });
          }
          if (!sub && method === 'DELETE') {
            const idx = alertGroups.findIndex((g) => String(g.id) === groupId);
            if (idx >= 0) alertGroups.splice(idx, 1);
            return sendJson(res, 200, { message: 'Group deleted' });
          }
          if ((sub === 'triage' || sub === 'triage-journey') && method === 'GET') {
            return sendJson(res, 200, {
              alert_id: groupId,
              messages: [
                {
                  role: 'assistant',
                  agent_name: 'GroupOrchestrator',
                  content: `Correlated ${group.alert_ids.length} alerts under "${group.group_name}".`,
                  timestamp: hoursAgo(1),
                },
              ],
            });
          }
          if (sub === 'triage' && method === 'POST') {
            group.triage_status = 'success';
            return sendJson(res, 200, { status: 'success' });
          }
          if (sub === 'root-cause' && method === 'GET') {
            return sendJson(res, 200, {
              content: `### Group Root Cause Analysis\n\n${group.grouping_reasoning}`,
            });
          }
          if (sub === 'evaluation') {
            return sendJson(res, 200, {
              average_score_percent: group.evaluation_score ?? 91,
              reason: 'Alerts accurately correlated to shared downstream root cause.',
              score_criteria_cards: [
                { title: 'Correlation Accuracy', score_percent: 93, description: 'Grouped alerts share a single upstream bottleneck.' },
              ],
            });
          }
          if (sub === 'add-alerts' && method === 'POST') {
            const body = await readJsonBody(req);
            const ids = (body.alert_ids || []).map(String);
            for (const id of ids) {
              if (!group.alert_ids.includes(id)) group.alert_ids.push(id);
            }
            return sendJson(res, 200, { message: 'Alerts added' });
          }
          if (sub === 'remove-alerts' && method === 'POST') {
            const body = await readJsonBody(req);
            const removeSet = new Set((body.alert_ids || []).map(String));
            group.alert_ids = group.alert_ids.filter((id: string) => !removeSet.has(id));
            return sendJson(res, 200, { message: 'Alerts removed' });
          }
        }

        // Runbooks
        if (method === 'POST' && path === '/runbooks/check-duplicate') {
          const body = await readJsonBody(req);
          const threshold = typeof body.threshold === 'number' ? body.threshold : 0.35;
          const includeDrafts = body.include_drafts !== false;
          const matches = findSimilarRunbooks(
            body.title || '',
            body.content || '',
            threshold,
            body.exclude_runbook_id,
            includeDrafts
          );
          const topLabel = matches[0]?.is_draft ? 'draft runbook' : 'runbook';
          return sendJson(res, 200, {
            has_duplicates: matches.length > 0,
            threshold,
            matches,
            suggestion:
              matches.length > 0
                ? `A similar ${topLabel} ('${matches[0].name}') already exists (${Math.round(matches[0].similarity_score * 100)}% match). Consider updating it instead of creating a new one.`
                : null,
          });
        }

        if (method === 'GET' && path === '/runbooks') {
          const page = Number(url.searchParams.get('page') || 1);
          const pageSize = Number(url.searchParams.get('page_size') || 10);
          const q = (url.searchParams.get('search_string') || '').toLowerCase();
          const filtered = q
            ? runbooks.filter(
                (r) =>
                  r.name.toLowerCase().includes(q) ||
                  (r.content || '').toLowerCase().includes(q)
              )
            : runbooks;
          return sendJson(res, 200, {
            runbooks: filtered,
            pagination: { current_page: page, page_size: pageSize, total_items: filtered.length },
          });
        }

        if (method === 'GET' && path === '/runbooks/drafts') {
          return sendJson(
            res,
            200,
            runbookDrafts.map((d) => ({
              ...d,
              suggested_matches: findSimilarRunbooks(d.name, d.content, 0.35, d.id),
            }))
          );
        }

        if (method === 'POST' && path === '/runbooks/drafts') {
          const body = await readJsonBody(req);
          const title = String(body.title || '').trim();
          const content = String(body.content || '').trim();
          if (!title || !content) {
            return sendJson(res, 422, { detail: 'Title and content are required' });
          }

          const matches = findSimilarRunbooks(title, content, 0.35);
          if (matches.length > 0 && !body.force_create) {
            return sendJson(res, 409, {
              detail: {
                message: `Similar runbook '${matches[0].name}' already exists. Update it instead or confirm saving as a new draft.`,
                duplicate_check: {
                  has_duplicates: true,
                  threshold: 0.35,
                  matches,
                  suggestion: `Update '${matches[0].name}' instead of creating a new runbook.`,
                },
              },
            });
          }

          const now = new Date().toISOString();
          const newDraft = {
            id: `draft-${nextDraftId++}`,
            name: title,
            created_at: now,
            updated_at: now,
            content,
            suggested_matches: matches,
          };
          runbookDrafts.unshift(newDraft);
          return sendJson(res, 201, newDraft);
        }

        if (method === 'POST' && path === '/runbooks') {
          const body = await readJsonBody(req);
          const rawText = typeof body.raw === 'string' ? body.raw : '';
          const filenameMatch = rawText.match(/filename="([^"]+)"/);
          const extractedName = filenameMatch
            ? filenameMatch[1].replace(/\.(md|txt)$/i, '')
            : `Uploaded Runbook ${nextRunbookId}`;
          const contentSplit = rawText.split(/\r?\n\r?\n/);
          const extractedContent =
            contentSplit.length >= 2
              ? contentSplit[1].split(/\r?\n------/)[0].trim()
              : `# ${extractedName}\n\nStored in local preview memory.`;

          const id = `rb-${nextRunbookId++}`;
          const newRb = {
            id,
            name: extractedName,
            source_type: 'file',
            created_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
            content_size_bytes: Buffer.byteLength(extractedContent, 'utf8'),
            content: extractedContent,
          };
          runbooks.unshift(newRb);
          return sendJson(res, 201, {
            total_files: 1,
            successful_uploads: 1,
            failed_uploads: 0,
            skipped_files: 0,
            file_results: [
              {
                filename: filenameMatch ? filenameMatch[1] : `${extractedName}.md`,
                status: 'success',
                runbook_id: id,
                runbook_name: extractedName,
              },
            ],
            summary: 'Processed 1 files: 1 successful, 0 failed, 0 skipped',
          });
        }

        if (method === 'POST' && path === '/runbooks/bulk-delete') {
          const body = await readJsonBody(req);
          const ids: string[] = body.runbook_ids || [];
          ids.forEach((id) => {
            const idx = runbooks.findIndex((r) => r.id === id);
            if (idx >= 0) runbooks.splice(idx, 1);
          });
          return sendJson(res, 200, {
            total_requested: ids.length,
            successful_deletes: ids.length,
            failed_deletes: 0,
            results: ids.map((id) => ({ runbook_id: id, runbook_title: id, status: 'success' })),
            summary: `Deleted ${ids.length} runbook(s)`,
          });
        }

        if (method === 'POST' && path === '/runbooks/validate-confluence') {
          return sendJson(res, 200, { status: 'success', user: 'confluence-preview-user' });
        }

        if (method === 'POST' && path === '/runbooks/sync-confluence') {
          return sendJson(res, 200, { status: 'queued', job_id: 'sync-mock-1', message: 'Confluence sync queued' });
        }

        const runbookMatch = path.match(/^\/runbooks\/([^/]+)(?:\/(approve|merge))?$/);
        if (runbookMatch) {
          const rbId = runbookMatch[1];
          const action = runbookMatch[2];
          const rb = runbooks.find((r) => r.id === rbId);
          const draftIdx = runbookDrafts.findIndex((d) => d.id === rbId);
          const draft = draftIdx >= 0 ? runbookDrafts[draftIdx] : undefined;

          if (!action && method === 'GET' && (rb || draft)) {
            return sendJson(res, 200, rb || draft);
          }
          if (!action && method === 'PUT' && (rb || draft)) {
            const target = rb || draft;
            const body = await readJsonBody(req);
            if (body.title) target.name = body.title;
            if (body.content !== undefined) {
              target.content = body.content;
              target.content_size_bytes = Buffer.byteLength(body.content, 'utf8');
            }
            target.updated_at = new Date().toISOString();
            return sendJson(res, 200, target);
          }
          if (!action && method === 'DELETE') {
            const idx = runbooks.findIndex((r) => r.id === rbId);
            if (idx >= 0) runbooks.splice(idx, 1);
            if (draftIdx >= 0) runbookDrafts.splice(draftIdx, 1);
            return sendJson(res, 200, { message: 'Deleted' });
          }
          if (action === 'approve' && method === 'POST' && draft) {
            runbookDrafts.splice(draftIdx, 1);
            const promoted = {
              id: `rb-${nextRunbookId++}`,
              name: draft.name,
              source_type: 'ai_generated',
              created_at: draft.created_at,
              updated_at: new Date().toISOString(),
              content_size_bytes: Buffer.byteLength(draft.content, 'utf8'),
              content: draft.content,
            };
            runbooks.unshift(promoted);
            return sendJson(res, 200, promoted);
          }
          if (action === 'merge' && method === 'POST') {
            const body = await readJsonBody(req);
            const target =
              runbooks.find((r) => r.id === body.target_runbook_id) ||
              runbookDrafts.find((d) => d.id === body.target_runbook_id);
            if (!target) {
              return sendJson(res, 404, { detail: 'Target runbook not found' });
            }
            const incomingContent = body.content !== undefined ? String(body.content) : draft?.content || '';
            if (body.mode === 'replace') {
              target.content = incomingContent;
            } else {
              target.content = `${target.content.trimEnd()}\n\n---\n\n${incomingContent.trimStart()}`;
            }
            if (body.title && String(body.title).trim()) {
              target.name = String(body.title).trim();
            }
            target.content_size_bytes = Buffer.byteLength(target.content, 'utf8');
            target.updated_at = new Date().toISOString();
            if (draftIdx >= 0 && runbookDrafts[draftIdx].id !== target.id) {
              runbookDrafts.splice(draftIdx, 1);
            }
            return sendJson(res, 200, target);
          }
        }

        // Config
        if (path === '/config') {
          if (method === 'GET') return sendJson(res, 200, appConfig);
          if (method === 'POST' || method === 'PUT') {
            const body = await readJsonBody(req);
            appConfig = { ...appConfig, ...body, default_config: false };
            return sendJson(res, 200, appConfig);
          }
        }

        if (method === 'POST' && path === '/config/test-connection') {
          return sendJson(res, 200, { success: true, message: 'Connection test simulated in preview mode' });
        }

        return sendJson(res, 200, {});
      });
    },
  };
}
