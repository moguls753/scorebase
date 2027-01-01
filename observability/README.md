# ScoreBase metrics

The four [Kamal accessories](../config/deploy.yml) run on the same host as Rails. Only Grafana has a TLS proxy route. Prometheus scrapes the two internal exporters by their Kamal service names, never the web application. Normal application deployments do not update accessories. Docker restarts them unless explicitly stopped.

The shared `kamal` network is a trust boundary. Prometheus and the exporters publish no host ports, but any container on that network can reach their HTTP endpoints without authentication.

Web and job workers send StatsD datagrams to `SCOREBASE_STATSD_SOCKET` (unset disables metrics). Only the exporter manages the shared socket directory. Rails mounts it read-only and can send to a replacement socket without restarting. No DNS or published StatsD port is needed.

Grafana reads its initial admin password from a nonempty host secret file readable by UID 472. Changing the file does not reset an existing login. Grafana and Prometheus each need exclusive access to their persistent volume. Prometheus keeps up to 30 days or 2 GB of blocks, whichever comes first; allow extra space for the WAL, head and compaction.

## What the dashboard measures

- Each enabled Rails process sends at most one nonblocking Unix datagram per controller action or job attempt. All workers feed the same exporter. No buffers or retries in Rails: congestion, downtime and restarts can lose observations. Exporter availability is not application health. Rates require multiple scrapes and can miss the first event in a new series.
- Controller time excludes upstream waiting, middleware and response transfer. Health checks are skipped. `search` uses the catalogue's query/filter decision, `detail` covers score detail actions, `smart_search` covers its controller, and `hub` covers hub actions. The remaining actions are `other`. The status is Rails' action status, including mapped exceptions.
- Estimated queue time runs from `X-Request-Start` (`t=` plus 13 Unix milliseconds digits) to the first Rails middleware. It includes proxy and socket waits, not just Puma's internal queue. Only completed, instrumented actions report it, in the same datagram as controller time. Missing, malformed, future and over-120-second samples are omitted. Kamal Proxy and Thruster preserve supplied headers: strip client-supplied `X-Request-Start` upstream of them for trustworthy timing. Never use this hint for access control.
- Puma's cluster master samples worker reports every five seconds. Busy threads are occupied slots, excluding pending work. Backlog counts only Puma's internal queues. Gauges expire if reports stop; partial or stale worker snapshots are skipped. The StatsD scrape interval is ten seconds, so short spikes can be missed. Requests/s counts completed controller actions, not arrivals. Compare the three panels with host CPU and memory; a quiet backlog alone does not rule out delays upstream.
- Prefetch headers take precedence. `likely_bot` is a cheap hint from absent/short agents and common crawler markers in the first 256 bytes. `unmarked` does not mean human. No request values or job arguments are sent.
- Job duration covers `perform.active_job`, not queue wait. `failed` means an exception escaped or a callback aborted; handled retries and discards can return normally. Queues outside the fixed list are grouped as `other`.

## Slow hubs and catalogue searches

Controller times over 1,000 ms after rounding (the dashboard's `> 1 s` boundary) also increment `scorebase_slow_requests_total` in the same datagram. This is a subset of the request histogram, not additional requests. It combines all traffic and statuses.

- `page="hub"`: `kind` is the Rails action, or `other` for actions outside the allowlist.
- `page="search"`: `q_instrument` means both are nonblank, even with other filters. `q_only` means a nonblank query without any active catalogue filter. All other catalogue searches are `other`.
- `pagination="later"` means the requested page number is greater than one; otherwise `first`. This does not imply the page existed or the action paginated results.

```promql
sum by (page, kind, pagination) (increase(scorebase_slow_requests_total[1h]))
```

`increase` estimates changes between scrapes. It needs at least two samples and misses events already in the first sample of a new series. For sparse cases, inspect `scorebase_slow_requests_total` directly for cumulative counts since exporter start, not hourly totals. A missing series is not proof of zero events.
