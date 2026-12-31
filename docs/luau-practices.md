# Writing clear Luau connectors

These review guidelines are illustrated by the
[Fastmail](../connectors/fastmail/connector.luau) and
[PostgreSQL](../connectors/postgres/connector.luau) connectors. Behavior and type checks enforce the runtime contract; source layout
is reviewed
for clarity rather than matched against a style checklist. The
[authoring guide](../AUTHORING.md) describes the actual runtime and bundle contract.

## Start with the interface

Keep the public operations easy to find, with clear function signatures and
examples in `help()`. Callers pass ordinary tables with meaningful keys; they do
not need to import types. Local Luau types can check parameter and result shapes
inside the implementation without adding exported types or a separate interface
declaration that duplicates the functions. Use annotations where they clarify the
code, and avoid casting whole implementations to `any` to silence the checker.

Use a simple ID argument for a simple lookup. Prefer a typed options table when a
call has several related choices: named fields explain what each value means and
leave room for optional additions without positional placeholders.

When a collection can be filtered by several record properties, expose one list
or query operation with a filter object. Combine the provider's supported criteria
there instead of adding a separate list function for every property. Preserve
provider filtering, sorting and pagination semantics; do not fetch every page to
simulate a filter locally. Reject unsupported filters rather than silently
returning a broader result.

```lua
-- A caller can see what both values mean.
local message = mail.getMessage({
    id = "message-123",
    maxBodyValueBytes = 4096,
})
```

Prefer preserving a clear existing public API when practical. Avoid compatibility
wrappers and duplicate calling conventions solely to preserve old implementation
details; breaking changes are acceptable during early development. Do not
add an options table to every tiny helper simply to reduce its parameter count;
two clear scalar arguments are often simpler.

Use precise types for your own records and public parameters. Keep dynamic JSON
handling close to the provider boundary; `any` there can be practical, but it
should not spread through unrelated helpers. A type annotation does not validate
an upstream response or untyped caller. Check IDs, integer bounds, required fields
and provider confirmations before using them.

The connector's pure `help()` is its callable documentation. Keep signatures,
defaults, pagination, result shapes and mutation behavior accurate, and derive
the listed operations from the configured exports. Keep the bundle README focused
on what people can do with the connector.

## Write operations in review order

Prefer documenting each operation immediately before defining it. The
[PostgreSQL connector](../connectors/postgres/connector.luau) places each structured
`help.functions` record, including its description and examples, directly before
the corresponding `function exports.name(...)`. An access-dependent operation
and its help share the same condition, so reviewers can see their availability
together.

Prefer explicit, sequential definitions over separate maps of implementations,
descriptions or examples that a later loop or registration helper assembles into
exports. A few more lines are worthwhile when they reduce the number of places a
reader must look to understand one operation. Reuse common schemas and helpers
for repeated behavior; DRY does not require a framework for registering functions.
For mechanically identical endpoints in a broad API, a single declarative table
can be clearer than hundreds of copied request functions. Keep route, validation,
access and help together in that record, with a simple sequential request path.
Use direct definitions for custom behavior; do not stack registration abstractions.
Choose another structure when it is clearer for the connector, rather than
treating the example as a mandatory template.

## Keep state small and its lifetime explicit

Use `local` for helpers and implementation details. An upvalue is a local captured
by a function: it is useful for stable constants and small shared context, but it
also keeps the captured value reachable for as long as that function lives.

Houston initializes a fresh connector VM for each operation invocation. A small,
lazy session cache can avoid repeated discovery requests within that invocation;
it is not a cache across calls or accounts. Retain only the session fields later
steps need. Avoid capturing full HTTP responses, message bodies or attachment
bytes in long-lived closures. Initialization and `help()` stay free of network
requests.

Name meaningful protocol constants, repeated property lists and limits once.
Use `table.freeze` for shared tables that should never change, remembering that it
is shallow. Construct fresh mutable request records for each request rather than
changing a shared template.

Luau optimizes immutable upvalues and many standard-library accesses. Prefer
readable `string.format` and `table.concat` calls over mechanically creating a
local alias for every built-in. Measure before making performance-driven changes;
see Luau's [performance notes](https://luau.org/performance/).

## Reduce work before tuning syntax

Request only the fields an operation uses. An attachment listing needs metadata,
not message bodies. Avoid a mailbox lookup when a query needs no folder resolution
or default spam/trash exclusions. Keep provider ordering and requested ID ordering
explicit when they differ.

Process one bounded batch at a time instead of constructing every batch first.
This limits temporary allocations, though a function returning all messages still
retains all its results. Expose pagination where appropriate, and let callers
choose smaller pages and bodies. A provider's per-body limit does not bound the
entire response.

Use `body = fs.open(path, "r")` for uploads and `output:write(response.body)`
followed by `await(output:close())` for downloads. Return the saved path and size,
with an awaited signed URL when the storage supports external links. The shared
`lib/filesystem/saved.luau` helper omits the URL for run-local `/tmp` files and
mounted storage; signing errors for persistent files still fail the operation.
Relative paths resolve from `fs.home` (`/home/agent`), and `fs.tmp` is `/tmp`.
Keep transfers native, avoiding an extra in-memory representation of file bytes.
Do not read a file into a Luau string just to upload it, or build MIME yourself
when the provider already accepts structured messages. Use the runtime's `base64`
and `sha` globals rather than a Luau codec or digest.

`await(http.request(...))` returns final headers and a body Reader. Read JSON
explicitly with `await(response.body:readAll())`; inspect `statusCode` and close
unneeded bodies. Request and response headers contain arrays of strings.
Sequential batches keep in-flight work predictable. Account for
the invocation's native-call, memory, frame-size and execution budgets, including
file operations; see [execution and waiting](../AUTHORING.md#execution-and-waiting).
An interrupted operation cannot roll back a write already accepted upstream.

Build strings with a parts array and `table.concat` when collecting many pieces.
Bound error snippets before transforming them; an error message should not require
copying an entire large response. Avoid retaining raw body representations after
producing the normalized body.

## Share behavior, keep provider details visible

Extract repeated behavior with a clear purpose: JMAP invocation/error handling,
ID normalization, folder resolution or mutation confirmation. Keep the provider's
method name and meaningful arguments visible at each call site. A small private
helper usually suffices; a generic framework or a module per helper rarely does.

Preserve JSON semantics. Houston's JSON null sentinel is truthy, and empty `{}`
encodes as an object. Use `json.decode("[]")` for arrays that may be empty. Remove
optional null fields only where that interpretation is appropriate: in a JMAP
update result, a null value can be a successful confirmation.

Treat HTTP success and provider success separately. Validate method responses,
per-item errors and required creation/update confirmations. Preserve useful
operation context. A partial mutation or ambiguous send must not be retried
automatically; explain that possibility in help.

## Verify behavior, not a preferred spelling

Use fixtures that execute the real connector and assert the requests and results
that matter: named and positional arguments, empty arrays, JSON nulls, pagination,
ordering, missing scopes, malformed responses, partial mutations and attachment
streaming. For memory improvements, check that unnecessary fields or repeated
requests disappear; avoid asserting exact source text or incidental helper names.

Run Houston's validator with the runtime and Luau analyzer described in the
[authoring guide](../AUTHORING.md#tests-and-publication):

```sh
go -C tools/runtime run . test-connectors connectors/fastmail
```

This runs the existing manifest, type and behavior checks. It adds no style gates.
