# Create and publish a Houston connector

This guide covers the shared connector contract and authoring workflow. Connector
folders contain Luau bundles and short documentation for people. Agents learn the
callable interface through the connector's pure `help()`, never through README or SETUP. Publishing follows the
settings declared in `houston.json`; see
[Publish a Connector on Houston Hub](#publish-a-connector-on-houston-hub).
For a shorter overview, see [Build a connector](https://okhouston.com/docs/connectors).
When working in this repository, use the
[connector-creation skill](.agents/skills/houston-connector/SKILL.md) for the workflow
and shared coding recommendations. For the standalone runtime authoring skill,
install the
[houston-connector skill](https://okhouston.com/docs/connectors/SKILL.md) as
`.claude/skills/houston-connector/SKILL.md`.

Start with the [Fastmail](connectors/fastmail/connector.luau) and
[Notion](connectors/notion/connector.luau) implementations. Fastmail demonstrates
provider-specific helpers and typed records; Notion demonstrates a broad REST
surface sharing a small request layer.

## Workflow

1. Read the provider's official API and authentication documentation. List the
   operations, required permissions, pagination and file-transfer behavior.
   Choose authentication using the [preference order](#authentication-preference).
2. Create a bundle with a manifest, optional pure-initializing Luau entrypoints,
   official provider icon, account-user README and SETUP, and behavior fixtures.
3. Implement operations using the runtime examples below. Keep credentials in
   manifest injection rules, and derive both exports and help from effective access.
4. Validate the real bundle with Houston's current tools. Native-only volumes use
   JSON settings fixtures; Lua functions use the runtime and Luau fixtures.
5. Commit and push the source, then register its repository, revision and manifest
   path in Houston's Hub. Connection admins configure account credentials when adding a connection.
6. Connect a test account using the same flow account users see. Check discovery,
   read-only behavior, paging and a provider-confirmed write on disposable data.

Keep provider behavior in Hub bundles. A connector-only change normally needs
only a Hub PR; it does not require a Houston submodule-pointer PR. Change Houston
or the runtime only when the shared connector contract needs a new capability.

Use [runtime examples](#runtime-examples), [Luau practices](docs/luau-practices.md),
[validation](#tests-and-publication), and [publication](#publish-a-connector-on-houston-hub)
as the detailed references for these steps.

A connector release serves one service through HTTP, native protocols, or
both, such as CalDAV over HTTP and mail over IMAP with one sign-in. The
manifest controls setup and credential injection. Native volume declarations
can supply the entire connector, with manifest `help` describing their use.
Optional Luau entrypoints return plain tables of public functions, which Houston
executes on the server. Caller
scripts invoke those functions with JSON data; they never receive transport
handles, credentials, or connector source authority.

## Code rigor

Implement one operation at a time: input validation, provider request, response
validation, help, then a fixture exercising the real operation. Keep that path
readable from top to bottom. Put each help record immediately before its direct
exported function, and keep both inside the same access condition. Avoid dispatch
registries, parallel name/implementation/help maps and wrappers that only forward
arguments. Extract a helper when it removes repeated behavior, not to hide a
single step. Keep provider routes and semantics visible at the call site.

A declarative endpoint table is appropriate for a broad, uniform API when each
record is the single source of truth for its route, validation, access and help.
Keep its shared request path sequential and bounded. Do not duplicate those records
into separate registration lists; write custom behavior as direct functions with
adjacent documentation.

Use precise local types, validate untrusted data at the boundary, and keep
initialization and help free of I/O. Default to sequential, bounded work; introduce
concurrency only for independent operations with an explicit bound. Account for
native calls, retained results and file sizes; paginate collections and stream
files. Consume or close every response and never replay ambiguous writes.

These are review guidelines, supported by behavior fixtures and type checking;
CI does not prescribe helper names or a particular source spelling. See
[Luau practices](docs/luau-practices.md) for examples and tradeoffs.

## Bundle

```
connectors/example/
  houston.json
  README.md
  SETUP.md
  connector.luau
  icon.svg
  tests/behavior.luau
```

Connector function implementations and their tests must be Luau (`.luau`, or
Lua-compatible `.lua`). Native-only connectors use JSON conformance scenarios.
Keep provider expectations in each bundle's `tests/` directory.
Shared Go code in `manifest/`, `assets/` and `tools/` validates all bundles;
never add a provider-specific Go test or a provider list to the runner.
The repository's `vet.yaml` enforces this source layout.
`files` is a nonempty array when present, required unless native `volumes` are
declared. Omit it for a native-only connector. Private imports use exact
canonical paths relative to the manifest, such as `require("lib/pagination.luau")`.
Every imported file belongs to the pinned release; imports cannot cross bundles.
Entrypoints return functions or nested namespace tables, plus optional `help`
metadata, without implicit context arguments.
Duplicate export names fail publication. Initialization cannot make network calls.

Set the optional root `stateless` boolean to `true` for service credentials that
access public/service data without linking a user's private account (for example,
X public browsing or Exa search). It defaults to `false`. Houston uses this
metadata to show a **Houston billing — Coming soon** banner during
connection setup. It does not supply credentials, change authentication, or charge
credits. Do not mark mailboxes, private workspaces, or databases as stateless.

Set the optional root `connections` string to choose which connections Houston
accepts for the connector. It defaults to `unrestricted`, where workspaces may
add both shared and personal connections.

- `personal-only`: Houston accepts only personal connections, each used by the
  one person who connected it. Set it when the provider's terms forbid letting
  other people use one person's authorization, as Slack's do for user tokens.
  Do not set it only because a token acts as its user; workspaces can already
  keep such connections personal. It cannot be combined with `stateless`.
- `shared-only`: Houston accepts only shared connections, which workspace admins
  add and manage. Set it when a connection stands for the whole workspace
  rather than one person, such as an organization-wide app installation.

Workspace admins can't add a connection the policy refuses, and once a release
sets a policy, Houston removes the connector's existing connections of the other
kind with their credentials.

Set the optional root `private_networks` boolean to `true` to let connections
reach their server through one of the workspace's private networks. Houston
accepts it only when:

- a required config field without `if` has `"format": "host"` (see [Settings and authentication](#settings-and-authentication));
- a rule uses that field as its whole value: `"{{config.host}}"` in `match.host`,
  or as the `host` of `action.connection`, `action.sftp`, `action.ftp`,
  `action.smb` or `action.nfs`;
- every rule's protocol is `postgres`, `mysql`, `clickhouse`, `redis`, `sftp`,
  `ftp`, `smb`, `nfs` or `http`;
- no auth method is `oauth2` or `composio`, whose sign-in ends in a browser callback.


```json
{
  "schema_version": 2,
  "name": "Example",
  "description": "Read Example items.",
  "files": ["connector.luau"],
  "auth": {
    "token": {
      "type": "manual",
      "label": "API token",
      "config": {"token": {"type": "secret", "label": "Token", "required": true}}
    }
  },
  "proxy": [
    {
      "action": {
        "headers": {
          "set": {
            "Authorization": "Bearer {{auth.token.token}}"
          }
        }
      },
      "match": {
        "host": [
          "api.example.com"
        ],
        "method": [
          "GET"
        ],
        "path": [
          "/items"
        ],
        "protocol": "http"
      }
    }
  ]
}
```

```lua
return {
    listItems = function()
        local response = await(http.request({method = "GET", url = "https://api.example.com/items"}))
        if response.statusCode ~= 200 then
            response.body:close()
            error("Example service request failed")
        end
        return json.decode(await(response.body:readAll()))
    end,
}
```

`http` is provided natively by the sandbox for HTTP connections. Call
`http.request` directly and handle the provider's status and response format in
the connector. No HTTP module import or generated helper copy is needed. The
request completes within the invocation, including uploads and downloads.
Houston sends `User-Agent: Houston (+https://ok-houston.com)` unless the
connector sets one; set it only when the provider mandates a format, or prioritizes one (the
Microsoft Graph connectors send Microsoft's `ISV|AIBakery|Houston/1.0` format, which SharePoint Online
serves first when it throttles). It retries an HTTP 429 at most twice, waiting as
`Retry-After` asks when that is 5 seconds or less, or 1 and then 2 seconds when it is
absent or unreadable; a longer `Retry-After`, a third 429 or a streamed request body reaches the
connector unchanged. Nothing else is retried.

The shared `assets` package validates icons in both the bundle checker and Houston.
Use the provider's own mark for branded services. Prefer its standalone symbol
without a wordmark: Houston already displays the service name beside the icon.
Provider-neutral official
connectors such as Email (IMAP/SMTP) and Calendar (CalDAV) use Houston's clean hand-drawn
artwork: crisp ink contours with restrained pressure variation, warm ivory
surfaces and blue accents. Use finer structural lines to describe folds and
layers; avoid decorative scratches and exaggerated black wedges. Review line
hierarchy and contrast together at 32–48 pixels, and preserve background transparency.
Crop to the visible artwork bounds with no empty border rows or columns;
the consuming UI owns spacing. See [generic connector artwork](docs/generic-connector-icons.md)
for the reference and generation prompts. PNG icons must be 1024×1024 pixels and
at most 4 MiB. Keep the full-resolution source in the bundle: Houston generates
32, 64, 128 and 256-pixel PNGs during publication and refresh, preserving alpha.
Each derivative has its own content hash; browsers select the size suited to
the displayed dimensions and pixel density. Do not commit generated derivatives.
SVGs may contain embedded stylesheets (including dark-mode media queries), inline
styles, and local fragment references. Scripts, event handlers, external resources
and stylesheet imports remain forbidden. CSS escapes and resource-producing CSS
functions are conservatively rejected. Serve accepted images with the package's
content security policy so inline CSS works while directly opened SVGs stay
sandboxed. This support requires a Houston deployment using the shared validator;
older deployments still reject style elements.

## Execution and waiting

### Connection rate limits

Declare named counters in `houston.json` when a connector needs a configurable
usage budget. Each entry in `rate_limits` supplies a `label`, optional `description`,
`period_seconds` (default window in integer seconds), and one or both of `connection` and `user`.
Users can edit the window from 1 second to 365 days. Add `optional: true` only
when users may turn the entire budget off; budgets are enabled by default, and
omitting `optional` keeps enforcement mandatory.
Each scope declares its own integer `min`, `max`, and `default`. For example:

```json
"rate_limits": {
  "sent_messages": {
    "label": "Messages sent",
    "description": "Failed sends count. Drafts don’t.",
    "if": "{{ allows access.sending \"send\" }}",
    "optional": true,
    "connection": {"min": 0, "max": 10000, "default": 100},
    "user": {"min": 0, "max": 10000, "default": 25},
    "period_seconds": 86400
  }
}
```

Keep setup easy to scan. Use a short label naming what is counted, such as
**Messages sent**. Omit `description` unless there is a detail people need to make
a decision; when needed, use one short sentence or two brief clauses. Gmail is
the reference: **Failed sends count. Drafts don’t.**

Houston already shows the time window, **Everyone** and **Per user** inputs, and
their current values. Bounds and defaults are available on demand. Do not repeat
these in the description, explain the scope model, or add runtime/implementation
details. Put complete counting rules, provider-quota differences, and examples in
README/SETUP documentation. Apply the same concise-copy rule to other setup fields.
Use `if` to hide irrelevant controls—for example, send limits in read-only mode.

In connector code, `houston.rateLimit.get("sent_messages")` reads the effective
budgets and `houston.rateLimit.consume("sent_messages", amount?)` atomically
reserves a positive integer amount (default 1) in every declared scope. If either
scope refuses, neither is charged. Both methods return completed data, without
`await`: `{name, enabled, period_seconds, connection?, user?}`. Each present scope contains
`{limit, used, remaining, reset_at}`; undeclared scopes are absent.
`reset_at` is a UTC timestamp string, or `nil` before a window starts.
When an optional budget is disabled, both calls return `enabled: false` with no
scope objects; consumption succeeds without tracking usage. Previously charged
usage remains stored and applies if the budget is enabled again before expiry.
An exhausted counter throws an error with code `rate_limited` and guidance
about when to retry. Unknown names fail; a connector cannot create counters at
runtime. These methods are unavailable during initialization or from caller
scripts. Like other native operations, they count toward the invocation budget.

The connection budget is shared by every user and agent using that connection.
The per-user threshold applies independently to each authenticated Houston user;
all agents acting for that user share the same counter. Houston supplies the
identity, and connector code cannot select or forge it.
Each counter's window begins with its first successful consumption. Editing a limit or
publishing a revised declaration does not require reconnecting or reset an
active window. Zero blocks consumption when the declaration allows it.
Editing the period changes future windows, preserving each active reset time.
If a new declaration makes an optional budget mandatory, a saved disable no
longer takes effect. Connection configuration shows these controls in a folded card. An
optional `if` uses the existing predicate language with public `config` and
`access` values to control visibility. It cannot read secrets, publisher settings,
or authentication data. Visibility never disables enforcement or resets usage;
changing a presentation-only setting does not require reconnecting.

Validate inputs and prepare the operation first, then consume immediately before
its side effect. Consumption is not refunded: provider timeouts can mean the
operation succeeded. This API enforces only the operations that connector code
charges, and calls for different names are separate reservations. These budgets are
connector safety controls; provider quotas still apply independently.

Conformance fixtures receive isolated counters initialized to manifest defaults,
with one synthetic authenticated user and atomic charging of both scopes.
They can use `get` and `consume` to verify charging and exhaustion without a
database or live account.

### Waiting for native operations

One logical execution owns one Luau VM. Each connection gets its own private
module instance inside that VM; repeated calls reuse its state until the run ends.
Connections cannot read each other's private globals. Configured exports and
public configuration stay fixed for that run. A later run starts fresh.
Connectors and caller scripts share `http.request`, `fs`, `json`, `stream`,
`gzip`, `zip`, `multipart`, `url`, `base64`, `sha`, `tz`, `await`, and `awaitAll`. A request starts immediately and its operation settles
when final headers and a body Reader are available. `await` retrieves the result;
it does not start or rerun work. An exported call can pass a live Reader or Writer
to another call in the same run. These opaque values cannot be serialized into
JSON, persisted in a cache, or returned as the run's final result. Run completion
or cancellation closes its remaining native resources.

`await(operation, timeoutMs?)` requires an Operation or File. Connector calls
already return completed values: use `connector.getItem(...)` directly, without
`await`. The runtime rejects plain values with `invalid_argument` and explains
how to correct the call. Make this distinction explicit in the connector's
`help()` examples.

Use sequential bounded batches as the baseline. The current runner limits each
invocation to 256 native calls, including file operations, 64 MiB of Luau memory,
and 8 MiB per JSON transport frame. Server deadlines and transport limits also
apply. Paging and smaller requested fields/body values avoid exhausting these
budgets; batching alone does not bound a result that accumulates every page.
These are execution limits, not limits on total process memory or attachment
file size. Upload with `body = fs.open(path, "r")`; download by writing the
response Reader to `fs.open(path, "w")` and awaiting the file's final close,
which is what publishes the file.
Reader pipelines use bounded native buffers. `readAll(maxBytes?)` explicitly
allocates a string, defaults to 8 MiB, and fails and closes its source on overflow.
Readers (not Files) also offer `readPrefix(maxBytes)`: it returns
at most `maxBytes` bytes and closes the Reader. Longer bodies and source errors end
the prefix. It fails when the Reader is closed, cancelled (including an await
timeout) or already in use, when the limit is not a positive integer (the Reader
then stays open, so pass a constant), or when a limit above 128 MiB or the
invocation's read budget refuses the call (the Reader is then closed).
Use it for bounded error snippets. Files have no `readPrefix`:
`await(fd:read(maxBytes))` returns one `{done, data}` chunk of at most `maxBytes`
bytes.

Each byte format is one global named like its Go package, with the same verbs:
codecs `encode`/`decode` (`base64`, `gzip`, `json`), archives `create`/`open`
(`zip`), builders `multipart.create` and `stream.concat`, digests `sha.sha256`
and its siblings. Every helper that takes bytes accepts a byte string, a Luau
`buffer`, a Reader or a File opened for reading: `http.request` bodies,
`fd:write`, `stream.concat`, `multipart.create` and `zip.create` bodies, `gzip`,
`base64`, `sha` and `json.decode` (`zip.open` takes a string, buffer or File, not
a Reader). A buffer is copied when the call is made. The input decides the
result: a string or buffer gives a string (or `json.decode`'s value) at once; a
Reader or File gives a lazy Reader (`base64`, `gzip`) or an operation to await
(`sha`, `json.decode`). Errors carry stable codes: `invalid_argument`,
`limit_exceeded`, `decoding_error`, `closed` and `busy`; `tostring` of a caught
error reads `code: message`. Each helper's `help()` ends with its limits.

Byte strings have one bound, 8 MiB: a connector call's arguments or result as
JSON, the default `readAll` limit, and the byte strings and buffers one helper
call copies, in total. Exceeding it raises `limit_exceeded`; anything larger
streams through a File or Reader.

A file inside a JSON request therefore never needs to be a string. Take a session
file path as the argument, so the call itself stays small, and splice the file's
base64 into the body with `stream.concat`:

```lua
local body = stream.concat({
    '{"message":', json.encode(args.message), ',"content":"',
    base64.encode(fs.open(args.path, "r")), '"}',
})
local response = await(http.request({method = "PUT", url = target,
    headers = {["Content-Type"] = {"application/json"}}, body = body}))
```

The string parts are sent as written, so JSON-encode every value placed between
them. A body built this way has no Content-Length and is sent chunked (or as
HTTP/2 data frames), like any Reader body.

Neither an error nor a timeout rolls back changes the provider has already
accepted. Do not automatically replay partial batches or ambiguous writes;
document how callers can inspect the outcome. Use `awaitAll` for bounded groups
of independent operations. Results are packed in input order with an `n` field,
including nil results; iterate from 1 to `results.n`. An ordinary rejection does
not cancel siblings. Both await helpers accept an optional timeout in milliseconds;
expiry cancels unfinished work before raising a structured `timeout` error.
Cancellation is not rollback. Completed results remain unchanged.

HTTP `timeoutMs` ends when final headers are available. Body reads can have their
own timed awaits. Responses use `statusCode` and a canonical header map whose
values are arrays of strings, including single values. Response names are
lowercase. Non-2xx statuses are ordinary responses. Consume or close every body.
The runtime supports gzip `Content-Encoding`, including nested gzip layers,
and advertises only gzip. Unsupported or malformed coding chains fail explicitly.
Decoding is lazy. The server decodes connector HTTP responses before credential
redaction. Received Content-Encoding and Content-Length headers remain available
as upstream metadata; do not decode again or use that length as a decoded size.
File media types and filenames never trigger decoding.

Files open asynchronously: `local fd = fs.open(path, "w")` returns a File that
accepts ordered work before opening finishes, and `await(fd) == fd`. Opening in
mode `"w"` does not touch the path: queue writes, then `await(fd:close())`. Only a
successful close replaces the file, whole, with exactly the bytes written; any
other ending (a failed write or source, `fd:cancel()`, a timeout, teardown)
leaves the previous file, or none. `fd:cancel()` discards a File, and a later
close raises `cancelled`. Returning without closing a write handle fails the
invocation with `unfinished_operation`. Repeated close returns the same
operation. Wrong-mode, closed-handle, argument, and admission errors raise at
the call; later I/O errors raise at await or final close. Catch the completion
boundary, not only the scheduling call. Read handles remain open at EOF and
support `seek(offset, "start" | "current" | "end")`; write handles write
sequentially, and `seek` on them raises `invalid_mode`.

An unfinished file operation's cancellation stops its queue. Close still releases
the handle and reports its first failure; a failed write handle publishes
nothing. Discarding a method operation does not discard accepted queue work.
Keep the File alive until closing or transferring it to a consumer. GC cleanup
is abortive; explicit close is graceful. Invocation exit releases all resources
and rejects unobserved asynchronous failures or unfinished accepted work.

## Settings and authentication

### Authentication preference

Choose the integration approach in this order for every connector. Prefer the
provider's direct API for the first two options; MCP is a backend choice with its
own authentication, not an authentication method itself.

1. **Houston-owned OAuth application.** The publisher registers and configures
   the application once; people adding a connection only sign in with the service
   and authorize access. Use publisher-owned client fields. Check provider partner
   approval, app verification and supported dynamic client registration before
   concluding that this option is unavailable.
2. **API key or personal access token.** If Houston-owned OAuth is unavailable,
   let the connection admin supply a scoped credential through a manual auth
   method. Explain where to create it and which permissions are needed.
3. **MCP backend.** Prefer the provider's MCP service over requiring people to
   create their own OAuth application when it supports the required operations
   and simpler sign-in or token setup. Follow [Using MCP as a backend](#using-mcp-as-a-backend).
4. **User-owned OAuth application.** Require each connection admin to create an
   application, enter client credentials and register a callback only when none
   of the preferred options can support the required operations. This is a last
   resort because it makes connection setup substantially harder.

Document provider restrictions and why a less preferred option is necessary.
When several authentication methods are offered, set their `order` to follow this
preference; do not declare MCP itself as an authentication method.
Pending provider approval can be represented by the availability gate below while
an API key remains usable. Request only the permissions needed for the selected
capabilities, whichever method is used.

Authentication methods may declare `availability: {"status": "preview",
"message": "Waiting for provider approval"}`. Status is `available` (the default),
`preview`, or `disabled`; preview and disabled require a message. This is a launch
gate for starting sign-in, presented alongside the method. It does not revoke an
existing connection or change its runtime authorization.

### Connection labels

Use OAuth `token_response.facts` or `account.facts` for stable account and
namespace identifiers that define what saved settings refer to. Account facts
select strings from the verified account endpoint with JSON pointers; they share
the existing `auth.facts` table and `{{auth.<method>.<fact>}}` templates. The two
sources must use distinct names, with at most 16 facts total and 256 bytes per
value. Facts are public metadata, never credentials. Houston preserves them on
refresh, re-verifies declared account facts before accepting rotated tokens, and
requires a new connection if authorization would change their values
or add or remove a fact. Account request headers may use the access token and
token-response facts, but cannot depend on their own response facts.

Use the optional root `connection_label` array for the useful account, workspace,
or authentication detail shown beneath a connection's title. Rules use the same
`if` predicates as other manifest declarations. Houston selects the first matching
rule and uses only that source; an absent, empty or failed result leaves the label
blank. There is no service-name or authorization-label fallback.

```json
"connection_label": [
  {
    "if": "{{ isDefined auth.token }}",
    "request": {
      "url": "https://api.example.com/profile",
      "headers": {
        "Authorization": { "value": "Bearer {{auth.token.token}}" }
      }
    },
    "select": "/email"
  },
  { "value": "{{config.workspace_name}}" }
]
```

Each rule declares either `value` or `request` with `select`, a JSON pointer.
`value` can be a literal such as `API key`, or a template using nonsecret connection
config and selected auth inputs or facts. Publisher fields and secrets cannot
appear in values, URLs, or rule conditions. A request URL starts with literal
`https://` and can include public references, such as a bound workspace ID in its
path. Publisher-owned credentials cannot be sent to a connection-controlled host.

Requests default to `GET`; use `POST` only for documented read-only identity
endpoints, such as Dropbox's current-account endpoint. Optional `body` is a literal
scalar object and requires `POST`. Headers follow the native credential-injection
rules. Discovery is repeatable and separate from authorization: no label request
or missing field may block a working connection or require another sign-in.
These display rules do not bind account identity, grant permissions, or make a
display-only config field require reauthorization.

### Brokered connections with Composio

Any publisher can declare a `composio` method. Set `api_key` to an exact reference
to a publisher `secret` field and `auth_config_id` to an exact reference to a
publisher `string` field. The API key must belong to the Composio project that owns
the auth config (`ac_…`) and allow **Proxy execute**. Default full-access keys
include that capability; enable it explicitly on a scoped key. Set `app` to the
literal toolkit slug, such as `gmail`.
Publishers supply these settings in the normal Hub publication form. They stay
outside connector Luau; no Houston-owned Composio account or private connector
registration is required.

For Gmail, create an OAuth2 auth config using Composio-managed credentials with
the `https://mail.google.com/` scope; for Google Drive, use the
`https://www.googleapis.com/auth/drive` scope. Each grants full access to that
service at Google. One auth config serves all of a connector's access choices:
native method and path rules independently enforce the selected level, such as
Gmail's Messages, Drafts and Sending rows.
Composio methods do not declare `scopes`: requested configuration is not evidence
of the scopes Google actually granted. Explain the broad provider permission in
the method description and user setup instructions without presenting Houston's
restriction as a narrower Google grant.

When offering direct OAuth as an alternative, leave both Composio publisher
fields optional. Houston hides the Composio method from connection choices until
both referenced settings are supplied and nonempty. Clearing either setting hides
it again; direct OAuth keeps its own availability and approval status.

Houston creates a Composio connection link and saves its connected account ID
with the pending authorization before redirecting the browser. Google returns to
Composio, which redirects to Houston's callback. Houston checks the exact saved
account server-side: it must be active, belong to the expected user and auth
config, and match the declared toolkit. Browser-supplied account IDs cannot select
the binding. Each Houston connection uses a stable opaque user identity derived
from its publication and callback reservation. Reconnection reuses that identity;
fresh state and actor checks bind each authorization attempt. Reconnects and
authentication-method switches must retain the connection's verified mailbox.

Publishers manage connected-account cleanup in Composio. Deleting a Houston
connection or abandoning setup does not delete those records or revoke the
provider grant.

Keep `proxy` rules pointed at the real provider API. Native transport applies the
original destination, method, path and access rules before forwarding the request
through Composio's proxy. Connector functions continue using ordinary
`http.request` and receive provider responses without the proxy envelope. They do
not receive Google tokens, Composio API keys or connected account IDs.

Native transport preserves MIME uploads and streamed files byte for byte through
`binary_body.base64`, limits each request body to 36 MiB and buffers the proxy
envelope. Composio stages binary responses, such as Drive downloads and
exports, in temporary storage and returns a signed link; native transport streams
those bytes from the link without credentials, so connector code still receives
the provider's response body.

Check provider limits as well as Houston's limits. Composio's
[changelog](https://docs.composio.dev/reference/changelog) announced a 4 MB base64
upload limit on December 30, 2025, then a 250 MB overall proxy payload cap on
June 4, 2026. The latter does not explicitly retire the base64-specific limit.
Gmail limits composed messages to 8 MiB, and Drive accepts much larger files, so
validate an upload above 4 MB with the publisher's project before treating that
range as verified.

An optional `account` GET request obtains authorization account metadata through
its JSON pointer. It does not supply the displayed `connection_label`. As
with OAuth account lookup, this fixed manifest-declared request runs only during
server-side authorization, outside the proxy rules for connector calls. Its
headers may reference only nonsecret fields; the native transport supplies
provider authentication.

For connectors supporting both direct OAuth and Composio, make direct OAuth
injection conditional: `"Authorization": {"value": "Bearer
{{auth.oauth.access_token}}", "if": "{{ isDefined auth.oauth }}"}`. Existing string
header values remain valid. Do not grant connector code access to Composio's API.

`publisher`, root `config`, and manual `auth.<key>.config` share the same Field
schema. Types are `string`, `boolean`, `integer`, `number`, and `secret`. A string
with `options` renders a choice. Add `display: "segmented"` to a required string
with two to four options for a compact, nonhierarchical choice. Segmented fields
must declare a nonempty string `default` matching an option without an `if`
condition, so the initial selection and its dependent fields resolve together.
The field itself and its other options may be conditional. Use a regular choice
without `display` when users must explicitly select a value with no default;
use access rows only for levels ordered from less to more permission.
Older connector releases that omit a segmented default no longer validate;
publish a corrected release and reconfigure affected connections to that release.
For other fields, optional `default`, numeric bounds, string length
bounds, `required`, and `order` drive validation and forms. The public JSON schema
is generated from the shared `manifest` package. Unknown fields,
duplicate keys, explicit null, and malformed references are errors.

Use `"advanced": true` for optional controls and settings with sensible defaults.
Houston groups them in a collapsed **Advanced** section after the main inputs.
Expanding or collapsing it only changes presentation: values, defaults and
validation still apply. Required fields without a value and errors reveal the
section. Use `if` separately for fields that apply only to a selected mode or
access level. Fields depending on access appear after the access selector.

Presentation blocks use `{"type":"markdown","content":"Static **Markdown**",
"if":"{{ is config.mode \"custom\" }}","order":2}` in the same field maps.
Only `type`, `content`, `if`, `order` and `advanced` are accepted; content must be nonempty.
They follow dependency and presentation order but have no input or runtime value.
Do not submit, reset, template-reference or persist them. Content is never
interpolated. Houston renders it with the shared safe documentation renderer;
raw HTML, unsafe links and unbundled images cannot execute. Conditions use the
same safe predicates as input fields and cannot inspect secrets.

Publisher settings belong to a Hub publication. Root settings belong to a connection.
Manual inputs belong to that connection and selected method. Secrets in any of
these locations remain server-only. Only active nonsecret root settings appear in
the immutable Luau `config` table. `display: "masked"` on a normal string affects
presentation only; it is not secret storage.

The immutable `auth` table contains the selected method key (`auth.method`) and,
when known, `auth.scopes`: the OAuth scopes the connection's access requested and
the provider granted, intersected with the selected method's release-declared
scope vocabulary. Undeclared upstream values and
credentials never enter this table. Nil scopes mean unknown (including manual
API tokens); an empty list means none of the declared scopes were granted.
Derive exports directly from `access`, `config` and these facts, without a second
export list. Do not infer manual token permissions from the token or probe operations
during initialization. Unknown upstream restrictions must produce clear errors
when an operation is invoked. Publication fixtures can set synthetic
`scenario.granted_scopes` to test known OAuth restrictions.

For "app install" providers whose code exchange names the installed workspace or
server, an OAuth method can bind public facts from the initial token response:
`"token_response": {"facts": {"guild_id": "/guild/id"}, "label": "/guild/name"}`.
Each fact is a required nonempty string (at most 16 facts of 256 bytes). It is
exposed as the read-only `auth.facts` table (`auth.facts.guild_id`), as
`{{auth.oauth.guild_id}}` in proxy header and query values, and as a whole proxy
path segment (see [Transport and exports](#transport-and-exports)); facts are
not allowed in hosts, OAuth parameters, database settings or `if` predicates.
`label` records authorization account metadata when no `account` request is declared;
the displayed subtitle comes only from `connection_label`.
Refreshes keep the original facts and label, so `refresh_response` cannot
declare them and its body may omit them. Reconnecting with a different value for
a bound fact is rejected and the user must add a new connection, so bind stable
identifiers only and use a repeatable `connection_label` request for display names. Fixtures set
`scenario.facts = {guild_id = "1"}`; undeclared names are rejected.

Some providers return an identity only as a query parameter on the
authorization redirect: QuickBooks sends the company as `realmId`. Bind it with
`"callback_query": {"facts": {"realm_id": "realmId"}}`, which maps each fact to
its parameter. The browser carries these values, so Houston accepts each only
as 1 to 256 letters, digits, underscores or hyphens, read before the code
exchange. The method must also declare an `account` request whose URL uses
every callback fact as a whole path segment, such as
`https://quickbooks.api.intuit.com/v3/company/{{auth.oauth.realm_id}}/companyinfo/{{auth.oauth.realm_id}}`.
Authorization succeeds only when that request succeeds with the new token, so
a connection can never bind an identity its grant cannot reach. Callback facts
then behave like token-response facts: refreshes keep them, a reconnect that
reports another value is refused, and fixtures set them through
`scenario.facts`. Account URLs may name callback facts only, always as whole
path segments after a literal `https://` origin.

Houston rejects a token whose response reports granted scopes that lack a
requested one. A provider that reports scopes unreliably, such as Discord, which
answers a `bot` install with an empty `scope`, sets `"scopes_unreported": true`
in `token_response`. Houston then keeps the requested scopes on the exchange and
the previous ones on every refresh. The flag requires `checks` that prove the
grant another way (for Discord, `{"op": "exists", "path": "/guild/id"}`), and it
cannot be combined with `scopes` or set in `refresh_response`.

Luau selects the exports from the connection's public config. Discovery is
recomputed from the current connection release, settings and authentication
facts on each request;
existing client instances must be rediscovered to refresh their function list.
Invocation still checks current configuration and grants before dispatch.
Document signatures, defaults, results and mutation behavior in the connector's
Luau `help()` function, exposed as `instance.help()`. Teach callers to read help, never
to learn signatures by issuing live send/delete probes.

Authentication methods are a map with stable keys, ordered by `order`, then key.
Declare only real alternatives in `auth`. When just one method is eligible,
the connection form shows its inputs or availability notice without an
authentication-method choice and selects it automatically when usable.
Do not add a redundant `config` field with
`options` to make people select the only authentication method. Use multiple
`auth` entries only when people have a meaningful choice of how to connect.
Manual methods declare their own inputs. OAuth methods declare endpoints and
reference a string `client_id` and secret `client_secret` field with one owner.
Connection-owned clients use `config.client_id` and `config.client_secret`: the
connection admin enters them in the connection form and registers its displayed
callback in the provider application, so each connection has a distinct callback.
Publisher-owned clients use `publisher.client_id` and `publisher.client_secret`:
the publisher registers one application whose redirect URI serves every connection
of the publication, and connection admins only authorize their account. OAuth
scopes are ordered groups of `{values: [...]}` with optional `if` predicates.
The connection form shows requested permissions by default. Set `hide_scopes: true`
on an OAuth method to hide that section. This is presentation only: Houston still
requests those scopes and validates the granted permissions. Omit the option or
set it to `false` to show the section, regardless of scope names.
OAuth exchanges and refreshes default to form-encoded bodies. Providers can select `token_encoding: "json"` and supply literal `token_headers`
when their token endpoint requires them (see the
[Notion manifest](connectors/notion/houston.json)). These headers cannot replace authentication or
transport framing headers. Credentials still stay outside Luau.

An OAuth method whose provider has an official mark sets `brand` to `google`,
`microsoft`, `dropbox`, `slack`, `notion`, `github`, `linear`, `figma`, `discord` or
`quickbooks`. Houston then renders its authorize
button as "Continue with <Provider>" with the provider's official mark and colors, as
Google's OAuth verification requires (see the
[Google Sheets manifest](connectors/gsheets/houston.json)). Slack's brand terms
allow its logo only in Slack's own artwork, so `slack` shows Slack's official
"Add to Slack" button image instead, and `quickbooks` shows Intuit's unmodified
"Connect to QuickBooks" button, as Intuit requires. Without `brand`, the button stays Houston's
primary "Authorize connection".

When users pick what to share on the provider's consent screen, an OAuth method
can declare `shared`: one request Houston sends with the new token right after
sign-in, and a JSON pointer to the array of shared items. When that array is
empty, Houston opens the connection's edit form and asks the user to authorize
again (see the [Notion manifest](connectors/notion/houston.json)). A failed
request never blocks the connection.

An omitted `auth` map permits root-secret injection without a synthetic method.
Fields activate through the bounded `if` operations `is`, `isDefined`, `allows`,
`and` and `or`; [Access](#access) describes `allows` and access references.
Dependencies precede presentation order. Missing required selectors are errors;
inactive saved values cannot satisfy references. Templates use explicit owners:
`publisher.name`, `config.name`, `auth.token.token`, or an OAuth method's
`auth.oauth.access_token`. Fallback `||` is available for values, not predicates.

Use `multiline: true` on a plain string field for a textarea. Add `format: "json"`
for syntax highlighting and live JSON syntax validation. The exact string is
preserved, but defaults and submitted values must contain valid JSON. Any JSON
value is accepted, including arrays and scalars; an optional field may be omitted,
but an explicitly empty string is invalid. Connector code must still validate the
structure and meaning before using it. Secret fields also accept `multiline: true`
for private keys and certificate chains: their controls stay concealed and preserve
line breaks. Secrets cannot use `format`; formats apply only to plain strings,
and `json` and `pem` only to multiline ones.
Multiline fields cannot use masked string display or choices.
The same metadata works for publisher, connection, and manual-auth settings.
When a JSON editor should start with an example people can change, put that JSON
string in `default`. It appears as an editable value and passes syntax validation
when the field becomes active. `placeholder` is only a hint for an empty input;
it is never a value and cannot satisfy a required field. Text and numeric inputs
also accept `placeholder_rules`, an ordered array of `{ "if": "predicate", "value": "hint" }`
rules. The first matching rule supplies the hint; otherwise `placeholder` is used.
Rules use the same predicates and public value templates as other presentation
metadata, cannot read credentials or perform requests, and never persist a default.
For example, a port hint can follow the selected protocol while an explicitly
entered port remains unchanged. A default is a real
setting that can be saved unchanged: choose a valid, useful starting document
with narrow permissions, and explain any access it grants beside the editor.
Individual string `options` also accept `if` predicates. Only eligible choices
appear or validate. When a previously selected declared option becomes inactive,
resolution uses the field's eligible `default`, if supplied; unknown values still
fail validation. Keep a safe default available for every configuration. Conditions
cannot read credentials, and changing options never alters unrelated fields.
Access row levels cannot use option conditions; condition the whole row instead.

Conditional required fields are required only while active, for example:

```json
"folder_rules": {
  "type": "string",
  "label": "Folder permissions",
  "if": "{{ is config.mode \"custom\" }}",
  "required": true,
  "multiline": true,
  "format": "json",
  "default": "{\n  \"/Handbooks\": \"read-only\"\n}"
}
```

Inactive fields are omitted from forms and runtime config; a save cannot submit
values for them. Previously saved inactive values can be reused when reactivated.
Unsaved edits to a field are discarded when its condition becomes inactive.

Use `"format": "host"` on a single-line plain string (no `multiline`, `options`
or masked display) that holds a server address: a host name such as
`db.example.com`, an IPv4 address or an IPv6 address. Scheme, path, query and user
info are refused; write international names in their `xn--` form. A field used
only as an HTTP `match.host` may end with a port, such as `dav.example.com:8443`
or `[fd7a::1]:8443`. A host that a database, IMAP or storage rule connects to takes
no port: the rule's `port` or the protocol default sets it. An IPv6 address is written in brackets when the field accepts a port, as in `[fd7a::1]`, and bare otherwise. A name whose last label is all digits must be a valid IPv4 address. Houston checks the
value when a person saves it and shows the error in their language, so help notes
need not repeat these rules. Saved values are not checked again when a connection
follows a new release. A `default` must pass the same check. The value stays a
string, read as `{{config.host}}`.

### Re-authorization

On an OAuth or Composio connection, every change a person makes to its access or
settings asks the account holder to authorize again, so they approve each change made with
their credentials. Renaming and pausing save directly, and manual methods save
any change. A config field that cannot change what Houston does with the
credential can opt out:

```json
"time_zone": {
  "type": "string",
  "label": "Time zone",
  "reauthorize_on_change": false
}
```

The validator accepts `reauthorize_on_change: false` only on config fields that
no scope group, proxy rule, auth method or other field's `if` references, so an
opted-out field can only reach connector code. Use it for presentation and
defaults such as a time zone or page size, never for a setting that narrows what
the connector may do: the connection's access rows always re-authorize. Release
upgrades are not changes a person makes: a connection follows a new release's
defaults and level mapping as described in [Access](#access).

Updating settings must distinguish omission (retain), reset (apply a declared
default), replacement, and explicit secret clearing. Saved secret values never
round-trip through forms. A method switch completes the new authentication before
it activates; failures never reuse another method's credentials.

## Transport and exports

`proxy` is a nonempty ordered array of rules containing `match`, `action`, and an
optional `if` predicate. Conditions belong on rules or individual `headers.set`
values, never on `match` or `action` themselves. Enabled rules may combine HTTP,
database, Redis and IMAP rules; the sandbox provides one global per protocol,
named after it: `http`, `postgres`, `mysql`, `clickhouse`, `redis` and `imap`.
Storage rules (SFTP, FTPS, SMB, NFS and cloud storage) have no global: they serve native volumes,
cannot be combined with other protocols, and only one may be enabled at a time. For HTTP, the first enabled rule matching the original request wins; only its action runs.
Rules never merge, rematch after changes, or fall through after errors.

```json
"proxy": [
  {
    "match": {
      "protocol": "http",
      "host": ["api.example.com", "*.api.example.com"],
      "method": ["GET"],
      "path": ["/v1/records/*"],
      "header": {"Accept": "application/json", "X-Request-ID": true}
    },
    "action": {
      "rewrite": {"strip_prefix": "/v1"},
      "headers": {
        "remove": ["SomeOtherHeader"],
        "set": {"Authorization": "Bearer {{auth.token.token}}"}
      }
    }
  }
]
```

HTTP requires `match.protocol: "http"` and a nonempty `host` array. Hosts have no
scheme or path; transport is HTTPS. One leading `*.` matches subdomains at any
depth, excluding the base hostname. Ports must match, with implicit and explicit
443 equivalent. Other wildcard positions and wildcard IPs are invalid. First-rule
priority also applies when an exact host and a wildcard both match.

For self-hosted services, a host can be one whole-value reference to a required,
unconditional string setting, as in the [WooCommerce manifest](connectors/woocommerce/houston.json).
Houston renders it when resolving each connection; the result must be one exact
origin, so wildcards, schemes and paths in the setting are rejected. Luau builds its
URLs from the same `config` value. Publisher secrets, including OAuth tokens obtained
with a publisher-owned client, cannot be sent to a host a connection controls.
Houston's egress still refuses private, loopback and link-local addresses.

Methods are `GET`, `HEAD`, `POST`, `PUT`, `PATCH`, `DELETE` and `OPTIONS`, plus
WebDAV's `PROPFIND` and `REPORT` and CalDAV's `MKCALENDAR`, which a rule matches only
when its `method` lists them.
Optional `method` and `path` arrays accept any listed value; different filter
fields combine with AND. Omission leaves that filter unrestricted; empty arrays
are invalid. Paths support exact paths, whole-segment `{id}` placeholders,
`{id}:verb` custom-method segments, and a terminal `/*` subtree wildcard. Keep separate rules when different methods allow
different path sets: combining method/path arrays permits their Cartesian product.
A segment can be exactly one OAuth fact, as in
`/api/v10/guilds/{{auth.oauth.guild_id}}/channels`: Houston renders it per
connection, so the route only reaches the bound server. An unrendered template
never matches, and a missing or unsafe value (empty, dots only, or with
characters other than letters, digits, `-`, `.`, `_` and `~`) denies the whole
rule set.
All `header` entries must match. Header names are case-insensitive; string values
match exactly and `true` means present, including an empty value. Filters are
literal and inspect caller headers before action changes.

The matched method is the method the provider runs. Houston refuses any request
that asks the provider to run another one: the headers `X-HTTP-Method-Override`,
`X-HTTP-Method` and `X-Method-Override` (compared on letters and digits, so
`X_HTTP_Method` counts), and a query parameter named `$httpMethod` (Google) or
`_method` (WordPress, Laravel, Rails), in any case or percent-encoding, including
names PHP reads as `_method`, such as `.method`. Provider-specific overrides with
other names, such as Dolibarr's `http_method`, and overrides in a request body,
such as a `_method` form field on POST, remain the connector's to reject.

For custom methods (`POST /v1/{name=items/*}:archive`, as in Google's APIs),
write the verb on the placeholder: `/v1/items/{id}:archive` matches only a segment
ending in `:archive`, with a nonempty value before it. No placeholder value,
bare or before a verb, may contain a colon, plain or percent-encoded, unless the
rule lists the parameter in `colon_path_parameters`, as LinkedIn does for URNs
in `/rest/posts/{id}`, or in `opaque_path_parameters`, which accept colons too
(a Sheets range in `/values/{range}:clear`). So a bare `{id}` never matches
`id:delete`. Each colon parameter must name a placeholder in at least one of the
rule's paths and cannot repeat an opaque one. Verbs are letters and digits,
starting with a letter. A literal segment with a colon, such
as `/values:batchGet`, needs that colon unescaped: `%3A` never selects a verb.

An API with opaque IDs can explicitly declare `opaque_path_parameters: ["id"]`
on a path such as `/records/{id}`. That parameter may contain encoded slash,
backslash, percent bytes or colons. For signed file keys, `["*"]` applies to an explicit
terminal wildcard, such as `/trusted-bucket/*`. Keep this on narrowly scoped
rules: every name must appear in each path, rewriting is forbidden, and literal
prefixes and other parameters remain strict. Matching preserves the original
escaped URL; traversal and control bytes are rejected through up to 16 decoding
passes. Other rules keep the default rejection of encoded separators and percent.

`action.headers.remove` runs before `set`. A set replaces existing values; a name
may appear in both collections. Set values are string templates only; objects
and nested conditions are invalid. For conditional injection, put a complete
conditional rule before a fallback rule. A false predicate skips the whole rule.
Only the selected action modifies headers; caller values otherwise remain intact.

For providers that only accept query credentials, use
`"action": {"query": {"access_token": "{{auth.token.token}}"}}`. This requires
a Houston deployment supporting query injection. The server selects the rule
using the original request, then renders and URL-encodes its query values.
Names match `[A-Za-z][A-Za-z0-9_-]*` and are case-sensitive. All existing values
for each configured name are replaced, and so are names PHP reads as that name
(`key[]` for `key`, `api.key` for `api_key`); unrelated values are preserved and
malformed queries are rejected. Query templates have the same secret and
publisher-recipient restrictions as headers. Keep credential names out of the
connector's arguments and URLs: secrets and prepared URLs never enter Luau.
Echoed credentials are redacted from response headers and decoded bodies.
`action.basic_auth` supplies native Basic credentials; it cannot be combined with
an `Authorization` set. `action: {}` intentionally passes a matching request
through. Signed-upload rules can explicitly remove `Authorization`.

#### Structured request-body credentials

`action.body` declares exactly one of `json` or `xml`. Only the trusted Go
transport prepares it, after the original request has selected its route.
Connector code sends empty string placeholders; neither the runtime nor an agent
receives the resolved body or signing key. Templates use the same references as
header values, and publisher-owned credentials require publisher-controlled
recipients. Native database and IMAP rules cannot declare this action.

For JSON, `json.set` is an array of `{ "path": "/apiKey", "value":
"{{auth.api_key.token}}" }`. Paths are JSON Pointers through objects; each target
must already be a string. The proxy replaces that string, rejects duplicate object
keys and ambiguous/missing targets, preserves number precision, and serializes the
result. It never searches or substitutes arbitrary placeholder text.

Set entries default to private. For a public account identifier needed in returned
label URLs, `public: true` prevents that identifier from being treated as a secret.
This flag is rejected if its value references a secret field or any auth input,
including through fallback expressions. Use a public root config field instead.
Passwords, API keys and signing keys must never use this flag.

For XML, `xml.set` is an array of `{ "path": [{ "namespace": "urn:carrier",
"name": "Request" }, { "namespace": "urn:carrier", "name": "Password" }],
"value": "{{auth.carrier.password}}" }`. Paths begin at the document root and
compare namespace URI plus local name, independently of prefix spelling. Each
must select exactly one existing text-only element. Empty paired and self-closing
elements are accepted. The proxy replaces its content with escaped text; unrelated
bytes and namespace prefixes remain intact. Duplicate targets, malformed XML,
undeclared namespace prefixes, DTDs, external entities and processing instructions
other than the initial XML declaration are rejected. A SOAP envelope must have
exactly one Body containing exactly one operation.

`xml.signatures` optionally contains one `{ "path": [...], "algorithm":
"md5_upper", "fields": [[...], [...]], "secret": "{{auth.carrier.api1_key}}" }`.
Each source and target is an exact XML path. The proxy concatenates source text
in the declared order **after** applying `set`, appends the private key, hashes
UTF-8 bytes with MD5 and writes uppercase hexadecimal to the target. Only this
legacy provider algorithm is supported; it is not a general signing API or a
security-strength claim. Keys require secret-field references. Use separate
rules for each operation's exact paths and signing order.

Body recipes accept buffered UTF-8 `application/json`, `text/xml`,
`application/xml` or `application/soap+xml`, as appropriate. Encoded request bodies are rejected. Runtime body resources are buffered by the
trusted transport after framing validation, up to the same 8 MiB limit. Limits are 8 MiB per body, depth 64, 32 set targets,
one signature and 128 signature source fields; XML has a 100,000-token limit.
Body-authenticated responses are buffered to 8 MiB after decompression. XML and
JSON scalar values are decoded before redaction, including numeric entities,
CDATA and Unicode escapes; short injected values and derived signatures are also
redacted. Malformed structured responses fail closed. These responses have their
Content-Encoding and Content-Length headers removed because their bytes changed.
Do not use body credentials for large streaming transfers.

Rule predicates may test selected-method markers and nonsecret settings. They
may also use `isDefined` for stored root, publisher, or selected manual-auth
secrets. Required credentials are validated first; absence cannot silently select
a fallback. Secret equality and managed OAuth token references are forbidden in
rule predicates, so token refresh cannot change the enabled rule set. OAuth
account headers are separate lifecycle declarations and retain their original
`{value, if?}` objects.

`rewrite.strip_prefix` strips a literal absolute nonroot prefix at a path boundary.
`/v1` maps `/v1/records` to `/records` and `/v1` to `/`; it does not match `/v10`.
The query and authority stay unchanged. A prefix mismatch fails the selected rule.
Trailing slashes, templates, wildcard/placeholder syntax, percent escapes, dot
segments, and repeated slashes are invalid prefixes.

The trusted HTTP transport retries brief 429 responses only for buffered GET and HEAD requests. POST, PUT, PATCH and DELETE are never replayed automatically, including shipment creation. After an ambiguous write failure, inspect provider state before retrying.

Unmatched requests fail before transport, and redirects are not followed
automatically. A new provider endpoint must match a host filter in the pinned
release. Origin-denial errors report the origin without its path or query.
See the [Fastmail manifest](connectors/fastmail/houston.json) for separate
authenticated API routes and credential-free download hosts.

Database rules contain only the protocol in `match` and native settings in
`action.connection`: host, integer port, database, user, password, and `tls`. The
protocols are `postgres`, `mysql`, `clickhouse` (its HTTPS interface)
and `redis`, whose database is a numeric index. Each native protocol reaches one
server per connection: the first enabled rule for that protocol wins. To use two
servers of the same protocol, create two connections. Credentials and targets cannot be overridden by Luau
query arguments. Database URLs are not accepted. Publisher credentials may be
sent only to literal or publisher-owned database targets. An `imap` rule has the
same shape without a database: host, port (default 993), user, password and
`tls`. IMAP connects with implicit TLS; STARTTLS is not supported.

An IMAP action may additionally declare `smtp` with `mode` (`tls` or `starttls`),
`connection` (the same host, port, user, password and TLS shape, without a
database), and an optional `if` predicate. SMTP uses implicit TLS on port 465 or
mandatory STARTTLS on port 587 by default; it never falls back to plaintext.
An unset or inactive SMTP mode setting defaults to `tls`. An unset or inactive
port setting uses 465 for `tls` or 587 for `starttls`.
The IMAP rule's access row must have a `send` level, for example `read` /
`draft` / `organize` / `send`. Houston resolves SMTP settings only when that row
is at `send` and the predicate holds. Make SMTP config fields conditional on the same permission so
read and draft connections need no outgoing-server credentials. Keep secrets in
the manifest; connector arguments cannot override transport credentials or hosts.
See [Email (IMAP/SMTP)](connectors/imap/houston.json) for conditional settings,
credential fallback, and separate mailbox-operation and send budgets.

Every database connection uses TLS. `tls.mode` defaults to `verify-full`, which
checks the certificate chain and host name; `verify-ca` checks only the chain
and needs `tls.ca`; `require` encrypts without checking the certificate. With an
IP address as the host, `verify-full` matches only an IP subject alternative
name. `tls.ca` holds PEM certificates that replace the public authorities. To
let a connection choose, reference a string config field that is required or has
a default while active and offers only those modes, and an optional multiline
field with `"format": "pem"`, which the form validates. A mode that can be
`verify-ca` needs `tls.ca`; see the [PostgreSQL manifest](connectors/postgres/houston.json).
Conditional TLS mode fields use `verify-full` while inactive. Unset optional or
inactive port fields use the protocol default: PostgreSQL 5432, MySQL 3306,
ClickHouse 8443, Redis 6379 or IMAP 993. These defaults apply only to absent
settings; invalid active values and prerequisite errors still block resolution.
Use conditional fields to reveal custom ports and certificates when needed.

`http.request({url, method, headers?, body?, timeoutMs?})` returns an operation
whose result has `statusCode`, `headers`, and a body Reader. All headers use
`{[string]: {string}}`; plain strings are invalid. `body` accepts bytes or a Reader.
`multipart.create({{name, body, filename?, contentType?}, ...})` returns
`{body, contentType}`: a streaming Reader and its `multipart/form-data`
Content-Type (including a random boundary). Set that Content-Type header on the
request and pass `body` as its body. Part bodies accept strings, buffers,
Readers, or readable Files. The helper takes ownership
of every Reader/File; closing or consuming the multipart Reader closes its sources.
Validation errors leave sources usable. Parts must form a nonempty dense array
of at most 128 entries, with at most 64 KiB of headers and 8 MiB of string bodies
in total. File contents stream without a size limit or temporary staging file.
`fs.open`, `stat`, `exists`, `list`, `grep`, `signedGetUrl`, and `signedPutUrl`
operate on invocation-scoped session files and return operations. `list` returns
all sorted child names or a limit error; `grep` returns `{matches, skipped, truncated}`:
a file with a NUL byte or a line over 1 MiB is listed in `skipped` with reason
`binary` or `line_too_long` instead of failing the search.
SQL protocols provide `postgres.query`, `mysql.query` or `clickhouse.query`
`({sql, params?, maxRows?, readOnly?})`, an
operation for one statement on its own connection. Postgres parameters use `$1`
and MySQL `?`, with `params` as an array; ClickHouse binds named placeholders
such as `{day:Date}` on the server, with `params` as a map like `{day = ...}`.
Parameters are strings, numbers, booleans or JSON null. Statements are read-only
unless `readOnly = false`, which needs write access. Read-only mode is the
database's own: a Postgres read-only transaction, a MySQL read-only session
that accepts only reading statements, or ClickHouse `readonly=1`. The result is
`{columns, rows, truncated, affectedRows?, lastInsertId?}`: rows are objects
keyed by column, NULL columns are absent, and `truncated` reports that `maxRows`
(default 1,000, at most 10,000) or the 4 MiB result budget stopped reading.
Postgres, MySQL and Redis return binary values, and text that is not valid
UTF-8, as `\x`-prefixed hex; ClickHouse queries select `hex(column)` instead.
Redis provides `redis.command({args, readOnly?})` for one command, such as
`{"HGET", key, field}`; a read-only command must carry Redis's `readonly` flag,
and a missing value is nil. Database errors raise `database_error` with the
server's message, or the cause of a failed connection, such as an untrusted
certificate or a refused TCP connection. These are protocol primitives, not a portable SQL interface.
IMAP provides `imap.command({command, ...})`, an operation for one mail command
on its own connection. Houston logs in, decodes MIME and owns the message IDs;
the [Email connector](connectors/imap/connector.luau) documents each command and its
options. Fields are strings, numbers, booleans or arrays of them, except the
structured `filter` object accepted by `searchMessages`. Unknown options are
rejected. `searchMessages` searches bounded folder pages and fetches matching
envelopes on the same connection, without downloading bodies; inspect its
coverage and continuation before treating an empty page as an exhaustive result.
`store`, `move`, `create`, `draft` and `discard` change the mailbox and need write
access. IMAP errors raise `imap_error` with the reason or server's message;
`searchMessages` can instead report individual folder failures in its coverage.
The `send` and `sendDraft` commands require the IMAP rule's row at `send` and the resolved SMTP
transport independently of mailbox write access. They reuse MIME composition and
reply threading, remove Bcc from the delivered headers, and never retry submission.
After confirmed SMTP acceptance, failures to save a Sent copy or remove a sent
draft return warnings alongside `sent = true`; do not repeat the send to repair
filing. A lost final SMTP response reports an uncertain outcome, not permission
to retry. Current releases use the `houston-native-v3` runtime contract.

SFTP, FTPS, SMB and NFS expose native filesystem bindings. The manifest declares
`match.protocol = "sftp"` and
`action.sftp` with `host`, optional `port` (22), `root`, `user`, optional `host_key` and
exactly one resolved `password` or `private_key`; `key_passphrase` is optional
with a private key. Credential fields reference secrets. `host_key` is a SHA256
SSH fingerprint or public-key line. When omitted, Houston pins the first server
key to the connection and rejects changes. An explicit pin verifies the first
connection too; publisher-owned credentials always require one. The server key
is separate from the account key installed in `authorized_keys`.
Only public internet destinations are
supported; configure a server account confined to the intended directory.

For SSH identities, declare a manual-auth secret field with
`"generate": "ssh_key"`. Houston generates and stores its private key and shows
only the public key for installation in `authorized_keys`. Offer this method
first, with importing an existing private key as a separate authentication
method. Ed25519 is the default; the shared setup control also offers ECDSA P-256
and RSA-4096. Only one generated-key declaration is allowed per connector, in
connection configuration or manual authentication, never publisher settings.
Generated fields cannot carry supplied values, defaults or value constraints.
Do not add a second algorithm selector to connector configuration or expose
generated private keys through public fields or functions.

FTPS uses protocol `ftp` and `action.ftp` with `host`, `root`, `user`, a secret
`password`, optional `port`, `mode` (`starttls` default or `tls`) and optional
`ca` PEM trust roots. Both TLS modes verify the hostname and certificate on both
channels. The server must implement MLST/MLSD and passive TLS transfers.
SMB uses protocol `smb` and `action.smb` with `host`, `root`, `user`, a secret
`password`, required `share`, optional `domain` and `port` (445). It requires
encrypted SMB 3.1.1. Neither protocol permits an insecure downgrade.

NFS uses protocol `nfs` and `action.nfs` with `host`, `root`, secret references
`certificate` and `private_key`, optional `port` (2049), optional PEM `ca`, and
public `uid`/`gid` integers or templates (default 65534, range 0–2147483647).
It requires NFSv4.0 over verified mutual RPC-with-TLS (TLS 1.3, `sunrpc` ALPN).
The server must restrict the client certificate to its export and user/group IDs.
Plain NFS, NFSv3, referrals and Kerberos are not supported.

HTTP-backed storage uses `match.protocol = "filesystem"` and
`action.filesystem = {"module":"filesystem.luau","root":"{{config.root}}"}`.
The module is private: omit it from `files`. Declare its HTTP rules with
`"scope":"filesystem"`; these rules are unavailable to public connector
functions. Credentials remain in manifest injection rules. The adapter receives
the resolved root through `volume.root()` and uses the same mounted filesystem,
path policies and binary-transfer limits as server storage.

The module returns these callbacks:

```lua
return {
  capabilities = function()
    return {seek = true, atomicReplace = true, uploadSizeRequired = false}
  end,
  stat = function(path) return {name = "file", kind = "file", size = 0} end,
  list = function(path) return {} end,
  read = function(path, offset, outputPath) -- stream into fs.open(outputPath, "w")
    return 0 -- number of bytes written
  end,
  upload = function(path, inputPath, size, overwrite)
    -- Stage bytes from fs.open(inputPath, "r"). Publication happens later.
    return {bytes = 0, commit = function() return 0 end, abort = function() end}
  end,
  mkdir = function(path) return {commit = function() return true end} end,
  rename = function(from, to) return {commit = function() return true end} end,
  remove = function(path) return {commit = function() return true end} end,
}
```

A filesystem adapter shares its owning execution's VM and private connection
scope. `capabilities` may discover provider
metadata; module initialization stays offline. Entries use `name`, `kind`
(`file`, `directory`, `symlink`), `size`, optional `modifiedAt` (Unix seconds)
and `version`. Mutation callbacks prepare private closures. Houston rechecks
path permissions and the connection lease before invoking `commit`; stat/list
may run between preparation and commit. Recheck captured provider IDs before
publishing. Only a commit closure may call `await(volume.publish(request))`.
Never retry an ambiguous publication; return `volume.fail("commit_unknown")`.
An `abort` closure can discard staging, but cancellation may leave provider
staging until expiry.

`uploadSizeRequired` asks Houston to spool the bounded input privately, supplying
its size and permitting seek. Reopen the input and seek explicitly before each
pass: HTTP, digest and Reader conversion consume file handles. Use
`stream.reader(file):limit(length)` for a bounded slice, `sha.sha256(file)` for hashes,
and `sha.md5(file, {encoding="base64"})` only for provider-required legacy
checksums. `volume.requestId()` supplies a per-command idempotency identifier;
`await(volume.sleep(milliseconds))` provides bounded, cancellable polling.
No arbitrary local paths are available: read/upload receive the private output
or input path. The parent retains all credentials, authorization and byte limits.

Use the common runtime Reader/Writer types for file, HTTP, checksum and codec
composition. Pass a Reader directly to `http.request` or `fd:write`; compatible
handles move bytes within the host without sending file bodies through Luau or
connector IPC. Transforms remain bounded streams even when they require a runtime
relay. Do not implement another stream abstraction inside a connector.

For an unknown-length multipart upload, convert the input with
`stream.reader(fs.open(inputPath, "r"))`, then await `input:chunk(maxBytes)`.
The result is `{reader, size, done}`: a separate, owned Reader of at most 8 MiB,
ready to pass as an HTTP body. This buffers one bounded part, not a Lua string.
The source remains usable for the next chunk; serialize calls and close it when
finished. `done` means EOF was observed; an exact-sized final part may require a
subsequent zero-sized chunk. Close unused chunk Readers. A private mutation may
retain its final chunk in the commit closure; commit, abort and session teardown
release remaining chunks. Prefer `:limit(length)` on a reopened seekable input
when its size is already known, avoiding a chunk buffer.

Reader bodies may have an unknown HTTP transfer length. When a provider requires
`Content-Length`, set it explicitly from the known `part.size` or slice length;
the runtime validates the transferred bytes against that declared length.

Test adapters with `fixture.volume("filesystem.luau", operation, args)` and an
explicit later `commit` or `abort`, mocking HTTP and files through the fixture
helpers. Pure filesystem bundles keep JSON settings scenarios alongside these
Luau behavior fixtures. Shared adapters live in `shared/filesystem`; run
`go run ./tools/filesystemgen` to package self-contained generated copies, and
`go run ./tools/filesystemgen --check` to verify drift.

File operations use canonical paths beneath the mount. Listings fail rather than
truncate beyond 10,000 entries or 4 MiB metadata; files are limited to 256 MiB.
Writes and filesystem mutations require native write access. Removal is
nonrecursive. Writes stage a sibling file before atomic replacement; SFTP needs
its POSIX rename extension, while SMB and NFS use native replacement. FTPS is
read-only. Interrupted writes can leave staging files; `commit_unknown` means
inspect the destination before retrying. Reads preserve binary bytes and fail
on known credential echoes instead of substituting text.

Optional `volumes` metadata binds the connection or named subobjects to the
configured native storage transport:

```json
"volumes": {
  ".": { "native": "storage", "root": "." },
  "files.archive": { "native": "storage", "root": "archive" }
}
```

Only SFTP, FTPS, SMB, NFS and filesystem proxies support native bindings. A binding's static
relative root narrows the configured root; `.` preserves it. Discovery derives
credential-free descriptors from the manifest and native access. Public Lua
exports cannot access private adapter callbacks or choose their credentials.
One resolved storage proxy may coexist with HTTP rules for unrelated operations,
as in SharePoint's sites, generic lists and pages. Those operations must not
provide another path to file contents or bypass the volume's permissions.

Storage proxies can replace access rows with a reusable `storage_access`
declaration. Use the shared segmented string field for Read/Write/Custom and a
conditional multiline JSON string field for custom rules, as Storage does:

```json
"storage_access": {
  "mode": "{{config.access_mode}}",
  "paths": "{{config.path_access}}"
}
```

`mode` resolves to `read`, `write` or `custom`. `paths` is read only in custom
mode and resolves to a nonempty JSON object mapping file or folder paths to
`read-only` or `read-write`. Settings are public; secrets and auth references are
forbidden. This declaration is limited to storage proxies. It is independent of
access rows for unrelated HTTP operations; a list-write permission cannot grant
file writes. Existing storage rules without it keep access-row semantics. FTPS
remains read-only regardless of configured permissions.

Paths are canonical, absolute-looking paths relative to the configured root:
`/Reports` under root `/srv/team` means `/srv/team/Reports`, and `/` means the
configured root itself. Rules include descendants; the most specific matching
component prefix wins. Unmatched paths are blocked. File rules are supported,
including destinations that do not yet exist. Use exact server path spelling;
aliases and symlinks cannot widen access. Moving or deleting a directory cannot
bypass a read-only descendant. Named volume roots narrow the same original
policy, including its protected descendants, and discovery reports each volume's
effective write capability.

Strict connection resolution rejects duplicate JSON keys, invalid values, empty
policies and malformed paths before saving. Policies are bounded to 64 KiB and
64 rules; paths to 4096 bytes and components to 255 bytes. Paths cannot contain
dot segments, repeated/trailing slashes (except `/`), backslashes or controls;
SMB also rejects its reserved names and filename aliases. Custom policies exclude
components beginning with `.houston-upload-`, ignoring case, to protect native
staging files; custom rules cannot grant them. Global Read/Write authorizes all
entries under the configured root, including staging data. Draft resolution keeps
incomplete forms usable without granting native authority.

Root scripts use `await(fs.mount(connection))` or
`await(fs.mount(connection.files.archive))` and pass the returned `.path` to
ordinary file consumers. Copied or forged tables cannot grant mounting authority.
Connector code cannot mount connections or inherit the root's mounts.

A native-only bundle omits `files` and can provide literal manifest `help` (up to
64 KiB). Houston combines that text with native filesystem guidance for the
connection's `help()`. Optional `files` entrypoints can add ordinary functions
and configured function help, but storage protocols expose no raw native request
primitive to Lua. Do not write wrappers for native filesystem operations.

Native-only bundles use `tests/*.json` publication scenarios with `scenario`
configuration/authentication/access, expected `protocol`, an exact `volumes`
descriptor map and optional expected `public_config` fields (`null` asserts an
absent field). Custom policies assert the exact resolved `path_access` map.
A `scopes` array asserts the requested OAuth scopes for that configuration.
A scenario's `settings_error` can check a refused configuration.
Cover every auth method and proxy alternative, plus read and write access when
declared. These checks execute resolution and descriptor projection in Go and
need no Lua runtime. Bundles with Lua entrypoints retain their Lua behavioral
fixtures and configured function/help checks.

Server storage and Dropbox/Google uploads stream in bounded chunks. OneDrive and
FlashDrive uploads require the total size first, so Houston uses a bounded private
temporary file, immediately unlinks its name and closes it on every exit. Read seeks
reopen at a native offset and provide no snapshot guarantee; FTPS cannot seek.
Writes cannot seek and require native atomic replacement, so FTPS mounts are
read-only. Explicit close publishes the remote staging file after fresh
authorization; abandoning a file never requests commit. Uncertain publication
returns `commit_unknown` and must not be retried automatically. Revocation and
configuration changes cancel native sessions. Root scripts use `fs.mkdir`,
`fs.rename`, `fs.remove` and `fs.copy` for mutations and transfers. Do not return
credentials or provider handles through optional exports.

Initialize JSON arrays with `json.decode("[]")`, including arrays that may be
empty. A plain empty Luau table encodes as a JSON object. For example,
`local folders: {{id: string, name: string}} = json.decode("[]")` preserves the
array shape when an account has no folders. Behavioral fixtures must cover both
empty and populated results for array-valued operations.

Access is chosen per connection ([Access](#access)). A bundle omits what the
chosen levels do not allow:

```lua
local exports = {read = read}
if houston.allows("data:write") then exports.write = write end
return exports
```

Export selection must be deterministic. Routes do not infer write permissions,
and arbitrary SQL text is not a domain interface. Connection grants, which decide
who may use a connection, and provider/database grants remain part of authorization.

## Configured exports, help, and provider validation

The connector Luau is the sole authority for configured functions and their help.
Return only functions enabled by the connection's access and public
configuration: every caller granted a connection gets exactly what it is
configured for. A policy setting, such as a folder list, is enforced on each
operation.
The same configured Luau serves discovery and execution. Native dispatch checks
the connection's approved local policy and short-lived authorization lease before
each transport request. Renewal reads current authority within the lease's
60-second limit. Changed settings, credentials or publisher configuration make
the binding stale and require a fresh execution; renewal cannot expand its
exports or access. Do not infer permission from function names or HTTP verbs.
Provider and database grants remain authoritative.

Supply structured `help` metadata for precisely the configured functions: a
nonempty `text`, local `functions` records with descriptions, JSON Schema input
schemas and valid examples, optional `outputSchema`, and optional prose `sections`.
Input schemas require an object root. Output schemas describe one returned value,
including objects, arrays, scalars or unions; fixtures validate the actual value.
For an opaque Reader or Writer, annotate that schema leaf with
`["x-houston-type"] = "reader"` or `"writer"`. Do not add a JSON `type` or other
validation keywords to the same leaf; descriptive metadata is allowed. For
example, `properties = {body = {["x-houston-type"] = "reader"}}` describes a
Reader field. Ordinary JSON schema rules still validate surrounding objects,
arrays and scalar values. Validation checks the real runtime value without
reading or closing it; a table containing a handle ID does not satisfy the
contract. Use real streams in behavioral fixtures, including passing one
connection's returned Reader into another connection's input.
Input examples encode Reader leaves as strings of example bytes and Writer
leaves as strings of output paths. Help and `fixture.example(...)` render those
positions as `stream.concat({"example bytes"})` and
`await(fs.open("example-output.bin", "w"))` respectively, including nested
objects, arrays and local schema references. These strings are documentation
inputs only; an actual call must supply the runtime stream value.
Keep multiple-return APIs and describe them in prose. A pure zero-argument
producer may return the same metadata. Describe each function's accepted parameter
types, required fields and defaults, and concrete return shapes. Use positive
contracts and short valid examples. Avoid catalogs of hypothetical incorrect
inputs or outputs: they cannot be exhaustive and add little value to agent context.
Include pagination and provider caveats that affect correct use. Houston
evaluates help with native transports disabled and excludes it from the callable
operation list. Help must be deterministic and must never probe credentials or
call a provider. Keep README documentation for humans; agent help comes from Luau.
There is no operation classification sidecar or exported metadata registry.

Large connectors can group operations into plain namespace tables. Each namespace
owns its local help and may contain child namespaces, up to eight levels. Every
namespace and its parent supplies help metadata. For example:

```lua
local websites = {help = {text = "Manage websites.", functions = {}}}
websites.help.functions.list = {
    description = "List websites.",
    inputSchema = {
        type = "object",
        properties = {page = {type = "integer", minimum = 1}},
        examples = {{page = 1}},
    },
}
function websites.list(options)
    return listWebsites(options) -- The connector's private request helper.
end
return {
    websites = websites,
    help = {text = "Analytics.", functions = {},
        namespaces = {websites = "Manage websites."}},
}
```

Scripts call `connection.websites.list({page=1})`. Connection `help()` shows immediate
functions and namespaces; `connection.websites.help()` shows that namespace's
index, and `.help({section="list"})` shows runnable examples and essential contracts.
Use `.help({section="list.schema"})` for complete input/output schemas. Each scope's
`.functions` and `.namespaces` lists its immediate children. Namespace summaries
come from child help text unless supplied in the optional `help.namespaces` map.
Omit disabled operations and their documentation together, and omit namespaces
with no enabled operations. Namespace export tables must be plain and acyclic;
names cannot contain dots. Nested scopes reserve `help`, `functions`, and
`namespaces`; root connection metadata names also remain reserved at the root.

Fixtures call the same nested tables and use qualified names such as
`fixture.example("websites.list")` for schema examples. Internally, discovery and
invocation identify leaf operations by these qualified paths; native access and
transport checks apply to every leaf. Legacy flat exports and string help remain
supported. New and substantively reworked connectors use structured records.
Namespace-bearing fixtures also expose scoped `help`, `functions`, and
`namespaces` for testing discovery. Existing flat fixtures retain their
operation-only table; production connections always have discovery metadata.

Provider functions validate their arguments and upstream responses. Keep plain-data
boundaries, nonempty IDs, finite safe integer sizes, explicit empty arrays, unique
folder IDs, provider errors and deterministic sorting covered by fixtures.
General Luau typechecking and native transport restrictions still apply.
Standardized cross-provider interfaces are deferred until actual portability needs
justify them. Connectors do not declare `implements`.

Name operations, arguments and result fields after the API the connector wraps,
keeping its shapes, so the provider's documentation still applies. Fastmail
follows JMAP (`to={{email, name?}}`), Outlook follows Microsoft Graph
(`toRecipients`, `comment`), and connectors that build MIME use header names such as
`replyTo` and `inReplyTo`. Give a convenience without a provider equivalent a
plain name, and never reuse a provider name for something else.

### Using MCP as a backend

Prefer a provider's standard API (HTTP or another supported protocol) with
Houston-owned OAuth or an API key when it offers the required capabilities.
MCP with simpler setup is preferred over requiring a user-owned OAuth application;
see the [preference order](#authentication-preference). Treat MCP as an
implementation detail of an ordinary connector. Expose stable domain functions
such as Bump's `listFriends`, `getProfile` and `getLiveStatus`, with documented
arguments, result fields, pagination and effects. Do not make callers discover
tools and pass provider tool names to a generic `callTool` function.

Establish the mapping from the provider's official documentation or authenticated
tool schemas during development. Pin that mapping in the bundle and validate
inputs before calling the provider. Keep initialization, capability negotiation,
sessions and protocol envelopes in a private transport helper; initialization and
`help()` must still work without network requests. Do not add Discover/Execute
access modes merely because the backend uses MCP. Declare access choices only
when they represent meaningful service permissions that the connector enforces.

Return ordinary domain data: unwrap structured results or documented JSON text
responses, preserve identifiers, nulls and pagination, and translate tool-reported
failures into normal operation errors. Describe the service's benefit in its
manifest, README summary and agent help (for example, user and friend location
information), rather than advertising the transport. Test domain arguments and
results as well as authentication and protocol behavior. See the
[Bump connector](connectors/bump/connector.luau) for an example.

## Documentation and recommended manifest layout

Treat the overview, setup instructions and config form as one guided experience.
**The connection setup card is a form, not a reference manual.** People should
be able to start connecting without scrolling through introductory prose.
Use [Gmail](connectors/gmail/README.md) and
[Dropbox](connectors/dropbox/README.md) as the default examples: a short benefit
summary and a brief introduction.
Use [FlashDrive](connectors/flashdrive/houston.json) for guidance beside inputs
that follows the current choices. Follow this style for new and reworked
connectors; existing connectors can adopt it incrementally.

Write the shortest useful README and SETUP. README answers “What can my AI do,
and what access am I granting?” SETUP answers “How do I connect my account?”
Callable signatures, examples, response shapes and agent workflows belong in
`help()`, even when that reference is long. Do not repeat them in user docs.

Prefer **your AI** in descriptions and explanatory form copy. It includes both
assistants and agents without requiring people to know the distinction. Avoid
“your AIs” and “AI tools” as umbrella terms. Keep **agent** where its precise
meaning matters, such as technical documentation or an authorized client's
permissions. Houston is already the context: mention it only when needed to
explain a distinction, destination or action.

Use README frontmatter `description` for a single short, concrete sentence about
the benefit. For example: “Give your AI access to your FlashDrive folders, with
fine-grained access control.” Avoid feature inventories, protocol names and
implementation details in this summary. The README body should use one title and
normally two or three short sentences: what your AI can do,
how to connect, and any essential access consequence. This is the default, not
an invitation to fill a word budget. Do not put operation inventories, protocol
explanations, runtime architecture, security reassurance or usage tutorials in
the introduction. Add a capability list only when it helps someone choose access.

README and SETUP, when present, appear before the config form. Reserve SETUP for
prerequisites people must understand before starting; omit it when all guidance
belongs with individual inputs. Favor explanations immediately **after the input**
they describe, so people can start filling in the form without reading and
remembering a long introduction. Put the link for creating an API key below the
API-key input, and the instructions for finding an ID below that ID's input.
Do not repeat those instructions in SETUP. A short hint after Name can explain
that it is a freely chosen label, with an example that helps people recognize
what they are connecting. Labels name the input in a few words; guidance explains
what to enter, how to find it, or what a choice changes.
Most inputs need no prose. When a hint is needed, aim for one short sentence with
one actionable fact; do not attach a paragraph to every field. Omit hints that
only repeat the label or a format already clear from the example. Do not repeat
the same fact in the overview, SETUP and field hints.
The shared UI styles labels, spacing and Markdown; never add HTML, manual spacing
or styling to a manifest to create visual hierarchy.

Use **bold** sparingly for important terms, short lists for parallel choices,
and fenced code only for something the person must copy during setup, such as a
provider-required JSON access policy. Assume database users know how to manage
roles and grants: a short permission hint is enough; do not include role-creation
tutorials or sample SQL grants. Link provider documentation when needed.
Keep prerequisites and consequences essential to the selected setup visible. Avoid repeated
credential-security boilerplate and generic error lists. Preserve every fact
necessary to connect safely; brevity is not a line-count quota.

Use `advanced: true` for uncommon form controls, such as TLS settings, with any
necessary guidance beside those controls. Do not add a prose-only **Advanced**
section merely to hide lengthy explanations. Remove background that does not
help people configure the connection, or link its reference documentation.

Place each detail where it is useful:

| Detail | Where it belongs |
| --- | --- |
| Benefit and next setup step | Brief README introduction |
| Where to obtain a key or a required permission | Hint beside the relevant input, conditional when appropriate |
| A restriction affecting the selected access, such as read-only support | Visible beside the relevant choice |
| Necessary compatibility details or troubleshooting | A short relevant hint or a link to reference documentation |
| Function signatures, file operations, code examples and runtime mechanics | `help()` or technical documentation |

For example, use “Get the SHA256 fingerprint from your server administrator.”
beside a host-key input. Keep the explanation of verification, key rotation and
transport internals out of that hint. Moving a long paragraph below an input
does not make the setup card concise.

### Guidance that follows the current settings

Prefer conditional Markdown blocks over paragraphs explaining every possible
configuration at once. Use `type: "markdown"` with `content`, `order` and optional
`if` alongside input fields. Put field guidance directly after its input; place
a warning before a choice only when it must be understood first. Give each note
one purpose and remove it when it no longer applies. For example, a write-access
choice should reveal the required provider permission; a custom-folder choice
should reveal its JSON editor and explanation together. Examples and initial
values must agree with the active mode. Use `default` for an editable starting
document, keeping it visible with its consequences and limited to the intended
scope. Conditional defaults take effect only while their field is active; never
use a broad access grant merely to illustrate the JSON format.

This config excerpt keeps credential guidance relevant to a boolean choice:

```json
"config": {
  "allow_changes": {
    "type": "boolean",
    "label": "Allow file changes",
    "default": false,
    "order": 1
  },
  "read_help": {
    "type": "markdown",
    "if": "{{ is config.allow_changes false }}",
    "content": "Your AI can read files. A read-only API key is sufficient.",
    "order": 2
  },
  "write_help": {
    "type": "markdown",
    "if": "{{ is config.allow_changes true }}",
    "content": "Your AI can also change files. Create an API key with **Read-write** access.",
    "order": 2
  }
}
```

Use `is` for a selected value or toggle, `isDefined` for the presence of a public
value, and `and` / `or` to combine conditions. Keep provider permission names
accurate. A selected write mode does not prove the supplied key can write.
Markdown is static text selected by conditions, not a template interpolating
entered values. It is presentation only, never a submitted or runtime setting;
conditions cannot inspect secrets. Use short `description` text for simple
unconditional hints, and Markdown when formatting or state-specific guidance helps.

Review the initial state and every meaningful mode, toggle and value-dependent
branch, including switching back. Check that the right fields and notes appear
together, important prerequisites stay visible, and hidden settings do not
contradict the active explanation. Use behavioral fixtures for conditional
visibility and access; do not freeze editorial wording in tests.

### Rendering and documentation boundaries

Preview both the Hub description and connection setup at desktop and mobile widths.
Review the whole card, not just each sentence: can someone reach the first input
quickly, and does every visible note help them complete the current setup? Remove
repetition and fold secondary detail before considering the connector ready.
Check headings, lists, quotes, links, code blocks and folded sections using Houston's
shared Markdown renderer and design tokens. Long code and tables must scroll within
the document without widening the page. Raw HTML is disabled.

Official examples should order root fields as `schema_version`, `name`,
optional `warning`, `verification_key`, `files`, `icon`, `config`, `auth`,
optional `publisher`, then `proxy`. Omit unused optional sections. This is a readability convention; every
legal JSON property order validates. Formatting should preserve the source order.
Use adjacent `README.md` (optionally with `description` frontmatter for a card
summary) for a short, appealing overview of what people can do with the connector.
Describe useful capabilities, access choices, limits, and costs in plain language.
User-facing documentation and forms must not teach agent usage: no Lua/Luau,
`help()`, callable function names, request or response shapes, pagination examples,
or MCP instructions. This applies to README content and frontmatter, `SETUP.md`,
inline descriptions and setup, and configuration labels and descriptions.
Credential names and provider permissions belong in setup when people need them
to connect. Keep these surfaces focused on capabilities, access choices and
account setup. Agents discover usage through MCP initialization, system
instructions and the connector's Luau `help()`; preserve programming examples
and caveats there.

Use `SETUP.md` for account preparation that spans the form or must happen first,
such as choosing an authentication approach or registering a provider application.
Keep credential links and field-specific permission instructions with their inputs.
State prerequisites explicitly, including whether a
provider developer app is required and whether users can select an existing app
or must create one. Verify credential labels against the provider's current
console and link its official instructions; do not assume an old tab name still
exists. Both files address people using an already registered
connector. Do not put repository publication, publisher settings, builds or
deployment instructions in any connector folder. The Hub renders the README as
the public description. Inline `description` and `setup` remain supported
fallbacks, but need not duplicate those files.

Use the optional root `warning` for a short Markdown notice about something
that currently degrades the experience, such as a provider approval that is
still pending. Houston shows it prominently on the Hub page, the setup form and
each connection's page. Remove it once the limitation no longer applies.

Keep the common setup steps first. A heading named `Advanced` (or starting with
`Advanced ` or `Advanced:`) becomes a collapsed expandable section in Houston,
ending at the next heading of the same or a higher level. This rendering support
is not a reason to add prose-only sections; prefer actual advanced form controls.
Markdown formatting, links, and bundled images still work; raw HTML stays disabled.

OAuth connectors show a reserved callback URL as soon as account setup opens,
before client credentials are entered. Put copying that URL into the provider's
app settings before entering the client ID and secret in your instructions.
Unfinished reservations expire after 24 hours or are discarded on cancellation.
Completed connections keep their callback URL when reauthorized.

## Tests and publication

Keep provider-specific assertions in the bundle. A fixture may return
`{contract = function(m) ... end}` to exercise the real Go manifest engine from
Luau. This runs in the same bounded Luau VM as behavior fixtures, with synthetic
values and no network, files or stored credentials. Contract fixtures supplement
operation fixtures; they do not count toward auth-method or proxy-rule coverage.

```lua
return {
    contract = function(m)
        local connection, err = m.resolve(nil, nil, {token = "fixture-token"}, "token")
        assert(connection and not err, tostring(err))
        m.routes(connection, "Bearer fixture-token", true, {
            "GET https://api.example.com/items",
        })
        m.routes(connection, "", false, {
            "POST https://api.example.com/items",
            "GET https://api.example.com.evil.test/items",
        })
        m.rejectOverrides(connection, {"GET https://api.example.com/items"})
    end,
}
```

The shared helpers are in [tools/conformance/contract.luau](tools/conformance/contract.luau).
They contain no provider names or registration lists.

| Helper | Purpose |
| --- | --- |
| `m.raw`, `m.modules` | Parsed manifest and bundle source text |
| `m.resolve(publisher, config, authConfig, method, access?)`, `m.draft(...)` | Resolve submitted inputs or an unfinished setup form; return value and error. Rows missing from `access` take their defaults |
| `m.recipe(connection, method, url, headers?)` | Select the production HTTP proxy recipe |
| `m.prepare(recipe, connection.Context, headers?)`, `m.prepareUrl(recipe, connection.Context)` | Check injected headers and rendered query credentials |
| `m.prepareBody(recipe, connection.Context, body)` | Prepare JSON/XML text using synthetic fixture credentials; returns prepared text and error. This helper exists only in the contract harness, never in connector/runtime code |
| `m.database(connection, protocol?)`, `m.credentials(connection.Context)` | Resolve a native connection (name the protocol when there are several) or check required credentials |
| `m.routes(connection, authorization, allowed, routes)` | Assert route selection and replacement of a forged Authorization header |
| `m.rejectOverrides(connection, routes)`, `m.refused(connection, reason, routes)` | Assert method-override rejection or a matching refusal reason |
| `m.exports(config, method, scopes?, facts?, access?)` | Inspect actual configured exports and help, including initialization errors |
| `m.endpoints()`, `m.endpointRules()` | Read a uniform endpoint table and compare each record's `access = "row:level"` requirement with its manifest route's `allows` gate |

Resolution uses the production Go result fields, such as `Context`,
`PublicConfig`, `Scopes` and `Proxy`; manifest declarations use their JSON names.
OAuth fixtures may fill `connection.Context.Auth[method].access_token` with a
synthetic token before preparing a request. Empty scope tables mean an explicitly
empty grant; omitted scopes mean the grant is unknown.

From this public Hub checkout, with a matching runtime binary and analyzer:

```sh
go test -count=1 ./...
go run ./tools/validate connectors/fastmail
```

Replace `connectors/fastmail` with a bundle directory, including one outside this
repository. Omit the argument to check all bundles. No provider credentials are
needed. Public CI checks the shared manifest and image packages and the source
policy; full behavioral validation also needs the runtime binary.
From Houston, `go -C tools/runtime run . test-connectors` builds the runtime and
checks the Hub. Publication runs the same manifest, icon, type, configured-help
and fixture validation.

Set `HOUSTON_RUNTIME` to a newly built Houston service runtime and put the pinned
`luau-analyze` on `PATH`. A fixture returns a table with `scenario`, optional
public `access` and `config` overrides, optional `configure`, and `run`. The
scenario contains synthetic `publisher`, `access`, root `config`, `auth_method`,
and selected `auth_config` inputs, plus optional `granted_scopes` and OAuth
`facts`. Access rows a fixture omits take their defaults.
Houston resolves settings, including a database rule's connection, through
the production manifest contract before
projecting only active nonsecret root values into the fixture VM. A
fixture whose settings must be rejected sets `scenario.settings_error` to part of
the expected message and omits `run`. Include every
declared auth method, enabled proxy rule, and intended enabled/disabled surface.
Eligibility coverage does not establish which rule wins; matcher tests separately
cover rule order, request filters, and action behavior.
Fixtures assert actual provider arguments, responses and behavior. Publication
checks deterministic configured exports and help, and requires fixture scenarios
covering each authentication method and enabled proxy rule. The configured Luau
exports and the access-gated proxy rules together determine what a connection
can do; there is no operation-access metadata sidecar.
Initialization is also checked without fixture transport mocks.
`configure` supplies synthetic
native responses before the real bundle initializes; it is a test-only environment.
Test actual helpers and exports, not replacement helper implementations.
`fixture.operation(value)` and `fixture.reader(bytes)` construct real native
completed operations and Readers for synthetic provider responses;
`fixture.files()` provides isolated file storage with the production File API.
These helpers exist only in publication fixtures. Keep `await` and the stream
methods native so fixtures exercise the same completion and ownership boundaries.

```lua
return {
    scenario = {publisher = {}, config = {}, auth_method = "", auth_config = {}},
    configure = function()
        http = {request = function(req)
            assert(req.url == "https://api.example.com/items")
            return fixture.operation({statusCode = 200, headers = {},
                body = fixture.reader(json.encode({items = {{id = "one"}}}))})
        end}
    end,
    run = function(exports)
        assert(exports.listItems().items[1].id == "one")
    end,
}
```

In Hub, register a repository, revision and manifest path. Registration assigns
identity; manifests do not contain an ID, repository, release or callback URL.
Several publishers may register the same source with isolated settings. A source
verification challenge is optional evidence of source control, not permission to
borrow credentials. Fresh catalogs are empty until explicitly registered. Local
source registration uses Houston's development-only source adapter and the same
validation/release pipeline; see the main repository's local-development guide.

## Access

A connector declares what a connection may do as an access matrix: the top-level
`access` array of rows, each set to one level per connection. The setup form shows
one row per resource with a segmented control, and agents see the chosen levels.
Access is separate from settings: a grant decides who may use a connection, the
access matrix how much of it.

```json
"access": [
  {
    "name": "code",
    "label": "Code and releases",
    "description": "Files, branches, commits, merges and releases.",
    "levels": [
      {"value": "none", "label": "None"},
      {"value": "read", "label": "Read"},
      {"value": "write", "label": "Write"}
    ],
    "default": "read"
  }
]
```

- Levels run from least to most access, and each level includes the ones before
  it. `none`, when present, comes first. Rows have 2 to 5 levels, and a manifest
  at most 32 rows. Every row needs a `default`, which new connections start from.
- A row may declare `if`, using the same predicates as config fields. For
  example, `{{ or (is config.mode "read") (is config.mode "write") }}` shows
  a row only in those modes. Conditional rows must include `none`: when the
  condition is false, Houston hides the row and resolves its access to `none`,
  even if submitted or saved access requested more. Scopes, proxy rules and
  connector code receive that effective level. Switching back in the setup form
  leaves the row at `none` until the user chooses otherwise. Config fields and
  access rows resolve in dependency order; dependency cycles are rejected.
- Use `none`, `read` and `write` with the labels None, Read and Write. Add an
  intermediate level only for a real step, such as `draft` (label Draft) between
  read and write for mail. Capabilities that are not steps of one ladder, such as
  reacting and posting, are separate rows.
- A connector with one kind of access declares one row named `data` with label
  Access and levels `read` and `write`, default `read`.
- Without `access`, a connection has no access choice: every declared route and
  export is available.

Predicates read rows two ways:

- `{{ allows access.code "write" }}` holds when the row's level is at or above
  `write`. It is valid in every `if` except publisher fields, and it is the only
  form for proxy rules, header values, auth methods and config fields, so raising
  a level can only enable rules and lowering one can only disable them.
- `{{ is access.code "read" }}` holds at exactly that level. It is valid only on
  OAuth scope groups, for providers whose read and write scopes replace each other
  (`drive.readonly` or `drive`). Cumulative providers use `allows` on scopes too.

An OAuth method that declares scopes must request at least one for the chosen
levels; a connection that lowers every row to `none` is refused with a message
asking to raise one.

Combine requirements with `and`:
`{{ and (allows access.code "write") (allows access.conversations "write") }}`.
Use `or` for alternatives, for example
`{{ or (is config.mode "write") (is config.mode "custom") }}`. Both require at
least two parenthesized operands, may nest, and check every referenced dependency
before evaluation; an invalid dependency fails closed even if another branch
would make the result true.

In Luau, the read-only `access` table holds each row's level (`access.code ==
"write"`), and `houston.allows("code:write")` checks requirements written as
space-separated `row:level` pairs, all of which must hold. Use `houston.allows`
rather than comparing levels by hand. An endpoint table annotates each record with
the same syntax, `access = "code:write"`, and `m.endpointRules()` checks that
its route carries the matching `allows` gate. Records without `access` are
available at every level.

A native rule (databases, Redis, IMAP, SFTP, FTPS, SMB, NFS) is gated by one access row with a `read`
level: the row its `access` field names, or the manifest's only row. A manifest
with several rows, or with HTTP rules, must name it; native rules may share a row or use their own.
Houston allows a rule's native mailbox/data writes only when its row is above `read`, so a `draft`
level between read and write permits the writes the connector's own code then
restricts. At `none` the native rule is off, so a connection can serve only its
other rules. Without a row, native writes are refused unless a storage rule
declares `storage_access`; that declaration uses the native path policy described
above instead of access rows.

```json
"proxy": [
  {"if": "{{ allows access.events \"read\" }}", "match": {"protocol": "http", "host": ["calendar.example.com"]}, "action": {"basic_auth": {"username": "{{auth.app_password.username}}", "password": "{{auth.app_password.password}}"}}},
  {"access": "mail", "match": {"protocol": "imap"}, "action": {"connection": {"host": "imap.example.com", "user": "{{config.address}}", "password": "{{auth.app_password.password}}"}}}
]
```

Houston enforces access in the proxy and, through the exports, in connector code.
When a row selects OAuth scopes, the provider enforces it too, and the setup form
says "Enforced by <provider>" for it. Any access change on an OAuth or Composio
connection, up or down, asks the account holder to authorize again (see
[Re-authorization](#re-authorization)).

A manual method can link to the provider's token page with the chosen access
filled in. `setup_url` is a literal HTTPS URL, which may carry fixed query
parameters, and `setup_params` maps query parameters to rows; Houston appends each
row's level except `none`. Level values must therefore match the provider's values:

```json
"setup_url": "https://github.com/settings/personal-access-tokens/new?name=Houston",
"setup_params": {"contents": "code", "issues": "conversations"}
```

`houston.seal(value)` returns an opaque encrypted token, and `houston.unseal(token)`
returns the original plain JSON value. These synchronous connector-only helpers
are intended for provider cursors and job handles that must carry an authorized
folder or operation between calls. They are forbidden during initialization and
`help()`, count toward the native operation limit, and use normal cancellation.
JSON values are limited to 64 KiB encoded, tokens to 96 KiB. Tokens are bound to
the connection, release, and settings/authentication generations; changed access
configuration or account authorization invalidates them. Opening a token does not
authorize its operation: validate its purpose and the configured policy
again before using its provider handle. Keep tokens outside errors and logs.

## Runtime examples

These snippets run inside connector functions. Replace the illustrative URLs and
provider fields with the service's actual API and declare their routes in the
manifest. Initialization and `help()` must stay free of I/O. Use small local
helpers for repeated protocol behavior; keep public operations and provider
semantics visible instead of building a generic SDK framework.

### JSON requests, errors and pagination

Validate caller arguments before issuing provider requests. Use the
connector-only `houston.invalidArgument(message)` helper to name a bad argument
and how to repair it. It accepts one nonempty UTF-8 string of at most 800 bytes
and never returns:

```lua
local function requiredText(value: any, name: string): string
    if type(value) ~= "string" or value == "" then
        return houston.invalidArgument(name .. " must be a nonempty string")
    end
    return value
end
```

The invocation responds with HTTP 400 and `kind: "invalid_argument"`; request
diagnostics remain warning or lower. Rethrowing the original error preserves
the classification; stringifying it does not. Keep plain assertions for internal
invariants, because an assertion may signal a connector defect. Keep
`houston.fail` for structured provider failures, as shown below. Do not classify
provider or transport failures as bad arguments just because no HTTP response
was received.

```lua
local function responseJSON(response: HttpResponse, operation: string): any
    if response.statusCode < 200 or response.statusCode >= 300 then
        local snippet = await(response.body:readPrefix(512))
        return houston.fail({
            operation = operation,
            layer = "upstream",
            upstream_status = response.statusCode,
            retryable = response.statusCode == 429 or response.statusCode >= 500,
            message = if snippet == "" then "Provider request failed" else snippet,
        })
    end
    return json.decode(await(response.body:readAll()))
end

local function getItem(id: string, opts: {fields: string?}?)
    local query = if opts and opts.fields then "?fields=" .. url.encode(opts.fields) else ""
    local response = await(http.request({
        method = "GET",
        url = "https://api.example.com/items/" .. url.segment(id, "id") .. query,
    }))
    return responseJSON(response, "getItem")
end

local function listItems(opts: {cursor: string?}?)
    local response = await(http.request({
        method = "POST",
        url = "https://api.example.com/items/query",
        headers = {["Content-Type"] = {"application/json"}},
        body = json.encode({cursor = if opts then opts.cursor else nil, limit = 50}),
    }))
    local page = responseJSON(response, "listItems")
    assert(type(page) == "table" and type(page.items) == "table",
        "Provider returned an invalid item page")
    return page -- Preserve the provider's continuation cursor; fetch one page.
end
```

`url.encode(value)` percent-encodes every byte outside RFC 3986's unreserved
characters; use it for query names and values. Numbers and booleans render as
`tostring` does. `url.segment(value, name?)` encodes
one path segment and raises `invalid_argument` for an empty value, a dot-only value
such as `..` (or only dots and spaces, also before a `;`, `?` or `#`), `/`, `\`, `%`, control characters, values whose
NFKC form contains those (such as U+FF0E), invisible format characters, best-fit
separator look-alikes (such as U+00A5) or invalid UTF-8, naming `name`
but never echoing the value. A value over 16 KiB raises `limit_exceeded`. Pass every caller-supplied path ID through it, or check
it against a strict format such as `^[%w_%-]+$` or a numeric ID, so an ID cannot add
path or dot segments. To keep a connector's own error text, wrap it:
`local ok, segment = pcall(url.segment, id)`.
Opaque IDs that may contain separators, such as Notion property IDs, use
`url.encode` and an `opaque_path_parameters` proxy rule instead.

`base64.encode(data, {url?, pad?, wrap?})` returns RFC 4648 text: `url = true`
selects the URL-safe alphabet, `pad = false` omits `=` padding and `wrap = true`
breaks MIME lines at 76 characters with CRLF. `base64.decode(data)` accepts either
alphabet, with or without padding, ignoring whitespace, and raises
`decoding_error` for other characters or a truncated length. A byte string or
buffer converts to a string. A Reader or File converts lazily to a Reader that
takes ownership of it, as `gzip.encode` does; a streamed decode accepts exactly
what a string decode does and raises `decoding_error` on read.

`json.decode(data)` decodes a string or buffer at once, and returns an operation
for a Reader or File, reading at most 8 MiB: `await(json.decode(response.body))`
replaces `json.decode(await(response.body:readAll()))`. It raises
`decoding_error` for malformed JSON; `json.encode` raises `invalid_argument` for
a value it cannot represent and `limit_exceeded` for one too large or deep.

`sha.sha1(data, {encoding?})`, `sha.sha256(data, {encoding?})` and
`sha.sha512(data, {encoding?})` return the FIPS 180-4 digest of a byte string or
buffer, or, for a Reader or File, an operation that reads it to its end and gives the
digest:
lowercase hex by default, `encoding = "base64"` for standard padded base64 or
`"raw"` for the digest bytes. They raise `invalid_argument` for other data,
options other than `encoding`, or another encoding. These are plain digests, not
signatures; use SHA-1 only where the provider requires it.

`tz` converts times with the IANA time zone database bundled with Houston; there
is no clock. `tz.toUtc(zone, "2026-12-07T09:00:00")` returns
`"2026-12-07T08:00:00Z"` for `"Europe/Paris"`: a wall time skipped by a daylight
saving change uses the offset before the gap, and a repeated one takes the first
occurrence, as RFC 5545 specifies. `tz.toLocal(zone, instant)` returns the wall
time with its offset, such as `"2026-07-01T08:00:00-04:00"`; before about 1900,
local mean time offsets carry seconds (`+00:09:21`). Instants are
`YYYY-MM-DDTHH:MM:SS` followed by `Z` or `±HH:MM`, without fractions.
`tz.vtimezone(zone, fromUtc)` returns an iCalendar VTIMEZONE component valid from
that instant, with yearly RRULE observances where the zone follows a rule; it
lists 40 years of transitions, and a rule still in force then continues without
end. Zones are IANA names, including `UTC` and `Etc/GMT+5`; Windows names and
offsets such as `+01:00` raise `invalid_argument`. Results depend on the database
shipped with the Houston release, not on the host.

Production helpers should also validate provider-specific error envelopes and
mutation confirmations, and catch malformed JSON where a structured error helps.
Keep error snippets bounded with `readPrefix` and avoid including secrets or signed
URLs. Classifying an error as retryable does not retry it: callers must verify
ambiguous writes before repeating them. Do not automatically collect every page
into memory.

JSON null is a truthy sentinel; a plain empty table is an object. Preserve the
provider's distinction between omission, explicit null and an empty array:

```lua
local patch = {cover = json.decode("null"), tags = json.decode("[]")}
local encoded = json.encode(patch) -- {"cover":null,"tags":[]}, key order may vary
```

### Stream downloads to session files

```lua
local function download(url: string, path: string)
    local response = await(http.request({method = "GET", url = url}))
    if response.statusCode ~= 200 then
        response.body:close()
        error("Download failed: HTTP " .. tostring(response.statusCode))
    end
    local output = fs.open(path, "w")
    local ok, err = pcall(function()
        output:write(response.body)
        await(output:close())
    end)
    if not ok then
        output:cancel() -- the previous file, if any, is untouched
        pcall(function() await(output:close()) end) -- raises cancelled once the path is free
        error(err, 0)
    end
    return {path = path, size = await(fs.stat(path)).size,
        url = await(fs.signedGetUrl(path))}
end
```

Use separate credential-free manifest routes for signed storage URLs. Do not copy
API bearer headers to an unrelated download origin. A failed transfer never
leaves a partial destination: the path changes only when close succeeds. On a
failure path, cancel the destination rather than closing it, since closing would
publish whatever was written. `cancel` returns at once, while the path stays
reserved for writing until the discarded File is released; awaiting its close
(which then raises `cancelled`) waits for that, so a retry can reopen the path.
`readAll()` is appropriate for bounded JSON, not for transferring large files.

### Raw and multipart uploads

```lua
local function upload(path: string)
    return responseJSON(await(http.request({
        method = "POST", url = "https://api.example.com/files",
        headers = {["Content-Type"] = {"application/octet-stream"}},
        body = fs.open(path, "r"),
    })), "upload")
end

local function uploadMultipart(path: string, filename: string)
    local form = multipart.create({
        {name = "file", filename = filename, contentType = "application/pdf",
         body = fs.open(path, "r")},
        {name = "description", body = "Quarterly report"},
    })
    return responseJSON(await(http.request({
        method = "POST", url = "https://api.example.com/files/upload",
        headers = {["Content-Type"] = {form.contentType}}, body = form.body,
    })), "uploadMultipart")
end
```

These uploads transfer ownership of the input Reader/File to the consumer.
Multipart construction returns a native Reader and a generated boundary; use its
returned Content-Type unchanged. Do not hand-build multipart bodies by loading
whole files into Luau strings or staging duplicate files.

### File metadata, text lookup and compression

```lua
local present = await(fs.exists("notes.txt"))
if present then
    local matches = await(fs.grep("TODO", "notes.txt"))
    -- matches.matches contains {path, line, text}; check matches.truncated.
end
local names = await(fs.list("reports")) -- Sorted immediate child names.
local copied = await(fs.copy("report.txt", "report-backup.txt")) -- Byte count.

local output = fs.open("report.txt.gz", "w")
output:write(gzip.encode(fs.open("report.txt", "r")))
await(output:close())
-- A provider field holding base64 gzip bytes, such as a compressed snapshot.
local snapshot = gzip.decode(base64.decode(item.content))
```

Use `gzip.decode` for an explicitly gzip-compressed file or value. A byte string
or buffer of at most 8 MiB converts to a string at once, refusing a result over
8 MiB; a File or Reader converts lazily to a Reader, for anything larger. HTTP already
handles supported Content-Encoding automatically; a `.gz` filename by itself does
not trigger decoding. File paths refer to the user's execution session, not the
server's general filesystem. Close files after explicit reads and seeks too.
Connector workspace files support `fs.copy` through the same bounded file
handles. Directory mutations and detailed listings are root filesystem features;
connector code cannot mount volumes or use another connection's mounted handles.

### ZIP archives

Office files (`.xlsx`, `.docx`, `.pptx`), EPUBs and many exports are ZIP archives.

```lua
-- parts maps each package part name, such as "xl/workbook.xml", to its XML.
local function createWorkbook(filename: string, parts: {[string]: string})
    local entries = {}
    for _, name in {"[Content_Types].xml", "_rels/.rels", "xl/workbook.xml",
        "xl/_rels/workbook.xml.rels", "xl/worksheets/sheet1.xml"} do
        table.insert(entries, {name = name, body = parts[name]})
    end
    return responseJSON(await(http.request({
        method = "PUT",
        url = "https://graph.microsoft.com/v1.0/me/drive/root:/" .. url.segment(filename, "filename")
            .. ":/content?@microsoft.graph.conflictBehavior=fail",
        headers = {["Content-Type"] = {"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"}},
        body = zip.create(entries),
    })), "createWorkbook")
end

local function readSheetXml(path: string)
    local archive = await(zip.open(fs.open(path, "r")))
    local xml = await(archive:open("xl/worksheets/sheet1.xml"):readAll(4 * 1024 * 1024))
    archive:close()
    return xml
end
```

`zip.create({{name, body, method?}, ...})` returns a lazy Reader of the
archive, so pass it as a request body or write it to a file. Bodies are strings,
buffers, Readers or readable Files, which stream on demand; the helper takes ownership of
them, and validation errors leave them usable. `method` is `"deflate"` (default)
or `"store"`, for already compressed media or an EPUB's leading `mimetype`. String
entries record their sizes up front; Reader entries are followed by a data
descriptor, which some streaming readers (such as Java's `ZipInputStream`) refuse
for stored entries, so pass such a body as a string when that matters. Names
are unique relative paths with `/` separators, at most 4 KiB each, without empty,
`.` or `..` segments, a drive prefix, `\`, control characters or look-alikes of
those (judged in NFKC form, as `url.segment` judges a segment), and no name may
also be another entry's directory. Directories are implied by names. Entries carry a fixed 1980-01-01 timestamp, so equal inputs
make equal archives. An archive holds at most 65,534 entries, 8 MiB of string
bodies and names, and 4 GiB in all.

`zip.open(archive)` reads a byte string or buffer of at most 8 MiB or takes
ownership of a File opened for reading; write an HTTP body to a session file
first. It returns an operation whose result lists `archive.entries` as
`{name, size, compressedSize}` in archive order, omitting directory entries; a
name without the UTF-8 flag that is not valid UTF-8 is read as code page 437.
`archive:open(name)` returns a lazy Reader. Several may be open at once, but
reading them alternately re-seeks the archive on each chunk, so read entries in
turn. `archive:close()` releases the archive and its memory, failing Readers
still open. ZIP64
archives are read; nested archives are never opened automatically.

`zip.open` refuses, with `decoding_error`, a malformed or multi-disk archive and any
entry that is a symbolic link, has an unsafe or repeated name, or overlaps another
entry. `open` raises `not_found` for a missing name, `decoding_error` for an
encrypted entry or a method other than store and deflate, and `limit_exceeded`
for an entry declared over 1 GiB or, above 1 MiB, compressed more than 200:1.
A Reader fails with `decoding_error` as soon as its bytes exceed the declared
size, and at the end when they fall short of it or fail the CRC-32 check. All
Readers of one archive produce at most 4 GiB together, and its central directory
may hold 65,535 entries in 16 MiB.

### Bounded independent work

```lua
local responses = awaitAll({
    http.request({method = "GET", url = "https://api.example.com/profile"}),
    http.request({method = "GET", url = "https://api.example.com/settings"}),
})
local profile = responseJSON(responses[1], "getProfile")
local settings = responseJSON(responses[2], "getSettings")
```

Use a small, fixed or explicitly bounded group. Results stay in input order and
carry `n`, even when some are nil. Ordinary rejection does not cancel siblings.
Consume or close every successful response body. For fallible groups that need
to recover and continue, retain the original operation handles and inspect their
outcomes; otherwise let the invocation fail and release its resources. Timeouts
cancel unfinished work but cannot undo completed provider changes.

### Native database queries

A database connector calls the global named after its protocol. Bind its
host, credentials and TLS mode in the manifest. Here is a Postgres example;
MySQL uses `?` and ClickHouse named placeholders such as `{id:String}`:

```lua
local function findProject(id: string)
    assert(id ~= "", "id must be nonempty")
    local result = await(postgres.query({
        sql = "SELECT id, name FROM projects WHERE id = $1",
        params = {id}, maxRows = 1,
    }))
    return result.rows[1]
end
```

Parameterize values and keep transport credentials out of arguments. Do not infer
write authorization from a SQL string or a function name. Gate mutation exports
with `houston.allows("data:write")` and let the database enforce its own permissions.

## Publish a Connector on Houston Hub

Use the connector's `houston.json` as the source of truth for publishing settings.
Registering source creates a Hub publication; adding that publication to an
organization or personal account creates a separate connection with its own
settings and credentials.

1. Validate the bundle using [Tests and publication](#tests-and-publication), then
   commit and push its source. If it needs a new runtime or manifest capability,
   deploy that capability before registering the release.
2. In Houston Hub, register the repository URL, revision and path to `houston.json`.
   These identify the source; they are not fields in the manifest. A repository
   commit alone does not create a catalog entry. If you choose to verify source
   ownership, follow Hub's challenge using the manifest's `verification_key`.
3. Configure the publication from the manifest's `publisher` fields. Use their
   labels, descriptions, defaults, conditions and required flags. If no publisher
   fields are declared, there are no publisher settings to enter. Secret values
   belong in Hub's settings form, never in source.
4. If an OAuth method references publisher-owned client fields, configure its
   provider application and redirect URI as described below. Connection-owned
   credentials are supplied later by each connection's admin.
5. Resolve any publication validation errors, then add a connection and follow
   its `SETUP.md`. Verify discovery, access restrictions, pagination and any
   supported authentication or file-transfer flows. Test writes only on
   disposable data with the account owner's authorization.

The manifest determines who supplies each value:

| Declaration | Configured by |
| --- | --- |
| `publisher` | The publisher, once per Hub publication |
| Root `config` | The connection admin, once per connection |
| Manual `auth.<method>.config` | The connection admin for the selected authentication method |
| OAuth `auth.<method>.client_id` and `client_secret` | The owner of the referenced fields: `publisher.*` or `config.*` |

For OAuth, read the selected method's endpoints, client references, scopes and
conditions from `houston.json`. Configure the provider application to support
those declarations; do not infer additional credentials or permissions.

- **Publisher-owned client:** register
  `<Houston public URL>/oauth/connectors/<hub-publication-id>/callback` as its
  redirect URI and enter the declared client fields in the publication settings.
  All connections of that publication share this callback.
- **Connection-owned client:** publishing requires no OAuth client credentials.
  Houston reserves a callback when connection setup opens:
  `<Houston public URL>/oauth/connections/<callback-id>/callback`. The connection
  admin registers that displayed URI in their application. It remains stable on
  reconnect. Explain this account setup in the connector's `SETUP.md`.

Hub resolves the source and private imports, validates the manifest, checks
configured exports and help, type-checks the implementation and runs its fixtures.
Registered branches refresh after validated pushes, producing new releases.
Keep required runtime changes linked in the release PR so they can be deployed
before a registered source starts using them.

Houston reuses saved connection inputs and applies defaults when adopting a new
release. Valid optional fields, inactive fields, removed fields, documentation
and Luau changes can apply without setup; saved choices take precedence over new
defaults. Missing active required inputs, invalid retained values or an
unavailable selected auth method require **Set up again**. OAuth client or
authorization changes and newly required scopes can also require setup; narrower
scopes preserve an existing grant. Setup retains reusable credentials, and secret
values never become public inputs automatically.

Publisher inputs belong to the registration. Clear configured values before
removing publisher fields or changing their types; publication rejects those
changes while values remain. Editing saved publisher settings requires affected
connections to confirm the new settings.

Keep this workflow generic. Publisher configuration comes from `houston.json`;
account setup belongs in `SETUP.md`, the user overview in `README.md`, and callable
signatures and examples in Luau `help()`.
