# Health Exporter — ingest server

Django + DRF endpoint that receives NDJSON batches from the iOS app and stores
them in Postgres. Runs on `alena-server` behind nginx, reachable over Tailscale.

    https://alena-server.tail03bec9.ts.net/v1/health/batches

---

## Deploy

```bash
./deploy.sh                 # push, test in the image, build, migrate, reload nginx, verify
./deploy.sh user lionel     # create a login the app can sign in with
./deploy.sh token my-phone  # mint a bearer token directly (shown once)
./deploy.sh pin             # certificate fingerprint (only needed if self-signed)
./deploy.sh rotate-cert     # reissue the TLS keypair (changes the pin)
./deploy.sh backup          # run a database backup now
./deploy.sh backup-verify   # restore the newest backup into a scratch DB
./deploy.sh backup-pull     # copy backups off the server (~/health-backups)
./deploy.sh offsite <repo>  # nightly restic copy to another machine
./deploy.sh status          # container + endpoint health
./deploy.sh logs            # tail application logs
```

Everything is idempotent, so re-running is the normal way to ship a change.
Secrets and the TLS keypair are generated on the server on the first deploy and
never regenerated — redeploying does not rotate the pin or invalidate tokens.

The script refuses to reload nginx if the config doesn't validate, and removes
its own site first. This host already serves another app on 443; a bad reload
would take that down too.

**Nothing goes live until the tests pass in the new image.** Straight after the
code is synced, the deploy builds the image under a separate `:candidate` tag
and runs the whole suite inside it with networking switched off. A failed build
or a failed test stops the deploy there: the dashboard files, nginx, the running
container and the database are all still the previous version. The suite runs
on SQLite, so this gate checks the image's Python and locked dependencies, not
Postgres — see [Development](#development) for running it against the real
database.

### Dependencies

`requirements.txt` holds the ranges the code is written against;
`requirements.lock` is what the image installs — every package pinned, with
hashes, so pip refuses anything that is not byte-for-byte what was locked and
two builds of the same commit run the same code. To take an update, or after
editing `requirements.txt`, regenerate the lock and deploy; the deploy's test
step is what proves the new versions work:

```bash
uv pip compile requirements.txt --universal --python-version 3.12 --generate-hashes -o requirements.lock
```

`--python-version` must match the `FROM` line in the Dockerfile.

### First-time setup

```bash
./deploy.sh
./deploy.sh user lionel     # prompts for a password
```

Then in the app: **Settings → Account → Sign In**. The URL is pre-filled for
this server, and the certificate field stays empty — the tailnet issues a real
certificate, so ordinary system-trust validation applies. Signing in exchanges
the password for a bearer token, which is stored in the Keychain — the password
itself is never written to the device. Then turn on *Upload automatically*;
**Test Connection** confirms the URL, the TLS chain, and the token before any
health data moves.

`./deploy.sh token <label>` still works if you'd rather paste a token directly;
those tokens simply have no owner attached.

### Authentication

| | |
|---|---|
| `POST /v1/auth/login` | `{username, password, device_label?}` → `{token, label, username}` |
| `POST /v1/auth/logout` | Revokes the token that made the request |

A **fresh token is minted per sign-in** rather than returning an existing one —
only the digest is stored, so there is nothing to return, and each device gets a
token that can be revoked on its own. Signing out revokes server-side, so a copy
of the token left anywhere else stops working too.

Login is **throttled to 10/min per IP** (`LOGIN_RATE_LIMIT` in `.env`). It is
the only API endpoint that accepts a password, and therefore the only one worth
guessing at. Ingest is deliberately *not* throttled: the phone legitimately
drains a backlog of batches back to back.

The Django admin's login form takes the same passwords but is Django's own view,
outside that throttle, so the proxy limits it instead: `POST
/health-app/admin/login/` gets six quick attempts per client, then one every
twelve seconds, and a 429 past that. alena-gateway does this in production;
[deploy/nginx-health.conf](deploy/nginx-health.conf) does the same where the
gateway is absent.

The throttle counter lives in a **database-backed cache**, not Django's default
`LocMemCache` — that one is per-process, so with two gunicorn workers a 10/min
limit silently becomes 20/min and resets whenever a worker recycles.

---

## Ports

Everything this project binds is on **loopback only** — nothing here is reachable
from another machine without something in front of it. Both mappings live in
[docker-compose.yml](docker-compose.yml).

| Host | Container | What |
|------|-----------|------|
| `127.0.0.1:8081` | `8000` | Django under gunicorn. The one upstream a proxy needs. |
| `127.0.0.1:5432` | `5432` | Postgres. Not for a proxy — see below. |

`GET /healthz` on 8081 answers `{"status":"ok","schema_version":1}` without
authentication, and is what the container healthcheck and `deploy.sh verify`
both use.

**The dashboard is not a port.** It is a static build on disk at
`/var/www/health-dashboard`, served straight from the filesystem. Anything
fronting this needs a file route for it, not an upstream — mounted at
`/health-app/`, matching `base` in `dashboard/vite.config.js`.

The `127.0.0.1` prefixes are the entire point. A bare `"5432:5432"` binds
`0.0.0.0`, which on a host with a VPN interface means every machine on the
network can reach the health database directly. Bound this way, the only route
in is an SSH tunnel, which reuses the access control already governing the host
instead of inventing a second one. The same reasoning applies to 8081: it speaks
plaintext HTTP, so publishing it would put an unencrypted copy of the endpoint
on the network.

### What is in front of this today

On `alena-server`, an `alena-gateway` nginx vhost owns the origin: `tailscale
serve` terminates TLS and hands it every request on loopback, and it routes
`/v1/` and `/healthz` here at the origin root, `/health-app/admin/` and
`/health-app/static/` under the service prefix, and `/health-app/` from disk for
the dashboard.

Only `/v1/` and `/healthz` are left at the root, and only because they have to
be: the first is compiled into shipped iOS builds, and the second is what the
deploy verifies against. `/admin/` and `/static/` used to sit there too. Both
looked shared and neither was — they were this app's, and the second Django app
on the origin would have collided with both.

`/v1` deliberately stays at the **origin root** rather than moving under the
prefix. Shipped iOS builds have `/v1/health/batches` compiled in, and Django
would need `FORCE_SCRIPT_NAME` to live under a prefix — which applies to the
whole instance, so the admin could not have one without the ingest endpoint
having one too.

### Mounting the admin on a path

The admin lives at **`/health-app/admin/`**, so it does not collide with the
admin of every other Django app sharing the origin. `/v1` cannot move with it —
shipped iOS builds have it compiled in — and `FORCE_SCRIPT_NAME` is
instance-wide, so it cannot prefix one without the other.

`ForwardedPrefixMiddleware` resolves that by making the prefix a property of the
request. The gateway strips it and names it in a header; Django turns that into
a per-request `SCRIPT_NAME`, and the same instance generates prefixed URLs for
the admin and unprefixed ones for `/v1`:

```nginx
location ^~ /health-app/admin/ {
    include snippets/alena-gateway-proxy.conf;
    proxy_pass http://127.0.0.1:8081/admin/;   # trailing slash strips the prefix
    proxy_set_header X-Forwarded-Prefix /health-app;
    proxy_read_timeout 120s;
}
location = /health-app/admin { return 301 /health-app/admin/; }
```

Two things about that header. It is only honoured if it names a prefix in
`DJANGO_FORWARDED_PREFIXES` (default `/health-app`) — anyone can send it, and an
unchecked value would let a caller choose the `action` on the admin's own login
form.

`/health-app/static/` is the same idea with the opposite plumbing, and the
difference is worth understanding before touching either. The admin's prefix is
**stripped** and re-declared in a header. Static's prefix is **passed through
untouched**: `STATIC_URL` is `/health-app/static/`, WhiteNoise matches the
request path against exactly that, and it only strips a prefix of its own when
`FORCE_SCRIPT_NAME` is set — which this app does not use. Strip it at the proxy
and every admin stylesheet 404s.

```nginx
location ^~ /health-app/static/ {
    include snippets/alena-gateway-proxy.conf;
    proxy_pass http://127.0.0.1:8081;        # no trailing slash: keep the prefix
    proxy_read_timeout 60s;
}
```

`STATIC_URL` is also absolute rather than relative. A relative value is what
Django would prefix for you, through the script prefix — but the staticfiles
storage reads it once when first instantiated, so with the prefix varying per
request, whichever request was in flight at that moment would decide what every
static URL looked like for the life of the worker. `DJANGO_STATIC_URL`
overrides it.

`deploy.sh` therefore does not install its own vhost when it finds that gateway;
both would claim 443. Set `HEALTH_MANAGE_NGINX=1` to own the vhost again, which
is only right on a host where the gateway is absent —
[deploy/nginx-health.conf](deploy/nginx-health.conf) is that standalone
fallback, and a worked example of everything below.

### Putting a proxy in front

Four things this app needs that a bare `proxy_pass http://127.0.0.1:8081` will
not give you. All four are load-bearing — each one is here because its absence
broke something.

- **`client_max_body_size 64m`.** Not a round number picked for comfort — it
  matches `MAX_BATCH_BYTES` in `ingest/service.py`, the limit the app itself
  enforces. A first sync ships 5,000 records in one POST, and nginx's 1 MB
  default rejects it with a 413 the app reports as a failed upload.
- **Read and send timeouts of 900s**, matching gunicorn's. The 60s default cuts
  off large batches mid-commit and streamed CSV exports mid-flight.
- **`X-Forwarded-For` set to the real peer — overwrite, do not append.** With
  `$proxy_add_x_forwarded_for` the caller's own value stays first, and DRF reads
  the first entry: one spoofed header bought a fresh rate-limit bucket and the
  login throttle became decorative. `NUM_PROXIES` must match however many
  proxies actually sit in the chain.
- **No temp-file buffering on responses** (`proxy_max_temp_file_size 0`).
  Exports stream deliberately; buffering holds hundreds of megabytes before the
  client sees a byte. The view also sends `X-Accel-Buffering: no`.

Also set `X-Forwarded-Proto https`, or Django builds `http://` URLs behind a
TLS terminator.

**Mounting it somewhere other than the root works.** The app joins every route
onto whatever path its base URL carries — `SinkConfiguration.basePath` — so a
Server URL of `https://host/some-prefix` reaches `/some-prefix/v1/health/batches`
and every sibling. Strip the prefix before proxying; Django's URLconf does not
know about it and does not need to.

---

## Why the endpoint looks like this

**Upsert on `id`, always.** Sample UUIDs are stable across reads, so a retry of
a request that already landed is free. That is the common case after a network
blip, not an edge case.

**`id` is a string, not a UUID.** Daily rollups use `stat:<slug>:<yyyy-mm-dd>`
so re-sending a day corrects it in place. A UUID column would reject them.

**Duplicate `Idempotency-Key` replays the original response.** The stored
response body is returned verbatim with `duplicate: true`.

**A batch still in flight gets 503, not 409.** The client treats 409 as "safely
stored, archive it". Saying that while the outcome is unknown would let it
delete the only other copy.

**One corrupt line is skipped, not fatal.** Any non-retryable 4xx parks a batch
on the phone permanently, so a single bad line must not cost the other 4,999
records. A body that is *mostly* unreadable — more than 5 bad records and over
10% of them — is still rejected outright.

**Deletion is one-way.** `deleted_at` is excluded from the upsert, so re-sending
an old batch cannot resurrect a record that HealthKit has since tombstoned.
Tombstones for records that were never received are stored anyway: a sample can
be deleted before the first sync ever shipped it.

### Status codes

| Code | Meaning | Client behaviour |
|---|---|---|
| 200 | Stored (or duplicate replay) | Archive the batch |
| 400 | Malformed body, bad header, unsupported schema | **Park permanently** |
| 401 | Missing, invalid, or revoked token | Park permanently |
| 413 | Body over 64 MB | Park permanently |
| 429, 5xx | Try again later | Retry with backoff |

---

## Endpoints

The full reference, with request shapes and every filter, is
**[docs/API.md](../docs/API.md)**. What follows is the map.

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/health-app/` | session | Vue analytics dashboard (static; `/dashboard/` redirects here) |
| GET | `/v1/analytics/overview` | session/bearer | KPIs + headline charts |
| GET | `/v1/analytics/metrics` | session/bearer | Metric catalog |
| GET | `/v1/analytics/series` | session/bearer | Daily series for one metric |
| GET | `/v1/export/records.csv` | session/bearer | Streaming CSV export |
| GET | `/v1/analysis/snapshot` | session/bearer | Baselines, trends, coverage — no model |
| GET | `/v1/analysis/trend` | session/bearer | One metric: moving averages, slope |
| GET | `/v1/analysis/quality` | session/bearer | Data-quality report per metric |
| GET | `/v1/analysis/sleep` | session/bearer | Duration, bedtime, consistency |
| GET | `/v1/analysis/nutrition` | session/bearer | Logged intake, days logged, energy balance |
| GET | `/v1/analysis/anomalies` | session/bearer | Sustained shifts from personal baseline |
| GET | `/v1/analysis/correlations` | session/bearer | Pre-registered pairs, Holm-corrected |
| GET | `/v1/analysis/patterns` | session/bearer | Weekend and weekday rhythms |
| GET/POST | `/v1/analysis/goals` | session/bearer | Targets and measured progress |
| GET | `/v1/insights/status` | session/bearer | Where summaries are processed |
| POST | `/v1/insights/ask` | session/bearer | Ask a question (runs the model) |
| POST | `/v1/insights/weekly` | session/bearer | Weekly review |
| DELETE | `/v1/insights/history` | session | Delete every stored question (reading moved to `/v1/chat/messages`) |
| GET/POST | `/v1/chat/projects` | session/bearer | Folders of chats, and their standing context |
| GET/PATCH/DELETE | `/v1/chat/projects/<id>` | session/bearer | Rename, re-instruct, delete (chats survive) |
| GET/POST | `/v1/chat/sessions` | session/bearer | The sidebar's list; start a chat |
| GET/PATCH/DELETE | `/v1/chat/sessions/<uuid>` | session/bearer | One transcript; rename, file, delete |
| POST | `/v1/chat/sessions/<uuid>/compact` | session/bearer | Fold older turns into a summary (runs the model) |
| GET | `/v1/chat/sessions/<uuid>/export.md\|.json` | session/bearer | One conversation as a file |
| GET | `/v1/chat/messages` | session/bearer | Flat message export, filterable and paginated |
| POST | `/v1/chat/messages/<id>/feedback` | session/bearer | Rate one answer, and say why |
| GET | `/v1/chat/feedback` | session/bearer | Ratings grouped by model and prompt version |
| POST | `/v1/health/batches` | Bearer | Ingest an NDJSON batch |
| GET | `/v1/health/ping` | Bearer | Cheap probe — powers Test Connection |
| GET | `/v1/health/stats` | Bearer | Per-device counts, top metrics |
| GET | `/healthz` | none | Liveness, touches the database |
| — | `/health-app/admin/` | session | Browse records, revoke tokens |

`gzip` request bodies are accepted (`Content-Encoding: gzip`) even though the
current client uploads uncompressed.

### Reconciliation — the one contract to get right

`GET /v1/health/coverage` exists so a server that has silently lost data gets it
re-sent. The client compares it against its own anchors and, on a mismatch,
**clears the anchor and re-reads that type's entire history**. That is expensive
and user-visible, so a false positive is not a cosmetic bug — and both ways it can
go wrong have happened here:

**Compare the same slug.** The client asks about the slug its records were
*uploaded* under, which is not always the one derived from the HealthKit
identifier: workouts ship as `workout`, not `hk_workout_type_identifier`. Asked
about the derived slug, the server — holding all 126 of them — answered nothing,
and the client concluded every workout had been lost and re-uploaded the lot on
every launch. Both sides now ask `Normalizer.uploadSlug(for:)`.

**Compare the same instant.** The client's high-water mark is an **end** date.
For a sample that spans a period the two ends differ by the length of that period
— Apple's walking steadiness covers exactly seven days, a low-cardio-fitness event
up to eighty-one — so comparing an end against `latest_sample_at` (a *start*) put
both permanently outside the 24-hour tolerance and rewound them every launch, on
data that was never missing. Coverage therefore reports **both**:

| Field | Meaning |
|---|---|
| `latest_sample_at` | `Max(start)` of the newest sample |
| `latest_sample_end` | `Max(end)` — what an anchor's `lastSampleEnd` is comparable with |
| `count` | Live rows, tombstones excluded |

A client too old to know about `latest_sample_end` gets **no date check at all**
rather than the wrong one: the count check still catches real loss, and re-reading
years of history to repair data that was never lost is the more expensive mistake.

Two further rules this endpoint depends on: it is **never capped** (a metric
absent from the list means "absent from the server" to the client, so slicing to
the top 60 for display would rewind everything beyond it), and **tombstoned rows
are excluded**, so a deleted sample cannot hold the high-water mark above what the
server would actually serve back.

For an admin login:

```bash
ssh alena-tailscale 'cd health-server && docker compose run --rm web python manage.py createsuperuser'
```

---

## Backups

`deploy.sh` installs a nightly `cron.d` job at 03:20 that dumps the database to
`/var/backups/health/`, gzipped, with 30-day retention. The dump is written to a
`.partial` file and renamed only on success, then integrity-checked with
`gzip -t` — an interrupted run leaving a truncated file that *looks* like a
backup is how you discover you have none. Retention runs after the new backup
succeeds, so a failing run never prunes the last good copy.

Dumps are encrypted with gpg (AES-256, symmetric) before they touch the disk.
Be precise about what that buys, because the passphrase lives in `.env` on the
same machine:

- **Protected:** copies pulled to a laptop, backup media, and anyone who ends up
  with the files but not the `.env` — most of the realistic ways a dump escapes.
- **Not protected:** someone who already has root on the server.

```bash
./deploy.sh backup-key      # print the passphrase — save it OFF this machine
```

That last point is not optional. The passphrase sits on the server it protects,
so if the machine dies you have encrypted backups and no way to open them, which
is the same as having none.

```bash
./deploy.sh backup-verify   # restores the newest dump into a scratch database
./deploy.sh backup-pull     # copies them to ~/health-backups
```

**A backup nobody has restored is a hypothesis.** `backup-verify` loads the
newest dump into a throwaway database, counts rows, and drops it. Verified at
1,285,705 records.

A backup on the same disk as the database only survives mistakes, not a dead
drive. `backup-pull` copies the dumps to your laptop by hand; the off-host
repository below does it every night without anyone remembering to.

### Off-host copies (restic)

```bash
./deploy.sh offsite sftp:user@host:/path   # set up, or change the destination
./deploy.sh offsite key                    # print the repository password — save it OFF the server
./deploy.sh offsite                        # repository and newest snapshots
./deploy.sh offsite check                  # read back 5% of the repository
./deploy.sh offsite off                    # stop sending (leaves the repository alone)
```

The destination is any always-on machine on the tailnet that accepts SFTP. Setup
installs restic, generates a dedicated SSH key on the server and — the first time
— prints its public half with a `restrict` prefix to paste into that machine's
`authorized_keys`; run the same command again afterwards. It then initialises the
repository (or opens an existing one with the stored password) and runs a first
backup.

From then on the nightly job, after the local dump has been written and
verified, streams that same dump — decrypted, uncompressed — into
`restic backup --stdin`:

- **restic encrypts it** with the repository password before it leaves the
  server, so the backup machine only ever holds ciphertext.
- **Plain SQL deduplicates.** Consecutive dumps of a database that mostly grows
  are mostly the same bytes, so a night costs roughly what changed rather than
  the dump's full size. A `.gpg` file would cost its full size every night.
- **Retention** is 14 daily, 8 weekly and 24 monthly snapshots, pruned on
  Sundays, when a rotating tenth of the stored data is also read back with
  `restic check` — the whole repository is re-read every ten weeks.
- **A failure never touches the local backup**, which has already succeeded. It
  is logged to `/var/log/health-backup.log` as `OFFSITE FAILED`, pushed to the
  alert webhook if one is configured (`./deploy.sh alerts`), and the job exits 2.

Two secrets now matter, and both live only in `.env` on the server they protect:
`BACKUP_PASSPHRASE` (`./deploy.sh backup-key`) and `RESTIC_PASSWORD`
(`./deploy.sh offsite key`). **Save both somewhere else.** Without the restic
password the repository is unreadable, which is the same as not having it.

To restore from the repository, on the server or any machine with restic and
the password:

```bash
health-restic snapshots
health-restic dump latest health.sql | docker compose exec -T db psql -U health -d health
```

---

## Dashboard

`https://alena-server.tail03bec9.ts.net/health-app/` — Vue 3 + Vite, built by
`./deploy.sh` and served as static files by nginx. Sign in with the same account
the app uses (`./deploy.sh user <name>`). It was at `/dashboard/` until the
gateway took over routing; that path still redirects here.

The mount lives in two places that have to agree: `base` in
`dashboard/vite.config.js`, and whichever nginx serves the files. The build
bakes its prefix into every asset URL, so a mismatch gives you the shell and two
404s. Its API calls are deliberately *not* prefixed — they stay root-absolute on
`/v1/`, the same routes the iOS app uses. See [Ports](#ports).

**It installs as an app (PWA).** In Chrome or Edge, use the install icon in the
address bar; in Safari, File → Add to Dock. It opens in its own window, and only
works while the machine is on the tailnet. `public/manifest.json` (named `.json`
because the gateway's nginx has no MIME type for `.webmanifest`) and
`public/sw.js` are copied into the build as they are. The service worker caches
an allowlist only: the page, `assets/*`, the icons, favicon and manifest.
Anything else (`/v1/`, `/admin/`, `/static/`, and any percent-encoded spelling of
them) is never intercepted or cached, so no health data is written to disk; a
response is stored only if it is a non-redirected, same-origin 200 for the URL
asked (the shell must be HTML). The build writes `precache.json` (hashed assets
plus `public/` files), which the worker fetches on install, so even a first
visit opens fully offline. Pages are fetched network-first, so a deploy shows up
on the next open, and cache writes are held open with `event.waitUntil`. Bump
`VERSION` in `sw.js` only if you need to throw away every installed copy's
cache (it is `v2` since the allowlist change). `npm test` in `dashboard/`
runs the worker's tests with Node's built-in runner. Icons are rendered
from `favicon.svg`; the maskable and apple-touch ones drop its rounded corners,
because the platform applies its own mask.

Five views: **Overview** (KPI tiles and headline charts), **Insights** (chats
down the left, the conversation in the middle, the measured week on the right),
**Explore** (any metric, any valid aggregation), **Export** (pick metrics and a
range, see the row count, download CSV) and **Settings** (goals, where
processing happens, retention).

### Don't sum raw samples

iPhone and Apple Watch both write step counts for the same walk, so summing raw
`quantity` records inflates every cumulative total. On this data that is **~1.9×
and as much as 3.5×** — one day reads 31,756 steps raw against Apple's 9,008.

HealthKit's statistics queries deduplicate across sources, and the app ships
those as `kind=statistic` rows. Those win wherever they exist. But the app only
re-emits a rolling window (`statisticsLookbackDays`, 7 by default), so older days
have no rollup and can only be estimated from raw samples — those are summed,
**flagged `may_double_count`, and labelled "≈ estimated"** in the UI rather than
presented as fact. Raising the lookback in the app's Settings backfills
authoritative rollups for more days.

Averages, minima and maxima are unaffected; only sums can be inflated this way.

**Sleep is computed separately.** A sleep record's `value` is a category code
(1 = asleepUnspecified), so averaging it is meaningless — the duration lives in
`extra.duration_seconds`. Nights are bucketed by wake time, and `inBed`
intervals are excluded because they overlap the asleep ones.

### Charts

Hand-rolled SVG rather than a chart library, to hold the mark specs exactly:
2px lines, ≤24px bars with a 4px rounded data-end square at the baseline, 2px
surface gaps, hairline solid gridlines, selective direct labels (endpoint and
extreme only), and a crosshair tooltip. Every chart has a **table view**, so no
value is reachable by colour or hover alone. The categorical palette was checked
with the dataviz validator in both light and dark modes.

---

## Security

- **Tokens are stored as SHA-256 digests.** The raw value is shown once at
  creation and is unrecoverable — a database dump yields nothing usable.
- **Postgres is bound to loopback, not published.** `127.0.0.1:5432:5432`, so
  the only route in from elsewhere is an SSH tunnel; a bare `5432:5432` would
  bind `0.0.0.0` and expose the health database to the whole tailnet. See
  [Ports](#ports).
- **Login is rate-limited per real client IP.** `NUM_PROXIES=1` plus nginx
  overwriting `X-Forwarded-For` — with nginx *appending* and DRF reading the
  first entry, one spoofed header bought a fresh bucket and the limit was
  decorative. Analytics reads (240/min) and exports (12/min) are throttled too,
  using `SimpleRateThrottle`: `ScopedRateThrottle` reads `throttle_scope` off
  the view and silently allows everything without it.
- **gunicorn binds 127.0.0.1 only.** nginx terminates TLS; without this there
  would be an unencrypted copy of the endpoint on the tailnet.
- **The certificate is self-signed and pinned by the app.** Tailscale refused a
  Let's Encrypt certificate for this tailnet (`HTTPS Certificates` is off in the
  admin console), and installing a CA profile on the phone would make it trust
  that CA for every site. Pinning one certificate is narrower and stronger.
- **The keypair is ECDSA P-256, not RSA.** This is a size constraint, not a
  cryptographic preference. The certificate travels inside the TLS handshake,
  and the tailnet MTU is 1280 bytes; an RSA-4096 certificate is 1431 bytes on
  its own, so the handshake could not fit in one packet and failed with "An SSL
  error has occurred" on relayed paths — a phone on cellular, not a laptop on
  the same LAN. P-256 brings it to 522 bytes and is comparable in strength to
  RSA-3072.

Rotating the certificate changes the pin. `SinkConfiguration.supersededPins` in
the app carries old pins forward automatically, because the persisted settings
value otherwise wins over the new default and strands the install.

**The app needs an ATS exception for this host, not just the pin.** iOS rejects
an untrusted certificate with `-1200` before the `URLSession` delegate runs, so
pinning alone never gets a chance; `HealthExporter/App/Info.plist` names this
hostname under `NSExceptionDomains`. If you change `SERVER_NAME`, change it
there too. The iOS Simulator does not enforce this and will connect regardless —
transport changes have to be tested on a device.

If you later enable HTTPS certificates for the tailnet, switch to a real
certificate with `tailscale cert`, point nginx at it, and clear the pin field in
the app — an empty pin falls back to normal system validation.

---

## Development

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.lock
DJANGO_SECRET_KEY=dev POSTGRES_PASSWORD=dev \
  .venv/bin/python manage.py test tests --settings=healthserver.settings_test
```

A local venv may be a different Python from the image's 3.12, so a pass here is
a quick check, not the gate — the deploy re-runs the suite inside the image
before anything ships. The suite runs on SQLite so it needs no database server;
the ingest path uses `ON CONFLICT DO UPDATE`, which both engines support.

The analysis tests are worth reading before changing that layer, because most of
them assert a *refusal* rather than a calculation — any statistics library can
compute a 7-day mean, and the value here is that it declines to compute one from
two days of data. `test_correlations.py` goes furthest: it feeds the engine data
with a known answer and checks it does not overclaim — independent noise must
return nothing, a planted relationship must come back with the right sign, a thin
overlap must be refused, and one marginal hit among fourteen questions must not
survive correction.

To exercise the real thing:

```bash
ssh alena-tailscale 'cd health-server && docker compose run --rm web python manage.py test tests'
```

### Layout

```
server/
├── deploy.sh              Deployment (build, cert, nginx, migrate, verify)
├── deploy/nginx-health.conf
├── docker-compose.yml     Postgres + gunicorn
├── healthserver/          Django project settings
├── ingest/
│   ├── models.py          Device, ApiToken, Batch, Record, Goal, ChatProject,
│   │                      ChatSession, InsightTurn
│   ├── ndjson.py          Streaming line reader
│   ├── service.py         Batch → rows, upsert, tombstones
│   ├── auth.py            Bearer token authentication
│   ├── parsers.py         Hands DRF the raw stream
│   ├── views.py           Endpoints and status-code policy
│   ├── analytics.py       Dashboard aggregation (rollups over raw sums)
│   ├── health_analysis.py Baselines, trends, coverage grading
│   ├── nutrition.py       Nutrient units, and logged vs unlogged days
│   ├── correlations.py    Pre-registered pairs, Spearman, Holm correction
│   ├── patterns.py        Weekend and weekday rhythms
│   ├── safety.py          Rule-based escalation, before and after the model
│   ├── insight_views.py   /v1/analysis/* and /v1/insights/*
│   ├── chat_views.py      /v1/chat/* — conversations, projects, message export
│   └── llm/
│       ├── client.py      OpenAI-compatible chat over the tailnet
│       ├── tools.py       The read-only tools the model may call
│       ├── prompts.py     System prompt and the structured answer schema
│       └── service.py     snapshot → safety → tools → answer → safety
└── tests/                 Contract, analysis, and safety tests
```

---

## Insights

```
HealthKit → validated storage → deterministic summaries → controlled LLM → cautious explanations
```

The split that matters is between `/v1/analysis/*` and `/v1/insights/*`. Analysis
is arithmetic: same inputs, same output, no network call off the machine. Insights
asks a language model to explain that arithmetic, and is slower and
non-deterministic. The dashboard labels them differently for the same reason.

**The model never does arithmetic.** It reaches data through twelve read-only
tools that return already-computed figures with units, windows, valid-day counts
and confidence attached. No SQL, no credentials, no raw rows.

**Three rules shape every number:**

- Windows end *yesterday*. Today is partial, and a half day of steps against
  full-day baselines reads as a collapse in activity that is only the clock.
- The 7-day current window and the 28-day baseline do **not** overlap.
- Coverage travels with every figure. A weekly average built from two recorded
  days is not a weekly average, and the payload says so.

**Days are cut in the caller's timezone.** Every endpoint that slices by day
takes `tz` (an IANA name), and the dashboard sends the browser's — without it
the server falls back to `DISPLAY_TIMEZONE`, which is right until you open it
from another country and "yesterday" quietly becomes somebody else's. The model
is told the current local date, time and zone under a `RIGHT NOW` heading, so
"this week" and "last month" resolve against a real clock rather than whatever
calendar it was trained on; it is told in the same breath that it has no figures
for today and must not invent any.

**Safety is decided by rules, not by the model.** Anything that reaches `urgent`
— a reported symptom like chest pain — is answered from reviewed text with the
model never called. A post-flight pass blocks diagnoses, medication advice and
claims that wearable data rules out illness, with negation guards, because "this
data cannot rule out an illness" is the phrasing the prompt *asks* for.

If the model server is unreachable, slow, or produces something the checks
reject, the measured snapshot is still returned. That part was measured.

**[docs/ANALYSIS.md](../docs/ANALYSIS.md) is the full account** of what each layer
computes and what it refuses to compute: metric specs and confidence grading,
nutrition (including why a missing day is not a fast and why nutrients arrived in
kilograms), the correlation engine's pre-registered pairs and multiple-comparison
correction, pattern discovery, and the twelve tools. What follows here is how to
run it.

### Conversations

**[docs/CHAT.md](../docs/CHAT.md) is the full account** — sessions, projects,
compaction, feedback and retention, across both clients. What follows is why the
server is shaped the way it is.

A question on its own is a transaction. A conversation is what you get when the
answer to "why?" knows what the previous answer said, and that is what
`/v1/chat/*` adds: named chats, optionally filed into projects, listed in the
dashboard sidebar the way anyone would expect.

**A chat is opened by the question, not before it.** `POST /v1/insights/ask`
takes `start_session: true` (and an optional `project_id`) and creates the
conversation in the same request that stores the first turn. The obvious
ordering — create the session, then ask — leaves an empty chat in the sidebar
every time the question behind it never lands, and the 10/min insight throttle
makes that routine rather than exceptional. `POST /v1/chat/sessions` still
exists for opening one explicitly.

**The session is the context boundary.** A question asked inside a session
replays that session's earlier turns and nothing else. Scoping to the *person*
instead would carry last week's sleep question into a conversation about food and
let the model answer as though it had been asked — which is the single most
confusing thing a chat history can do. Sessionless questions (the phone, the
`weekly_review` command) still work and still carry nothing.

**Only summaries are replayed, never the evidence.** Earlier turns go back as
real assistant messages, capped at `INSIGHT_HISTORY_TURNS` (6), with the system
prompt saying plainly that they are there for continuity and are not
measurements. Every figure in every answer is re-read from the snapshot and the
tools. A model quoting its own earlier prose back is exactly how a number that
was hedged once becomes a fact later.

**A project is a folder with standing context.** The grouping is the cheap half.
`instructions` is the part that earns the model a row in the database: free text
someone wrote about their own circumstances — "training for a half marathon in
October" — prepended to the system prompt for every chat inside, capped, fenced,
and explicitly demoted to background. It never relaxes the safety rules, which
run on the answer rather than the prompt; there is a test for that. Deleting a
project keeps its chats and unfiles them.

**A long chat compacts rather than forgetting.** A turn cap alone means turn 20
has silently lost turns 1–14, which is worse than it sounds: the conversation
still *reads* complete on screen while the model answers as though the opening
never happened. So when the replayed history would not fit the budget, the older
turns are summarised into the session and that summary is replayed in their
place. `POST /v1/chat/sessions/<uuid>/compact` does it on demand; the dashboard
puts a **Compact** button in the chat header and draws a seam in the transcript
where the fold is, with the summary one click away.

Four things about it are deliberate:

- **The transcript is never rewritten.** Compaction changes what is *sent to the
  model*, nothing else. Destroying what was actually said to save room would be
  a strange trade in a system built around answers you can go back and check.
- **The two most recent turns always stay verbatim**, through every pass. The
  exchange somebody is still in the middle of is where the detail matters most.
- **The summary carries no figures.** It records what was asked and what the
  person said about themselves — not averages, counts or dates. A number folded
  in here would be quoted weeks later as though it were current, and every
  figure is re-read from the live snapshot on every turn anyway.
- **It goes through the same prohibited-claim rules as an answer**, and is
  discarded if it trips one. A summary is generated prose that a person reads
  and that is replayed into later prompts; exempting it would leave one piece of
  model output nobody checks.

The budget is derived, not fixed: the context window, minus room for the answer,
minus the system prompt — which carries the snapshot and grows with how many
metrics you record — and history may occupy 35% of what remains. Auto-compaction
fires only when that is exceeded, because it costs a whole extra model call. If
it fails, the turn cap still bounds the history and the question is answered
anyway; a conversation that cannot be summarised is not a reason to refuse to
answer it.

**The context window is asked for, not configured.** LM Studio reports the
loaded model's length through its own `/api/v0/models`, which is the only place
it is available — the OpenAI-compatible `/v1/models` follows a schema with no
field for it. So swapping a 262k model for an 8k one adjusts the budget by
itself, instead of leaving a hand-maintained number to go stale and truncate an
answer halfway through. `LLM_CONTEXT_TOKENS` overrides it when you want a
smaller working window than the model technically has, and a server that cannot
answer falls back to a conservative 8192.

**`GET /v1/chat/messages` is the export.** Flat across every conversation,
oldest first, filterable by `session`, `project`, `since`/`until`, `generated`
and `q`, paginated with `limit`/`offset`, and `total` counted before the page:

```bash
curl -sH "Authorization: Bearer $TOKEN" \
  'https://<host>/v1/chat/messages?since=2026-08-01T00:00:00Z&generated=1&limit=200'
```

Each row is the whole turn — question, structured answer, safety verdict, which
tools ran, which model answered, how long it took, how many tokens it cost, and
what failed. Prose alone
cannot tell you whether an answer was any good; the machinery around it is most
of the signal, which is why the endpoint returns it and why a bearer token is
enough to read it. Oldest-first is not a style choice: a loop reads forward from
where it stopped, and newest-first paging shifts every offset each time a
question is asked.

**The verdict is the missing half, and it comes from you.** Every answer in the
dashboard carries a thumb and a note, saved through
`POST /v1/chat/messages/<id>/feedback` (`{"rating": 1 | -1 | null, "note": "…"}`).
The note is the part worth having: *"used the wrong sleep window"* is something
you can act on, where a hundred bare thumbs-down tell you the score and not the
reason. Filter the export by `rated=0` to find what you have not judged yet, or
`rating=down` to pull the failures with their tool calls and safety verdict
attached:

```bash
curl -sH "Authorization: Bearer $TOKEN" \
  'https://<host>/v1/chat/messages?rating=down&limit=200'
```

It is a dedicated path rather than a `PATCH` on the message because the rest of
a turn stays read-only — being able to reproduce a generated health claim later
is the whole reason to store one. Feedback is a judgement recorded alongside it,
not a licence to edit it.

**A rating outlives the retention window.** `INSIGHT_KEEP_RATED` defaults to on,
which is a deliberate softening of §8 rather than an oversight: retention exists
so health questions are not kept indefinitely *by default*, and a thumb is the
only person involved explicitly marking one as worth keeping. Without it the
feedback loop could never hold more than thirty days of judged answers, which
caps it at roughly nothing. Set it to `0` for the stricter behaviour.

**Every turn records the prompt that produced it.** `prompt_version` is a digest
of `prompts.py` — the system prompt, the finalise instruction, the review and
compaction prompts, and the answer schema. Without it, answers written before
and after a prompt edit are indistinguishable in the export and "did my change
help?" is unanswerable. It is a hash rather than a hand-maintained number
because one of those is only correct while somebody remembers to bump it, and
the turn it is wrong on is the turn you are trying to explain.

`GET /v1/chat/feedback` is that comparison, done for you: overall counts, then
the same tally grouped by model and by prompt version, plus the most recent
answers you marked unhelpful *with their notes* — counts say something went
wrong, notes say what. The dashboard shows it under **Settings → Answer
feedback**. `/v1/chat/messages` also takes `prompt_version=` and `model=` so you
can pull one side of a change and read it in full.

**One conversation can also leave as a file**, through
`/v1/chat/sessions/<uuid>/export.md` or `.json` — Markdown for reading or
printing, JSON for everything the row holds. The Markdown carries the confidence,
the limitations and the review flag alongside each answer, because an answer
separated from its caveats is exactly the artefact this system spends its effort
not producing. The extension is in the path rather than a `?format=` parameter:
DRF reserves that name for content negotiation, so `?format=md` would resolve to
"a renderer called md" and 404 while `?format=json` worked by accident.

### Running and testing it

Pointing the server at LM Studio over the tailnet, and the checks that matter
once it answers — grounding against the snapshot, missing data reported as
missing, and the safety short-circuit returning without ever calling the model —
are in **[docs/LLM-SETUP.md](../docs/LLM-SETUP.md)**.

Questions and answers are kept for `INSIGHT_RETENTION_DAYS` (30 by default) and
then deleted. The snapshot they were built from is deliberately not stored: it is
recomputable from records already in the database, so a second copy would only
widen what a deletion request has to reach.

Chats are made of those questions, so retention bounds the history too. Pruning
takes the emptied conversations with it — a sidebar listing month-old chats that
open blank reads as data loss rather than as the policy working — and
`/v1/chat/messages` states the window in its own response, so a caller cannot
mistake thirty days for everything.

---

## Knowing when a signal dies

The default failure mode of this whole architecture is **silence**. A revoked
Health permission, a watch left in a drawer, and background delivery dying after
an OS update all look exactly like a quiet week. Sleep stopped uploading on
2026-06-27 and nothing said so for 35 days.

So the check runs on a timer and pushes, rather than waiting to be visited:

```bash
./deploy.sh alerts https://ntfy.example.com/health-sync   # where to push
./deploy.sh alerts check     # what is stale right now, sends nothing
./deploy.sh alerts test      # force one through, to prove the webhook works
./deploy.sh alerts off
```

Installed by `deploy.sh` as cron: freshness daily at 09:00, weekly review on
Mondays at 08:30, and question-and-answer retention (`prune_insights`) daily at
03:10, all logging to `/var/log/health-freshness.log`.

Two things keep it from becoming noise people mute:

- **Thresholds follow expected cadence.** Weight is not step count; alerting
  after 48h on a metric recorded twice a week trains you to ignore the alert.
- **It has state.** A dead metric is reported once, then at most weekly.
  Recovery is reported too, so you learn the fix worked without going to look.

Without `ALERT_WEBHOOK_URL` the check still runs and logs — but logging is what
it already did, and that is what failed for 35 days.

What leaves the tailnet when an alert fires is metric names and dates ("Sleep
duration: last recorded 2026-06-27"), never measurements. Still health-adjacent,
so a self-hosted receiver is the better choice.

The weekly review uses `--skip-if-unreachable`: the model lives on a laptop, and
a shut laptop is the normal case rather than a fault worth mailing about.

---

## Deleting everything

```bash
./deploy.sh purge
```

Prints what it will destroy and, more usefully, what it will not: the backups,
any copies pulled to your laptop, and the data still in Apple Health — which
re-uploads on the next sync unless you also reset the cursors in the app. See
[docs/PRIVACY.md](../docs/PRIVACY.md).
