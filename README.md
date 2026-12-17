# Arcadary service

The NES, SNES, Nintendo 64, PlayStation, Game Boy, Game Boy Color, Atari 2600, Atari 7800 and Commodore 64 catalog and media service for [Arcadary](https://github.com/arcadary/arcadary).
It runs Rails 8.1 on SQLite and serves the launcher anonymously at `api.arcadary.org`.
The admin curates the catalog at `/admin` and can also edit it through [MCP](docs/mcp.md).

## Setup

Install libvips for screenshot decoding, then run:

```sh
mise install
mise run setup
mise run dev
mise run ci
```

Development and tests use separate SQLite files. Run `mise exec -- bin/rails db:seed`
to populate the development catalog with sample titles and invented checksums.
Production starts empty. No-Intro checksum lists are reference material for
manual curation. The pinned NES DAT is in [arcadary/reference-material](https://github.com/arcadary/reference-material).

### Commodore 64 reference import

Run `bin/rails 'catalog:c64_reference[/path/to/Commodore - 64.dat,/path/to/catalog-ids.json]'` with the pinned DAT and ranking map from [reference-material](https://github.com/arcadary/reference-material). The task reports existing and missing checksums and naming or system conflicts. After reviewing the output, rerun with `APPLY=1` to add missing entries in batches. Rerunning preserves existing checksums, release IDs and curated fields. The import identifies known files, including tape images. Device verification is recorded separately after play.

## Catalog administration

Open `/admin` and enter the shared Basic credentials set by
`VALIDATION_REVIEWER_USERNAME` and `VALIDATION_REVIEWER_PASSWORD`. For local
development, set each to a disposable value before starting the server. The
same Basic login authenticates catalog edits in the admin UI and MCP. Review
and publish a draft under the same login.

In the game editor’s Releases tab, verification saves as you choose a result
for each platform. Needs attention saves when you enter a short public reason
and leave the field or press Enter. Setting a played result records your
first-hand test of a registered copy on that platform. A release whose system
has emulator input settings shows one choice per setting, such as Expansion
port on NES. Emulator default removes the override. These choices publish
with the rest of the reviewed draft.

Create a game with a permanent slug and title. Choose the system and add a release
with a distinct catalog entry name. For NES, register the SHA-1 of the ROM without
its 16-byte iNES header. For SNES, omit any 512-byte copier header.
For Nintendo 64, calculate the SHA-1 in big-endian `.z64` byte order.
For PlayStation, hash the complete `.chd` disc file and use Redump for the entry name.
Register each equivalent CHD encoding with its own SHA-1 after verifying the disc contents.
For Amiga, hash each complete `.adf` disk image separately and record its catalog provenance.
For Game Boy and Game Boy Color, use the SHA-1 of the whole cartridge file.
For Atari 2600, use the No-Intro SHA-1 for the whole
cartridge file. For Atari 7800, use the No-Intro SHA-1 for the exact `.a78`
file or headerless ROM payload. Record why each equivalent file belongs to
the release. Review the game's proposed changes and publish them together. Use
the Uploads page to attach checked screenshots and videos from MCP under the login
that started the upload. The game editor shows a cache purge failure and can retry the purge
after publication.

The [catalog MCP](docs/mcp.md#catalog) can create games and releases,
edit release metadata, update the known-copy status of a registered SHA-1, and
add, move or remove checksums. It can also remove
an unused release. See the [manual curation workflow](docs/mcp.md#curate-one-release-at-a-time)
for the DAT fields to confirm before creating a release.

Code is MIT. Catalog metadata is CC BY-SA 4.0. Recorded screenshot licences
apply per image. The catalog licence grants no video rights. See
[LICENSE](LICENSE) and [LICENSE-DATA](LICENSE-DATA).

## Public API

| Request | Response | Shared cache |
| --- | --- | --- |
| `GET /v1/files/{sha1}.json` | Checksum, file status, game ID, system, region and revision | Seven days for a known checksum, one hour for a 404 |
| `GET /v1/games/{public_id}.json` | Game facts and text, earliest known release year, cover, releases and their files, verification, recordings and input overrides, pictures and videos | One day. Strong ETag and Last-Modified support conditional GET |
| `GET /v1/recordings/{public_id}.json` | Controller inputs from power-on and picture checkpoints for one video on one release | One day. Strong ETag and Last-Modified support conditional GET |
| `GET /v1/video-uploads/{upload_id}.json` | Owning game ID for a published video package | One day |

Kamal disables Thruster’s HTTP cache with `THRUSTER_CACHE_SIZE=0`. Cloudflare purges cannot invalidate a copy held by Thruster. Game ETags include the database timestamp to microsecond precision so rapid edits are visible on revalidation.

At the origin, known game, checksum, recording and video package responses carry a Cloudflare `Cache-Tag` built from the stable public game ID. Cloudflare consumes the header at the edge. Catalog changes record the game ID with the database update. A single Solid Queue job runs once a minute and purges up to 100 pending game tags per request. It skips an empty batch and keeps failed or newly edited tags for a later run. Old URL and prefix purges still cover untagged cache entries and cached unknown checksums. The media edge uses the video package route to tag the existing manifest and chapter URLs.

Both use `max-age=0` in the browser. A file can be known without being a good
copy or having been played. Verification is current per release and layer:
emulator, Steam Machine or Steam Deck. A retest overwrites one layer. A play
test applies to equivalent files registered on the same release. Each file
keeps its own known-copy status. The launcher shows its current device layer.

Screenshots and videos apply to all releases of the game on their system. A picture's `kind` is `title` or
`gameplay` for screenshots, `poster` for portrait 2:3 artwork, taller than
wide, and `landscape` for 16:9 backdrop artwork, wider than tall. Posters and
landscapes may be generated artwork. They belong to the game and apply to all its
systems, with `system: null`. A game has at most one of each, always at position 0.
The `cover_picture` is the poster, or the first title screenshot without one. A poster is up to 1280×1920 and a landscape up to 1920×1080, uploaded as PNG
or JPEG and stored as WebP, sized for the 1080p game page; title and gameplay screenshots are
PNGs. Each game can have one video per system, either a full playthrough
or a gameplay sample. To replace it, pass its `video_id` to `upload_video`.
Otherwise a second upload returns `video_already_exists` and remains confirmed.
Merging games with videos for the same system returns `merge_conflict` with
reason `video`. The video position is always zero. Each chapter has a `start` in seconds,
a `title` and a `url` for the AV1 + Opus WebM file the launcher downloads
and plays locally. The video `duration` is the end of the last WebVTT cue,
rounded up to whole seconds. A re-encode keeps its video ID and gives the
chapters fresh media URLs. Each video has an `is_sample` boolean. Set it to
`true` for a gameplay sample. Existing videos and uploads that omit the field
default to a full playthrough. Replacements retain the current value when
omitted. Use `update_video(video_id, is_sample)` to change it independently of
the video files.

A recording stores a playthrough video's inputs for the player's own copy.
The service accepts `Mesen` for NES, `bsnes` for SNES, `SameBoy` for Game Boy and Game Boy Color,
`tia` for Atari 2600, `ProSystem` for Atari 7800, `VICE x64sc` for C64,
`Mupen64Plus-Next` for Nintendo 64, and `PUAE` for Amiga. The recording, video and release must match
by system. The recorder's `gameboy` key maps to the catalog's
`gb`. Recordings may omit the SameBoy model or specify the launcher model for
their system, `{"sameboy_model":"Game Boy"}` for `gb` or
`{"sameboy_model":"Game Boy Color"}` for `gbc`.

Each release lists its recordings as `{id, video_id}`. The launcher offers
Play from here on supported releases with a matching recording. The
recording document has the emulator `core` name and
version, `video_start` (the frame shown at video time zero), the total
`frames`, `inputs` as runs from power-on, and one `checkpoints` entry per
chapter with the `frame` count reached and the `picture_sha1` of the picture
at that frame. Runs are `[buttons, frames]`, or
`[buttons, frames, stick_x, stick_y, c_stick_x, c_stick_y]` for Nintendo 64.
`buttons` is the player-one libretro RetroPad bitmask. Each analog axis is an
integer from -32767 to 32767, with zero at the center.
A recording never changes under its ID. Replacing it publishes
a new ID and the old one returns 404. For C64, `input_overrides` carries any
joystick port, video standard, true drive emulation when enabled, Start and
Select keys and button actions specified by the recording, and for Amiga its
button actions. `true_drive_emulation` is `enabled`; the replay default
`disabled` stores no drive emulation override.

Amiga recordings add `amiga_setup` to both the release's recording reference and
the recording document. It gives the `kickstart` profile, the release's whole disk
set as `disk_sha1s` in slot order starting at disk 1, and `drive_count`, the drives
mounted from power-on (1, or the disk count up to four). Each checksum covers the
whole ADF. The launcher needs all of those exact copies. An Amiga recording is
accepted only with its release's Kickstart, disk count, drive count and button
actions, and the release keeps them while the recording exists.

Edited Nintendo 64 recordings can include `video_timeline`, with
`frames_per_second` (50 or 60) and `segments` as `[first_frame, count]` pairs.
Frame 1 is the picture after the first emulator step. Segments are in ascending,
non-overlapping source-frame order, at or after `max(1, video_start)` and within
`frames`. They may skip gameplay. Their combined duration, rounded up to whole
seconds, equals the published video's duration. The timeline is bound to the
video package used at publication. Replacing that package with `upload_video`
removes recordings with a timeline; their old IDs return 404.

A game's `title` is its main title. `titles` maps ISO 639-1 language codes to
its titles in other languages, such as `{"ja": "Akumajō Dracula"}`, and is `{}`
when there are none.

Each release includes a Boolean `preferred`. Curators can recommend one release
per game and system or leave all releases unselected. The launcher can match
the recommendation to an installed file independently of a player's launch default.

A game's `preferred_system` is the system ID, such as `nes`, that curators
recommend when the game has releases on several systems, or `null` when they
recommend none. It always names a system the game has a release on. The
launcher can open that system's version by default when the player has files
for more than one.

Each release has `input_overrides`, an object of controller bindings and emulated console hardware
settings the launcher applies for that release. A setting that is absent
means the emulator's default, so most releases have `{}`. Settings and values
are Arcadary's own names. Each linked gamepad profile supplies its effective bindings.
NES has `expansion_port` with the value `none`, which disconnects an expansion
device the emulator would select: Lode Runner (USA) needs
`{"expansion_port": "none"}` so the Family BASIC Keyboard does not take over
Start and Right. On every system, releases can assign any of the
16 gamepad buttons to any input of that system with `<button>_action`, such as
`{"l2_action": "select"}` on SNES or `{"y_action": "run_stop"}` on Commodore 64.
`none` switches a button off, including on Amiga and Commodore 64.
On SNES and Nintendo 64, a button action takes precedence over its controller profile.
The system inputs are listed in [the MCP reference](docs/mcp.md#catalog).
Nintendo 64 profiles can route stick axes and describe each stick’s action.
The launcher uses the matched release’s profile for gameplay and Controls.

Every Amiga release includes `kickstart`, the Amiga model and Kickstart ROM
the release needs, which the launcher checks for on the player's device:
`a500-1.3` (A500, Kickstart 1.3), `a500plus-2.04` (A500+, Kickstart 2.04, for
games that need Kickstart 2) or `a1200-3.1` (A1200, Kickstart 3.1, for AGA games).
Creating an Amiga release with the field omitted stores `a500-1.3`. Curators
can set the requirement through the release editor or MCP `create_release`
and `edit_release`. Editing other fields keeps the requirement. An Amiga
release must always have a valid value. Other systems omit the field.

A multi-disk Amiga release publishes `disk_count` from 2 to 20 and a
`disk_number` from 1 to `disk_count` on each registered file. Several
equivalent SHA-1s can occupy the same slot. A curator can register disks over
several edits. Each checksum still identifies exactly one file and release.
The checksum lookup keeps its existing fields. Single-disk releases omit
both disk fields.

Set `disk_count` and the first file's `disk_number` in `create_release`, then
register the remaining files with `add_file`. Both `add_file` and `move_file`
require the disk number for a multi-disk destination. Use
`set_file_disk_number` to correct a registered file's slot. Setting
`disk_count` through `edit_release` on a single-disk Amiga release assigns all
its existing equivalent copies to disk 1. The count cannot be reduced below
an occupied slot. Pass `null` to restore single-disk mode after disks above
slot 1 have been removed or reassigned.

When two Amiga releases of the same game use a compatible secondary disk,
a curator can share that disk in the release editor or through MCP. The
recipient publishes `shared_disks` with each SHA-1 and `disk_number`. The
slot must match the source release and be at least 2. The source retains
ownership of the SHA-1 and remains the release identified by checksum lookup.
The recipient's `files` continue to list its own registered copies. The
`shared_disks` field appears only when the release has shared links.

For a release confirmed to work with multiple drives, set
`amiga_drive_count` to the smaller of `disk_count` and 4. With the field
omitted, the launcher uses one drive. Pass `null` to restore one drive.

New Arcade releases (`arcade`) require a `mame_shortname` from the pinned
MAME catalog. The game document publishes it on the release so the launcher
can stage the ZIP under that name. Register the SHA-1 of the complete ZIP.
An equivalent repack can have its own registered SHA-1 on the same release.

Child changes touch the game and invalidate its document. A file change or a
change to release fields in the lookup invalidates affected checksum URLs,
including a previously cached 404 when a file is added. A game document shape
change needs a `GameDecorator::DOC_VERSION` bump and an edge purge at cutover.

The [OpenAPI document](swagger/v1/swagger.yaml) is served at `/api-docs`.
Regenerate it with `mise run openapi` when routes or responses change.

## Large files in parts

Start an upload through MCP. The upload records your Basic username as its
uploader. Use its `upload_url` with a package-relative
file name appended. Send Basic credentials, the file's `Content-Type` and
`Content-Digest: sha-256=:BASE64:` for the bytes in each request. Up to
`limits.part_bytes` can go in one request. For a larger file, send sequential
ranges with `Content-Range: bytes FIRST-LAST/TOTAL`. Offsets are zero-based
and inclusive. Query `GET /v1/uploads/{upload_id}.json` for each file's
`received` offset before resuming. Confirm and publish through MCP under the
same login.

Use [`bin/media-upload`](docs/mcp.md#upload-local-media) to stage a native NES,
SNES, Nintendo 64, Game Boy, Game Boy Color, Atari 2600 or Atari 7800 PNG, or poster or landscape
artwork. It packages a local playthrough with one AV1 + Opus WebM file per
chapter and a `chapters.vtt` file, and can stage an NES playthrough's input
`recording.json`. Use `update_screenshot` to change a published screenshot's kind,
order or licence.

In Admin Screenshot review, use Approve or Reject on a pending screenshot or
poster. The Approved and Rejected filters show recorded decisions. Both actions
preserve the cover, gallery and public image files.

## Privacy and logging

A checksum request reveals the file's checksum and caller's IP address to the
service and CDN. Public reads are anonymous and caller-independent. The
application silences homepage and public catalog requests and authenticated admin, upload
and MCP requests. There are no player accounts, file names, device identifiers, or game
file uploads. From a staged recording the service keeps the inputs and
picture hashes. The file path, game name and whole-file checksum in it are
deleted with the staged file. Basic credentials and provenance are private. The upload
username appears only in authenticated admin responses. The published media
bucket is public.

Route only public catalog reads into the CDN cache. Keep `/admin`, `/mcp` and
`/v1/uploads` out of shared caches, including subpaths and normalized URLs.
Throttle and inspect only with delivery-layer request logging disabled.
Report copyright concerns to `takedown@arcadary.org`.

## Deployment

Kamal runs the service on the Hetzner host managed in
[arcadary/infrastructure](https://github.com/arcadary/infrastructure).
Cloudflare connects to the host on HTTPS port 443. The owner runs deployment manually using fnox-managed
secrets. The new schema is for a fresh SQLite volume. An old container and
database can be retired at cutover. Apply the fresh migration set and
re-upload the media for the catalog you build. No data migration is needed.

For the direct HTTPS origin, Kamal uses `SERVICE_ORIGIN_CERTIFICATE_PEM` and
`SERVICE_ORIGIN_PRIVATE_KEY_PEM` from fnox. Apply the Cloudflare-only firewall
rule before publishing port 443. A Kamal proxy reboot applies the port binding.
Kamal keeps internal HTTP available on its Docker network for rollback.

Production uses a persistent database volume and a separate staging volume
for uploads. R2 holds public media. The CDN purge token is used to invalidate
catalog URLs and removed media. Verify cache rules, strong ETags, edge 304s
and purge delivery before cutover.
