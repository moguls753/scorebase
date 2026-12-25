# ScoreBase metrics

The four [Kamal accessories](../config/deploy.yml) run on the same host as Rails. Only Grafana has a TLS proxy route. Prometheus scrapes the two internal exporters by their Kamal service names, never the web application. Normal application deployments do not update accessories. Docker restarts them unless explicitly stopped.

The shared `kamal` network is a trust boundary. Prometheus and the exporters publish no host ports, but any container on that network can reach their HTTP endpoints without authentication.

Web and job workers send StatsD datagrams to `SCOREBASE_STATSD_SOCKET` (unset disables metrics). Only the exporter manages the shared socket directory. Rails mounts it read-only and can send to a replacement socket without restarting. No DNS or published StatsD port is needed.

Grafana reads its initial admin password from a nonempty host secret file readable by UID 472. Changing the file does not reset an existing login. Grafana and Prometheus each need exclusive access to their persistent volume. Prometheus keeps up to 30 days or 2 GB of blocks, whichever comes first; allow extra space for the WAL, head and compaction.

## What the dashboard measures

- Each enabled Rails process sends at most one nonblocking Unix datagram per controller action or job attempt. All workers feed the same exporter. No buffers or retries in Rails: congestion, downtime and restarts can lose observations. Exporter availability is not application health. Rates require multiple scrapes and can miss the first event in a new series.
- Controller time excludes upstream waiting, middleware and response transfer. Health checks are skipped. `search` uses the catalogue's query/filter decision, `detail` covers score detail actions, `smart_search` covers its controller, and `hub` covers hub actions. The remaining actions are `other`. The status is Rails' action status, including mapped exceptions.
- Prefetch headers take precedence. `likely_bot` is a cheap hint from absent/short agents and common crawler markers in the first 256 bytes. `unmarked` does not mean human. No request values or job arguments are sent.
- Job duration covers `perform.active_job`, not queue wait. `failed` means an exception escaped or a callback aborted; handled retries and discards can return normally. Queues outside the fixed list are grouped as `other`.
