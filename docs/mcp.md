# Private catalog MCP

`/mcp` is the single admin's MCP endpoint for catalog reads, uploads, device compatibility results and release registration in the Rails application. It uses the official Ruby `mcp` SDK **1.11.0**, in stateless Streamable HTTP mode with finite JSON responses. Writes start and confirm uploads, turn a confirmed upload into a release's public screenshot or video, title, order and connect a release's videos, remove a release's screenshot or video, append a reviewer's compatibility result for one release and device class, register a release by its checksums, or record and withdraw light profile revisions. It exposes no other catalog metadata writes, game files, downloads, submissions, shell, SQL or arbitrary URL tools. Catalog coverage is not a playability verdict; only a recorded compatibility result is.

The generated [HTTP endpoint documentation](../swagger/v1/swagger.yaml) is served at `/api-docs`. MCP `tools/list` publishes the input/output JSON schemas and help for each tool; `server/discover` serves SDK discovery for the modern protocol. All discovery is authenticated. These schemas, rather than the launcher's public JSON shapes, describe the private authoring records.

## Authentication and transport

Use HTTP Basic over **TLS** with the shared `VALIDATION_REVIEWER_USERNAME` and `VALIDATION_REVIEWER_PASSWORD` pair. Authentication is the entire access gate: there are no accounts, roles, scopes or per-tool permissions. It deliberately supports Codex's configured-header mode. It does not implement OAuth authorization, OAuth discovery or an interactive login; no OAuth conformance is claimed.

Every request to `/mcp` or its subtree requires the current pair, including unsupported methods, malformed bodies and errors. Missing or blank server configuration returns `503 authentication_unavailable`. Missing, malformed or wrong credentials return `401 unauthorized` and `WWW-Authenticate: Basic realm="Arcadary", charset="UTF-8"`. Credentials are checked against the workers' environment on every request; replace both variables and restart/replace **all** workers together to rotate. The old pair then fails on subsequent requests, including reconnects. There is no session token that bypasses rotation. This follows the [shared authentication contract](../README.md#private-service-authentication).

All responses carry `Cache-Control: no-store`, and the endpoint creates no cookie or persistent session. GET/DELETE and unsupported HTTP methods receive the SDK's `405`; unknown subpaths return `404` after authentication. Successful requests use POST with `Content-Type: application/json`. Legacy clients may send `Accept: application/json`; modern clients must accept both `application/json, text/event-stream`, as the SDK requires. No SSE subscription or resumable stream is enabled.

The SDK retains protocol negotiation. The legacy `initialize` handshake supports `2025-11-25`, `2025-06-18`, `2025-03-26` and `2024-11-05`; an unsupported proposal is counter-offered `2025-11-25`. A modern `2026-07-28` client uses `server/discover` and that protocol's per-request metadata (`io.modelcontextprotocol/protocolVersion` and `io.modelcontextprotocol/clientCapabilities`, with optional `io.modelcontextprotocol/clientInfo`) instead of the legacy handshake. Include the matching `Mcp-Method` header and, for named calls, `Mcp-Name`. Send the negotiated `MCP-Protocol-Version` header on subsequent requests. The SDK rejects unsupported request versions and malformed envelopes. The adapter supplies JSON text content alongside structured results for older clients.

Complete HTTP POST bodies are capped at **2 MiB (2,097,152 bytes)**, read with the SDK's bounded reader even with missing or dishonest Content-Length; one byte over returns HTTP `413` before tool execution. JSON nesting is capped at **64**. Tool results are capped at **1 MiB (1,048,576 bytes)** of structured JSON before the SDK adds its text-content representation. Oversized catalog read results return `invalid_input`; reduce the page limit. No unlimited request option is used. Tools do not issue server-to-client requests or create background streams.

The explicit Host allow-list is `api.arcadary.org`, plus `localhost`, `127.0.0.1` and `[::1]` for local tests (ports allowed). The only accepted Origin value is `https://api.arcadary.org`. A missing Origin is permitted for the intended non-browser client; hostile origins, including `null`, are rejected even with valid Basic credentials. The application checks this stricter list before the SDK's additional DNS-rebinding checks. Forward the original Host through the trusted proxy.

## Tools and pagination

| Tool | Initial arguments | Data |
| --- | --- | --- |
| `search_games` | Optional `query` (case-insensitive title/alias substring, at most 200 characters), optional `system` | Page of `{id, title, authoring_revision}` summaries, ordered by stable game ID. System filters games with a release on that system. |
| `get_game` | `id` from search | `{type, id, authoring_revision, canonical, authored_fields, source, releases}`. Canonical title and aliases; existing release variant summaries. |
| `get_release` | Exactly one of `id` or `sha1` | `{type, id, authoring_revision, canonical, authored_fields, source}`. Stable release ID selects one edition; a SHA-1 can identify several candidates. |
| `get_compatibility` | `release_id` | `{release_id, startup_revision, current, history}`. Current matches public `release.compatibility`; history includes all results newest first. |
| `get_catalog_history` | No required initial argument | Page of `{id, operation, admin_name, created_at, reason, record_changes}` audit entries, newest ID first. Each change retains its before/after authoring snapshots. |

Each initial read call accepts `limit`: default **20**, range **1–50**. Systems are `nes`, `snes`, `gb`, `gbc`, `megadrive`, `pcengine`, `atari2600`, `c64`. SHA-1 is 40 hexadecimal characters, case-insensitive. Player filenames are never accepted. These five tools retain read-only, non-destructive, idempotent annotations and their existing read semantics.

Every collection uses `{ "items": [...], "next_cursor": "opaque-token-or-null" }`, including aliases, authored-field names, variants, media, controller-profile layout/prompts and each fact's evidence citations, ambiguous candidates, audit changes and collections inside before/after snapshots. No array is silently cut off. Alias ordering is lexical, releases/candidates use stable release ID, and media retain exact position order. Profile and audit snapshot arrays retain the recorded order.

Release `canonical.controller_profile` is null or the full internal [version 1 profile](../README.md#original-controller-layout-and-prompts): `version`, edition `binding` (`system`, `region`, `revision`), paginated `layout` facts (`position`, `label`, paginated `evidence`) and paginated `prompts` facts (`letter`, `position`, paginated `evidence`). Evidence retains bounded text citations and provenance for each fact. Unlike public JSON, these private reads include binding and evidence. `get_release` and every retained before/after snapshot in `get_catalog_history` expose the complete authored value. Consume all layout, prompt and evidence continuation pages before interpreting the facts; references can point to a layout position on another page. The same tool with only `cursor` continues each nested collection without losing facts. Profiles add no MCP write tools.

To continue **any** collection, call the **same tool** with **only** `cursor` set to its `next_cursor`. The returned `data` is that collection's next page, rather than a repeated enclosing record. The cursor retains the original page size and search/selection context. Follow nested cursors separately. A null cursor means complete. Cursors are signed, expire after one hour, and cannot cross tools; they are not credentials and still require Basic authentication. A changed nested record invalidates its cursor (`invalid_input`); restart the enclosing read. Root searches and relation pages use keyset continuation, not a frozen database snapshot: concurrent edits can change which records match. Audit entries are retained history.

Release `canonical` includes `game_id`, `system`, `region`, `revision`, effective `startup` (`schema`, `boot`, `drives`, startup `revision`), and paginated `media`. Each medium includes `key`, `position`, `role`, `label`, `sha1`, `size`, `format`, `crc32` and `md5`; unavailable metadata is null. Startup refers to medium keys across all pages, so consume every media page before interpreting it. `source` exposes the retained `source_title`, `source_system`, `source_region`, `source_revision` separately from effective canonical values. `authored_fields` identifies the fields deliberately authored; the values of those fields are in `canonical`. Available provenance is what the catalog retained, without invented source claims. Game source contains `source_title`.

Successful tool results have `isError: false` and `structuredContent: {"data": ...}`. Domain failures have `isError: true` and `structuredContent: {"error": {"code": ...}}`. Codes are `invalid_input` (argument schema, selection, checksum, cursor or result bound), `not_found`, and `ambiguous_release`. The last includes `error.candidates`, a page of `{id, game_id, system, region, revision, authoring_revision}`. Continuing that page keeps `ambiguous_release` and returns the next candidates; call `get_release` with one candidate's `id` to inspect it. Malformed JSON/JSON-RPC remains SDK protocol errors (for example `-32700`, `-32600`, `-32602`), distinct from these domain failures. The adapter validates tool arguments against their published schemas so domain failures consistently carry machine-readable codes. Each result also contains its JSON as text for older clients. Unexpected application exceptions disclose no exception details.

## Uploads

Four tools carry an upload; file bytes go over HTTP, never through MCP. The [upload flow](../README.md#uploads) has the limits and storage, and the Uploads technical reference in the corpus the states and error codes.

| Tool | Arguments | Result |
| --- | --- | --- |
| `request_upload` | `type`: `screenshot` or `video` | `upload_id`, `upload_url`, `expires_at` (24 hours later) and the type's `limits`, with `part_bytes` |
| `confirm_upload` | `upload_id` | The upload: `state` `checking` while it is checked in the background, then `confirmed`, or `rejected` with `rejection_reason`, and its `files` |
| `upload_screenshot` | `upload_id`, `release_id`, `kind` (`title` or `gameplay`) | `release_id` and the `screenshot` as `list_screenshots` shows it |
| `upload_video` | `upload_id`, `release_id`, `kind` (`playthrough`), `source_sha1`, `capture` (`tool`, `version`, `captured_at`), optional `verification`, `title` (required without `video_id`) and `video_id` | `release_id` and the `video` as `list_videos` shows it: a new video after the kind's last one, or, with `video_id`, that video with its new encoding |

After `request_upload`, PUT each file to `upload_url` followed by its package-relative name, with the same Basic credentials, the file's `Content-Type` and `Content-Digest: sha-256=:BASE64:`. A file over `limits.part_bytes` goes in parts with `Content-Range`, as [Large files in parts](../README.md#large-files-in-parts) describes. `GET /v1/uploads/{upload_id}.json` lists what has arrived. `release_id` is the release's stable id, never its title or a checksum. `upload_url` is built from the MCP request's own origin. `confirm_upload` answers at once; call it again until the state is `confirmed` or `rejected`. `upload_video`'s verification must name the authenticated admin as `verifier`. A confirmed video is already in the public media bucket under its upload id, unlinked; `upload_video` links it to the release, whose public JSON then returns it. Without `video_id`, `upload_video` adds a new video, with a new stable id, after the release's last video of that kind; its `title` is required, and a ninth video of a kind is `video_limit_reached`. Sending a video again without `video_id` adds a second one. With `video_id`, a video of the same release (another release's is `target_mismatch`, an unknown id `not_found`) and the same kind, the upload becomes that video's encoding: the video keeps its id, position, connections, compatibility attachments and, unless `title` is given, its title, and its URL changes. `upload_video` swaps the encoding atomically, then deletes the old encoding's files and purges them from the CDN ([CDN purging](../README.md#cdn-purging)). A failed database replacement keeps the previous encoding and files. Failed deletion after replacement is retried in the background without undoing the new publication. The release's videos share one chapter budget: their cues and their `chapters.vtt` files, this upload's included and the encoding it replaces left out, total at most 256 cues and 1 MiB, the `text/vtt` cap in `limits.file_bytes`; past that, `chapter_budget_exceeded`. [Screenshots](#screenshots) has what `upload_screenshot` does to a release's screenshots.

Tool errors use `isError: true` and `structuredContent: {"error":{"code":"..."}}`: `invalid_input` (including an unknown video `kind`, a missing `title` for a new video, a title with control characters, or a `video_id` of another kind), `not_found` (upload, release or video), `upload_expired`, `upload_conflict` (the upload is in the wrong state or of the other type, or was already used), `upload_incomplete` (`confirm_upload` while a file still lacks parts), `upload_rejected` (the PNG exceeds the release system's limits), `screenshot_limit_reached` (the release already has 50 gameplay screenshots), `video_limit_reached` (the release already has 8 videos of that kind), `chapter_budget_exceeded` (the release's chapters would pass 256 cues or 1 MiB), `target_mismatch` (`source_sha1` is not the release's and no verification explains it, or `video_id` is another release's), `uploads_disabled` (`request_upload` before storage is configured) and `storage_unavailable`. A failed `upload_screenshot` or `upload_video` leaves the upload confirmed, so retry with the same `upload_id` before it expires.

### Video packages

A video upload is an HLS package: `index.m3u8`, optionally a master playlist over variant playlists in the package, the media, and an optional `chapters.vtt` whose cues fit within the duration. Every file a playlist names must be in the upload, and every file in the upload must be named. The media take one of two forms, the same in every variant:

- **MPEG-TS:** playlist version 3, each segment its own `.ts` file sent as `video/mp2t`, H.264 with optional AAC, checked packet by packet.
- **Fragmented MP4 (CMAF):** playlist version 7 or later, media files sent as `video/mp4` (`.mp4` or `.m4s`). Each `EXT-X-MAP` starts a part and names its initialization, as its own file or as a `BYTERANGE` of the part's file; each segment is an `EXT-X-BYTERANGE` of a media file, or a whole file without one. ffmpeg writes a single-file part with `-hls_segment_type fmp4 -hls_flags single_file`. `EXT-X-DISCONTINUITY` is accepted between parts and ignored.

Fragmented MP4 is checked by its box headers only, never its media: the initializations and segments must cover every media file from its first byte to its last, in playlist order, without gaps or overlaps (an `mfra` index may follow the last range). An initialization starts with `ftyp` and holds `moov`, a segment starts with `moof` or `styp`, and 64-bit box sizes are refused.

Split a long video by time into consecutive single-file parts. Each file must fit its content type's `file_bytes` limit returned by `request_upload`: 480 MiB for a `video/mp4` media file, the most the CDN caches, and 8 MiB for an MPEG-TS segment. A file over `limits.part_bytes` (32 MiB) is sent in several PUTs, as [Large files in parts](../README.md#large-files-in-parts) describes. Give each part its own `EXT-X-MAP` before its first segment.

## Screenshots

A release has at most one `title` screenshot and up to 50 `gameplay` screenshots, each image once.

| Tool | Arguments | Result |
| --- | --- | --- |
| `list_screenshots` | `release_id` | `release_id` and `screenshots`: every screenshot of the release, the title first, then gameplay in the order it was added |
| `remove_screenshot` | `screenshot_id`, from `list_screenshots` or `upload_screenshot` | `release_id` and the release's remaining `screenshots`, as `list_screenshots` returns them |

Each screenshot is `{id, kind, url, width, height, licence, sha256, created_at}`: the public release JSON's fields plus the stable `id`, the SHA-256 of the stored PNG and when it was added. `screenshots` holds at most 51 entries and is never paginated; public release JSON lists them in the same order. Screenshots cannot be reordered.

`upload_screenshot` with `kind` `title` replaces the release's title screenshot with a new one, under a new id; `gameplay` adds the image after the release's last gameplay screenshot, and the 51st is refused with `screenshot_limit_reached`. An image the release already has (the same SHA-256 of the stored PNG), of either kind, returns that screenshot unchanged and still uses the upload up; to change an image's kind, remove it first.

`remove_screenshot` deletes the screenshot. It touches the release, and every release of its game when the game's selected picture changes, so their ETags change at once. The image leaves the public media bucket once no screenshot uses it and is purged from the CDN ([CDN purging](../README.md#cdn-purging)). `list_screenshots` is read-only; `remove_screenshot` is destructive and idempotent. Errors are `invalid_input` and `not_found` (unknown release or screenshot).

## Videos

| Tool | Arguments | Result |
| --- | --- | --- |
A release has up to 8 videos of each kind, in `position` order from 0; position 0 is the entry, which the release JSON lists first and the launcher plays first. A video can offer the next clips as ordered choices at its end.

| Tool | Arguments | Result |
| --- | --- | --- |
| `list_videos` | `release_id` | `release_id` and the release's `videos`, each kind in position order |
| `update_video` | `video_id`, optional `title` and `position` | `release_id` and the release's `videos` |
| `connect_videos` | `source_video_id`, `target_video_id`, optional `position` and `label` | `release_id` and the release's `videos` |
| `disconnect_videos` | `source_video_id`, `target_video_id` | `release_id` and the release's `videos` |
| `remove_video` | `video_id` (from `upload_video` or `list_videos`) | `release_id` and the release's remaining `videos` |

Each listed video has its public fields, exactly as the release JSON shows them (`id`, `kind`, `title`, `url`, `duration` and `chapters`, times in seconds), `next` (its choices, `[]` when there are none, each `{video_id, label}` with `label` left out when unset), its `position`, `created_at`, `compatibility_result_ids` (the ids of the compatibility results it is attached to) and its `encoding`: `id` (the upload id in its `url`), `format` (`ts` or `fmp4`), `audio` (whether there is sound, null for fragmented MP4), `source_sha1`, `capture`, `verification`, the file count `files` and `created_at`. `id` is the video's stable id, which compatibility results' `video_ids` and the launcher use; a new encoding changes only `url` and `encoding`. `videos` is a plain array, never paginated. `list_videos` is read-only.

`update_video` sets a video's `title`, at most 100 characters without control characters, and moves it to `position` among the release's videos of its kind, at most the last one's; the others shift to make room. `connect_videos` adds `target_video_id` as a choice at the end of `source_video_id`, with an optional `label` under the same rules as a title; without `position` it goes after the source's last choice, and with one it is inserted there and later choices shift. Connecting a connected pair again sets its label, or clears it when `label` is left out, and, with `position`, moves it. A connection must stay within one release and kind and never lead back to its source: otherwise the error is `invalid_input` with a `reason`, `{"error":{"code":"invalid_input","reason":"cycle"}}`, where `reason` is `self` (the source itself), `other_release`, `other_kind` or `cycle`. `disconnect_videos` removes a choice, and later choices move up; a pair that is not connected is `not_found`. Each of these touches the release, so its ETags change at once.

`remove_video` deletes the video's encoding files from the public media bucket and purges them from the CDN ([CDN purging](../README.md#cdn-purging)), detaches it from compatibility results (the results stay, without it), removes its connections both ways and deletes the record. Later videos of its kind move up, so removing the entry makes the next video the entry, and choices after a removed one move up. The release is touched, so its release and media ETags change at once, and its public JSON stops linking the video; CDN copies of that JSON may stay up to their 300 seconds. The video tools' errors are `invalid_input`, `not_found` (unknown release, video or connection) and, for `remove_video`, `storage_unavailable` (the files could not be deleted; the video is kept, so retry).

## Device compatibility

`record_compatibility_result` appends what a named reviewer saw after playing one exact file of one stable release on one device class. Every argument except `reason`, `requires_input` and `video_ids` is required, and no others are accepted:

| Argument | Meaning |
| --- | --- |
| `release_id` | Stable release public ID, at most 200 characters. A shared checksum never selects a release. |
| `sha1` | The exact file played, 40 hexadecimal characters, case-insensitive. It must be a medium of the release (a secondary disk is fine). |
| `device` | `steam_machine` or `steam_deck`, the device class it was played on. |
| `status` | `works`, `attention` (a recorded problem, such as performance, explained in one sentence), `does_not_work`, or `unknown` to withdraw an earlier result for that device without claiming the opposite. |
| `reason` | One short public sentence on why, at most 200 characters, no control characters. Required for `attention`, optional for `does_not_work`, refused for `works` and `unknown`. |
| `core`, `core_version` | The libretro core (`^[a-z0-9][a-z0-9_.-]{0,63}$`, for example `mesen`) and its version or build as the launcher reports it, at most 100 characters. |
| `startup_revision` | The release's current `startup.revision` (from `get_release`, `get_compatibility` or the public release JSON): the launch configuration tested. |
| `tested_at` | When it was played: ISO 8601 with `Z` or an offset, not in the future. |
| `observed`, `limits` | What the reviewer saw and what the test did not cover: nonblank, at most 500 characters each, no control characters (one paragraph). Both are public. |
| `reviewer` | The reviewer's display name, at most 100 characters. Internal: it never appears in public JSON. |
| `owns_file` | Must be `true`: the reviewer owns that exact file. |
| `requires_input` | Optional, default `[]`: input devices besides the controller that the release needs to be playable on this device class, from the closed list `keyboard`, `mouse`, each at most once (stored sorted). Separate from `status`: a game can work and still need a keyboard; the launcher shows Attention while a listed device is not connected, unless the status is `does_not_work`, which outranks it. Public. |
| `video_ids` | Optional, default none: up to 20 ids of this release's videos (from `upload_video` or `list_videos`) that show the result. Another release's video returns `target_mismatch`. The attachment is internal: it appears in `get_compatibility`'s history and `list_videos`, never in public JSON. |
| `retry_key` | Nonblank, at most 200 characters. An identical retry returns the original result; changed arguments with a used key return `retry_conflict`. |

Success returns `{"data":{"release_id","result","current"}}`: the stored history entry and the release's new `current`. Errors are `invalid_input` (schema, attestation, time, text, or a reason missing for `attention` or given for `works`/`unknown`), `not_found` (unknown release), `target_mismatch` (the file is not in the release, or `startup_revision` is not current) and `retry_conflict`. The tool is non-read-only, non-destructive and idempotent per retry key.

`requires_input` (at most two values) and `video_ids` (at most twenty) are the plain arrays in these results, never paginated; the `history` page continues with `cursor` like every other collection. Results are append-only: a retest or correction is a new result, and earlier ones stay in `get_compatibility`'s history with their reviewer and `recorded_at`. Public `release.compatibility` has exactly two keys, `steam_machine` and `steam_deck`. Each is the newest result for that device whose `startup_revision` equals the release's current one, as `{status, reason, core, core_version, startup_revision, tested_at, observed, limits, requires_input}`, or `{"status":"unknown"}` when there is none, when the newest is a withdrawal, or after a media or startup correction changes the revision. One device class never stands in for the other. Recording touches the release, so its release and media ETags and Last-Modified change at once; CDN copies may stay up to their 300 seconds. Unknown never stops a launch.

## Registering releases

Each medium's `label` is at most 80 characters.

`register_release` takes a `reason`, an `idempotency_key`, `game_id` or `new_game` `{id, title}`, the `system`, optional `region` and `revision`, and `media` (`sha1` with optional `size`, `crc32`, `md5`, `format`, `label`, `key`, `role`). It returns the new release as `get_release` does. It runs `create_game` when it names a `new_game`, then `create_release`, in one transaction, so a failure leaves neither. It takes the game's existing records at their current revisions and raises them, as any release creation does. Retrying with the same `idempotency_key` and arguments returns the same release. Errors are `invalid_input` (including an unknown `game_id`), `conflict` (an existing checksum or game id, or a reused `idempotency_key` with different arguments) and `admin_unavailable` (`CATALOG_ADMIN_NAME` is not configured).

## Alternate SHA-1s

`add_alternate_sha1` takes a `reason` (why the copies are equivalent; stored with the alternate and the audit entry), an `idempotency_key`, the `release_id`, the `medium` key as `get_release` shows it, the `sha1` and optional `size` and `format`. `remove_alternate_sha1` takes a `reason`, an `idempotency_key`, the `release_id` and the `sha1`. Both return the release as `get_release` does, whose `alternates` page lists each alternate with its `medium`, `sha1`, `size`, `format`, `reason`, `added_by` and `added_at`. Each is one audited catalog operation: it raises the release's authoring revision and writes the release's before and after states to the history. Retrying with the same `idempotency_key` and arguments returns the same release.

The alternate belongs to the medium's file, so every release sharing that file accepts it. Errors are `invalid_input`, `not_found` (unknown release, medium, or an alternate the release does not have), `conflict` (the SHA-1 is already a media file or an alternate, or a reused `idempotency_key` with different arguments) and `admin_unavailable`. `register_release` refuses a SHA-1 that is an alternate with `conflict`, and `get_release` by `sha1` finds a release by its alternates too.

## Light profiles

Three tools record, read and withdraw [light profiles](../README.md#light-profiles): declarative documents that tell the launcher what to show on the light strip while one of the exact files they list runs.

| Tool | Arguments | Result |
| --- | --- | --- |
| `record_light_profile` | `profile` (the document), `observed`, `reviewer` | `{profile_id, revision, current}` |
| `get_light_profile` | `profile_id`, optional `revision` | `{profile_id, system, current, history, document}` |
| `withdraw_light_profile` | `profile_id`, `revision`, `reason` | `{profile_id, revision, current}` |

`current` is exactly the document launchers now receive in `release.lights` for that profile, or `null` when every revision is withdrawn; `revision` is the revision just recorded or withdrawn. `observed` is what the reviewer saw the lights do, at most 500 characters, and `reviewer` their display name, at most 100; `reason` says why a revision is withdrawn, at most 500. All three are nonblank without control characters, and only MCP returns them. `history` lists every revision newest first as `{revision, observed, reviewer, created_at, withdrawal}`, where `withdrawal` is `null` or `{withdrawn_at, reason}`. `document` is the document of the `revision` asked for, or `null` when none was.

The service owns revision numbers. A new profile starts at `revision` 1, and each later document must carry the profile's next number, counting withdrawn revisions. Recording an existing revision again with an equal document, `observed` and `reviewer` returns it, and anything else for it is `revision_conflict`. Withdrawing a revision again with the same reason returns it; another reason is `revision_conflict`. Both writes are non-destructive and idempotent. A profile keeps the `id` and `system` of its first revision. The current revision is the newest one not withdrawn, so withdrawing it makes the one before current again.

Every file must be a media file of a catalog release of the profile's system: an unknown checksum or a file in no release returns `not_found`, and a file only in releases of another system returns `target_mismatch`, as does a document whose `system` differs from its profile's. A release shows at most 4 current profiles: a new profile that would be a fifth current one on any release its files belong to returns `light_profile_limit_reached`, while a new revision of a profile already shown there counts as the same one. `not_found` also answers an unknown profile or revision, and `invalid_input` a document or text outside the rules. Recording or withdrawing touches every release that holds one of the profile's files, so their release and media ETags and Last-Modified change at once; CDN copies may stay up to their 300 seconds.

The closed schema 1 is `record_light_profile`'s `profile` input schema in `tools/list`: every object refuses keys it does not list. These rules go beyond plain field limits or sit outside the schema:

- The document is at most 8 KB (8,192 bytes) as JSON.
- Whole numbers (`schema`, `revision`, `length`, `bit`, `settle`, `led`) are JSON integers, never `1.0`.
- Every condition's `value`, and each layer's `value` and named `max`, name a value defined in `values`.
- `colours` stops ascend strictly by `upto`, and a layer takes `colour` or `colours`, not both.
- `title` and `tested.core_version` contain no control characters.
- `offset` and `mask` are hexadecimal with a `0x` prefix.
- `tested.core` is a lowercase core id, as in compatibility results (`bsnes`, `mesen`, `vice_x64sc`).
- A layer requires the fields its `show` needs and refuses the ones it does not use: `bar`, `countdown` and `segments` need `value` and `max`, `colour` needs `value` and `map`, and `activity` needs `value`.

## Codex configured-header connection

`.codex/config.toml` carries the server for Codex, following [Codex MCP configuration](https://developers.openai.com/codex/mcp/):

```toml
[mcp_servers.arcadary_catalog]
url = "https://api.arcadary.org/mcp"
env_http_headers = { Authorization = "ARCADARY_CATALOG_AUTHORIZATION" }
```

`.mcp.json` carries the same server for Claude Code, with `headers.Authorization` set to `${ARCADARY_CATALOG_AUTHORIZATION:-}`. Without the variable, both clients reach only the `401` challenge.

`fnox.toml` holds the header as `ARCADARY_CATALOG_AUTHORIZATION`, encrypted with age. fnox's shell hook exports it with the other secrets in this checkout, so Claude Code or Codex started from a shell there connects. Anything else started from such a shell inherits it as well, including the agent loop, just as it already inherits the shared login. After rotating the login, store the new header too:

```bash
fnox exec -- sh -c 'printf "Basic %s" "$(printf "%s:%s" "$VALIDATION_REVIEWER_USERNAME" "$VALIDATION_REVIEWER_PASSWORD" | base64 | tr -d "\n")"' \
  | fnox set ARCADARY_CATALOG_AUTHORIZATION
```

Provision `ARCADARY_CATALOG_AUTHORIZATION` in the **intended Codex process's environment** through a secure secret manager or launcher. Its complete value must be the Basic scheme plus the base64 encoding of the configured username, a colon and password. Base64 is reversible. Do not print the value, put it in shell history, commit it, store it in a URL, or paste it into this TOML. Restart the intended client with its refreshed environment after rotation. Configuring a terminal environment alone does not configure a separately launched app. Do not use `codex mcp login`: there is no OAuth login here.

## Enabling hosted access

The Rails guard runs before request logging and host validation, silencing the whole private request, including malformed bodies, checksum requests, admin notes, Authorization and exception details. Parameter filters remain defense in depth for the public API. Application suppression does not control the HTTP server, proxy, CDN or client logs.

Before enabling access, the maintainer must verify TLS and all delivery layers. On Cloudflare and any reverse proxy, match **exactly `/mcp` and every path beginning `/mcp/`**, and **`/v1/uploads` with its complete subtree and suffix/error variants**, for **every HTTP method**. Cover normalized repeated-slash/encoded equivalents too: bypass cache, disable access/request-body/header logging and tracing, exclude analytics that retain IPs, queries, Authorization or responses, and never include these paths in public read cache rules. Keep Thruster request logging disabled as documented in the [deployment/privacy instructions](../README.md#privacy-and-logging). Verify rejected/authentication/error responses as well as successful POSTs/PUTs, and confirm no cache hit, stored private response, request body or Basic header at any layer. Public `/v1/lookup`, release and media caching remains anonymous and caller-independent.

Owner: configure the intended Codex app environment and verify its connection. Maintainer: verify hosted TLS, proxy/CDN cache and log exclusions before enabling access. A deployed smoke test requires a separately owner-authorized deployment; this change performs no deployment or live catalog edits.

## Local real-client evidence

The earlier read-tool implementation passed on 2026-11-28 using the installed **Codex CLI 0.172.0 app-server** on macOS arm64, with an isolated Codex home, a temporary SQLite catalog containing only synthetic metadata, and disposable Basic credentials supplied through `env_http_headers.Authorization`. No model turn, account credential copy or real catalog access was involved. The client initialized the MCP connection, sent the initialized notification, listed the then-existing four tools, searched the synthetic title, inspected its game and release, and read one synthetic audit entry through `mcpServer/tool/call`. All four calls returned `isError: false`, with matching structured and JSON-text results. Subsequent HTTP requests used **2025-06-18** and all observed MCP responses carried `no-store`; the initialized notification received 202 and reads received 200. The local server and client were stopped after the test. The upload tools, `list_screenshots`, `remove_screenshot`, `record_compatibility_result` and `get_compatibility` are covered by in-process HTTP/MCP request specs; they have not been exercised through a real external MCP client.

This exercised a real configured-header Codex MCP client over loopback HTTP, separately from the in-process specs. Hosted TLS, proxy/CDN caches/logs, a deployed smoke test, and the owner's intended Codex app environment remain **unperformed** until the manual checks above are completed.
