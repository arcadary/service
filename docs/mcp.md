# Arcadary catalog MCP

Connect to `https://api.arcadary.org/mcp` using stateless Streamable HTTP and
the shared admin Basic credentials. Clients should supply the Authorization
header from their secret store. The endpoint checks Host and Origin and
returns `Cache-Control: no-store`. MCP calls carry metadata. Use the
authenticated upload URLs for binary content. A tool returns either
`{data: ...}` or `{error: {code: ...}}` in its structured result. Data
objects may gain fields in a later deploy. Their output schemas allow fields
they do not list, so a client that listed the tools earlier keeps validating
results. Ignore fields you do not know.

For Claude Code, the repository's `.mcp.json` supplies a static header from
`ARCADARY_CATALOG_AUTHORIZATION` and a `headersHelper` that reads the login from
fnox through mise. A nonempty fnox login overrides the static header. If fnox
fails or returns no login, the helper returns `{}`, preserving the static header.
The helper needs mise, fnox and the age key, and runs only after the project
folder is trusted. Claude removes credential environment variables before
running project helpers; it expands the static header itself.

## Catalog

| Tool | Use |
| --- | --- |
| `search_games`, `search_releases` | Filter by title, alternative title or identifier/name with optional `query`. Continue with `next_after_id` as `after_id`. Up to 50 items per call. |
| `get_game`, `get_release` | Supply exactly one of `id` or `sha1`. Game IDs are stable slugs. Release IDs are integers returned by catalog tools. |
| `create_game` | Supply `title` and optional titles, developer, genre, players, about, impact and significance. The title supplies the stable `public_id` by default. If the slug is taken, supply a unique lowercase slug. Set `preferred_system` with `edit_game` once the game has releases. |
| `edit_game` | Edit title, titles, `preferred_system`, developer, genre, players, About, impact or significance. `titles` maps ISO 639-1 language codes to titles in other languages, such as `{"ja": "Akumajō Dracula"}`, and replaces the whole map. `{}` clears it. `preferred_system` is the supported system ID the launcher opens by default when the game has releases on several systems; the game needs a release on that system, otherwise `invalid_input`. Null clears other optional fields. |
| `merge_games` | Supply `source_id` and `target_id` to fold a duplicate game into another. See [Merge duplicate games](#merge-duplicate-games). |
| `create_release` | Supply `game_id`, the supported `system` ID, the confirmed `dat_name`, the first lowercase `sha1` and its `status` (`verified` or `unverified`). Region, revision, label, year, publisher, `preferred` and `input_overrides` are optional. For multi-disk Amiga releases, supply `disk_count` and the first file's `disk_number`; `amiga_drive_count` and `shared_disks` are optional. The release and its first file are saved together. |
| `edit_release` | Supply the release `id` and changes to `dat_name`, region, revision, label, year, publisher, `preferred`, `input_overrides`, `disk_count`, `amiga_drive_count` or `shared_disks`. Pass `preferred: true` to replace the recommendation for this game and system, or `false` to clear it on this release. Omit the field to keep its value. Null clears optional metadata fields such as region and year. The DAT entry name must be unique on the system. |
| `add_file` | Add a lowercase SHA-1 with `release_id`, `status` and a required `note` explaining why it belongs to the release. Supply `disk_number` for a multi-disk Amiga destination, allowing equivalent copies per slot. The file's source is `admin`. |
| `set_file_status` | Supply `release_id`, the registered lowercase `sha1` and `status` (`verified` or `unverified`). Use `verified` when the checksum matches a known good dump. Returns the file entry. The release's play-test results and other files keep their current status. |
| `set_file_disk_number` | Supply `release_id`, the registered lowercase `sha1` and `disk_number` to correct a file's slot on a multi-disk Amiga release. Returns the file entry. |
| `move_file` | Supply `sha1`, the destination `release_id` and a `note` explaining why it belongs there. Supply `disk_number` for a multi-disk Amiga destination. The destination must differ from the current release. A file with a recorded video can only move within the same game and system. A file a recording was checked with stays on its release. |
| `remove_file` | Supply `sha1`. Keep the last file of each release and any file with a recorded video or a recording checked with it. |
| `remove_release` | Supply `release_id`. The release must have no files or pictures and all three verification results must be `unknown`. Moving the last file can empty a release. Removing the game's last release on its preferred system clears `preferred_system`. |
| `set_verification` | Supply the release ID and exact file SHA-1. Overwrite the current result for `emulator`, `steam_machine` or `steam_deck`. |

Catalog and media edits use the authenticated Basic login. Verification states are `works`, `attention`,
`does_not_work` and `unknown`. A played result takes `core_version` and
an ISO 8601 `tested_at` with time zone. Attention also needs a short public
`reason`. Recording unknown withdraws the previous result for that layer. The result
applies to equivalent files registered on the release. File status remains
specific to the SHA-1.

`input_overrides` sets emulated console hardware for one release, such as
`{"expansion_port": "none"}` on NES to disconnect an expansion device the
emulator would select. Within it, a setting with a value sets it, a null
setting restores the emulator default, and a setting you leave out keeps its
value; omitting `input_overrides` changes none of them. `get_release` and the
game document return the stored settings, `{}` when none are set. A setting
the release's system does not register, or an unsupported value, returns
`invalid_input` and changes nothing.

On Commodore 64, `joystick_port` is `port_1` or `port_2`, `video_standard` is
`pal` or `ntsc`, and `start_key` and `select_key` each accept `space`, `return`
or `f1` through `f8`. They independently set the key sent on a tap of the first
controller's Start and Select buttons, respectively.
`true_drive_emulation` is `enabled` for a disk whose fast loader or copy
protection only runs on an emulated 1541 drive: the launcher then emulates the
drive in replays and play from here as well, not only in live play. It is
`disabled` for a disk that only loads without drive emulation: the launcher
then leaves it off in live play as well.

On Arcade, `two_player_start` is `select_start` for a game whose players take
turns on the first controller: holding Select and tapping Start then starts a
two-player game. Start on the second controller always does.

On every system, `<button>_action` assigns one of the first
controller's buttons to an input of that system. Any button can send any input,
including buttons the original controller did not have. The buttons are `a`, `b`,
`x` and `y` by their face labels (`a` is the bottom face button), `start`,
`select`, `up`, `down`, `left`, `right`, `l`, `r`, `l2`, `r2`, `l3` and `r3`.
A button without a setting keeps its usual role, and `none` makes it do nothing.
Consoles accept these inputs, plus `up`, `down`, `left` and `right`:

| System | Inputs |
| --- | --- |
| `nes`, `gb`, `gbc` | `a`, `b`, `select`, `start` |
| `snes` | `a`, `b`, `x`, `y`, `l`, `r`, `select`, `start` |
| `arcade` | `a`, `b`, `x`, `y`, `l`, `r`, `l2`, `r2`, `l3`, `r3`, `select` (insert coin), `start` |
| `n64` | `a`, `b`, `z`, `l`, `r`, `start`, `c_up`, `c_down`, `c_left`, `c_right` |
| `ps1` | `cross`, `circle`, `square`, `triangle`, `l1`, `r1`, `l2`, `r2`, `l3`, `r3`, `select`, `start` |
| `atari2600` | `fire`, `select`, `reset` |
| `atari7800` | `fire_1`, `fire_2`, `select`, `pause`, `reset` |

On SNES and Nintendo 64, a button's `<button>_action` takes precedence over the
release's controller profile. On Commodore 64, an action is
`joy_up`, `joy_down`, `joy_left`, `joy_right`, `fire`, `swap_joystick_port`,
`keyboard` (the on-screen keyboard) or a C64 key: `a` to `z`, `0` to `9`,
`f1` to `f8`, `space`, `return`, `run_stop`, `restore`, `commodore`, `ctrl`,
`clr_home`, `inst_del`, `left_shift`, `right_shift`, `shift_lock`,
`cursor_up`, `cursor_down`, `cursor_left`, `cursor_right`, `pound`,
`up_arrow`, `left_arrow`, `at`, `asterisk`, `plus`, `minus`, `colon`,
`semicolon`, `equals`, `comma`, `period` or `slash`. `f2`, `f4`, `f6`, `f8`,
`cursor_up` and `cursor_left` press SHIFT with the key, as on the real
machine.

On Amiga, an action is `mouse_left`, `mouse_right`, `mouse_middle`,
`joy_up`, `joy_down`, `joy_left`, `joy_right`, `fire`, `fire_2`,
`keyboard` (the on-screen keyboard) or an Amiga key: `a` to `z`, `0` to `9`,
`f1` to `f10`, `backspace`, `tab`, `return`, `escape`, `space`, `quote`,
`comma`, `minus`, `period`, `slash`, `semicolon`, `less`, `equals`,
`leftbracket`, `backslash`, `rightbracket`, `backquote`, `up`, `down`,
`left`, `right`, `delete`, `capslock`, `lshift`, `rshift`, `lalt`, `ralt`,
`help`, `ctrl`, `amiga_left`, `amiga_right`, `kp0` to `kp9`, `kp_period`,
`kp_divide`, `kp_multiply`, `kp_minus`, `kp_plus`, `kp_enter`,
`kp_leftparen` or `kp_rightparen`. `none` is also accepted on both computers.

A key or joystick action is held for as long as the button is held.
`start_action` applies to a tap of Start, since holding Start opens the
launcher menu. A release sets either `start_key` or `start_action`, and either
`select_key` or `select_action`; setting both returns `invalid_input`.

A multi-disk Amiga release publishes `disk_count` from 2 to 20 and a
`disk_number` from 1 to `disk_count` on each registered file. Several
equivalent SHA-1s can occupy the same slot. A curator can register disks over
several edits. Each checksum still identifies exactly one file and release.
The checksum lookup keeps its existing fields. Single-disk releases omit
both disk fields.

Setting `disk_count` through `edit_release` on a single-disk Amiga release
assigns all its existing equivalent copies to disk 1. Pass `null` to restore
single-disk mode after disks above slot 1 have been removed or reassigned.
For a release confirmed to work with multiple drives, set
`amiga_drive_count` to the smaller of `disk_count` and 4. With the field
omitted, the launcher uses one drive. Pass `null` to restore one drive.

Set `shared_disks` on a multi-disk Amiga release to allow explicitly
compatible secondary disks from other Amiga releases of the same game.
Supply the full list of `{ "sha1": "…", "disk_number": 2 }` entries. The
SHA-1 must be registered to another release at the same slot, from 2 through
the recipient's `disk_count`. A SHA-1 may appear once per recipient. Omit
`shared_disks` to keep the current links or supply `[]` to clear them. The
public and admin release documents omit the field when the list is empty.
The owning release remains the result of a lookup by SHA-1. Renumbering,
moving or removing a shared source file returns `file_shared` until the
curator clears its links. A recipient's disk count must cover every retained
shared slot.

A duplicate or invalid game ID, duplicate DAT entry name or SHA-1, move to
the current release, `disk_number` outside `1..disk_count`, or lowering
`disk_count` below an occupied slot returns `invalid_input`. A concurrent unique-key collision
returns `conflict`. A move that crosses a recorded video's game or system
returns `target_mismatch`. Setting the status of an unknown SHA-1 returns
`not_found`. A release mismatch returns `invalid_input`. The
`file_has_recordings` guard prevents `move_file`, `remove_file` and
`set_file_disk_number` from changing a file used by a recording, including an
Amiga secondary disk. The shared-source and video guards above can take
precedence. Removing a `shared_disks` link through
`edit_release` also returns `file_has_recordings` while a recording on that
release uses the disk. Changing the `kickstart`, `disk_count`,
`amiga_drive_count` or a `<button>_action` of an Amiga release with a
recording returns `release_has_recordings`. Removal guards also return `last_file`,
`file_has_videos` or `release_in_use`.

### One game per game

Group releases into as few games as possible. Ports, regional names, revisions
and versions for other systems of the same game are one game, even when a port
adds or changes levels: both NES Tetris releases are one Tetris, and the N64
Quake II is part of Quake II. Create a separate game only when it is clearly a
different game that shares a name, such as the 8-bit Sonic the Hedgehog, or a
remake with a much updated experience. Titles carry no system name, such as
"(N64)" or "(C64)". Before `create_game`, search under the other names and
alternative titles, and add the release to the existing game. Fold a
duplicate in with `merge_games`.

### Merge duplicate games

`merge_games` moves the source game's releases with their SHA-1s and
verification, pictures, videos, recordings and controller profiles to the
target, then deletes the source game. Moved pictures and videos go after the
target's own. Media files stay where they are. The target keeps its title,
facts, text and controls, and takes the source's titles, preferred system,
developer, genre, players, About, impact, significance or controls only where
it has none. The source ID
returns 404 afterwards. A merge cannot be undone.

A clash returns `merge_conflict` with a `reason` and changes nothing:
`same_game`, `poster` or `landscape` (both games have one), `picture` (both
have the same image), `preferred_release` (both prefer a release on one
system), `controller_profile` (both have a profile with that name) or
`controls` (the labels differ). Remove or change one side, then merge again.
The admin offers the same merge from the source game's page.

### Curate one release at a time

1. Search for the game and release first, including a lookup by SHA-1 if known.
2. Use Redump for PlayStation discs and the pinned No-Intro DAT for systems covered by No-Intro. Propose the exact
   entry name for `dat_name`, the region and the revision, including any absent
   values. Wait for Ben to confirm all three
   for this release before creating any records for it.
3. Create the game if needed, then create the release with its system
   (`nes`, `snes`, `n64`, `ps1`, `gb`, `gbc`, `atari2600`, `atari7800`, `c64`, `amiga` or `arcade`) and first SHA-1. For NES, hash the ROM
   without the 16-byte iNES header. For SNES, omit any 512-byte copier header.
   For Nintendo 64, hash the ROM in big-endian `.z64` byte order.
   For PlayStation, hash the complete self-contained `.chd` file. Use Redump track
   hashes to verify the disc contents. Each equivalent CHD encoding can have its own file hash.
   For Amiga, hash each complete `.adf` disk image separately and record its catalog provenance.
   For Game Boy, Game Boy Color and Commodore 64, use the SHA-1 of the whole game file.
   For Atari 2600, use the No-Intro SHA-1 for
   the whole cartridge file. For Atari 7800, use the No-Intro SHA-1 for the
   exact `.a78` file or headerless ROM payload. The exact checksum lookup
   identifies the system for a headerless `.bin` on either Atari console.
   For Arcade, confirm the release and machine shortname against the pinned
   MAME catalog. Pass the confirmed entry name as `dat_name`, the machine
   shortname as `mame_shortname`, and the SHA-1 of the complete ZIP.
   Use `edit_release` to correct a shortname and `add_file` to register a
   repacked ZIP after confirming its ROM contents are equivalent.
   Send the checksum only. Record each additional equivalent checksum
   separately with its reason.

## Uploads and media

1. Call `request_upload` with `type` (`screenshot`, `video` or `recording`). The service
   records the Basic username as the uploader. The upload ID expires after
   24 hours.
2. PUT each file to `upload_url` plus its package-relative name. Use the
   same Basic credentials with Content-Type and Content-Digest. Follow the
   [resumable part protocol](../README.md#large-files-in-parts) for large files.
3. Call `confirm_upload` with the upload ID using the same Basic username. Poll
   until `confirmed` or `rejected`, or read the upload URL's status with
   `GET /v1/uploads/{upload_id}.json`. Send missing parts if confirmation
   returns `upload_incomplete`. If checking returns to `open`, retry
   confirmation.
4. Using the same Basic username, call `upload_screenshot` with the upload ID,
   `kind` and image `licence`. Pass the source `release_id` for a `title` or `gameplay`
   screenshot, or the `game_id` for a `poster` or `landscape`. Call
   `upload_video` with the upload ID, exact recorded `sha1`, `kind: playthrough`
   and a title. For a replacement, pass the existing `video_id`. Call
   `upload_recording` with the upload ID, the `video_id` and the exact `sha1`
   the recording was checked with. The new media appears on the game page as
   soon as the tool succeeds.

Confirmation and attachment return `upload_conflict` if the login differs
from the stored uploader. Stage the media again if a pending upload still has
a manually entered uploader that differs from the login.

List media by `game_id` with `list_screenshots` or `list_videos`. Use
`update_screenshot` with `picture_id` to change kind, position or licence,
and `update_video` to change title or position. Positions are zero-based
within the game, system and kind. A screenshot changing kind goes last in
the new kind by default. An out-of-range screenshot position returns
`invalid_input`. Use `remove_screenshot` or `remove_video` to withdraw
media and queue storage deletion and CDN invalidation. Recording file identity
and uploader are only in admin responses. `list_videos` shows each video's
recordings as `{id, release_id, sha1, core_version, frames}`. Use
`remove_recording` with that `id` as `recording_id` to withdraw one.
Removing a video removes its recordings.

For an Amiga recording, supply the boot disk's whole ADF SHA-1 in `gameSha1` and
each additional disk's SHA-1 in the `disks` array, starting at disk 2. Record it
with the release's settings: PUAE in PAL mode with the model and Kickstart of its
`kickstart`, its drive count and its `<button>_action` settings as `buttonActions`.
The service ignores the local media paths. Attach the recording using the boot
disk SHA-1. The hashes must match the release's disk slots, and the settings must
equal the release's. The release's recording reference and recording document
both expose the captured `amiga_setup`, and the recording document the button
actions, so the launcher replays it with the settings it was recorded with.
While the recording exists, the release keeps those settings: see
[Recordings](#recordings).

Find a screenshot or poster by `id` and `review_status` in `list_screenshots`.
Use `pending` to identify a picture awaiting review. A null status means the
picture is outside the review queue. Pass its ID as `picture_id` to
`approve_screenshot` using the catalog admin login. It returns the picture with
`review_status: approved`, including on repeat calls. A picture that is missing
or ineligible for approval returns `not_found`.
Approval records the review result for that picture without changing its
publication or gallery position.

### Video packages

Send `chapters.vtt` as `text/vtt` with 1 to 256 titled, non-overlapping cues
in chronological order. Send one AV1 + Opus `video/webm` file per cue,
numbered `chapter-001.webm`, `chapter-002.webm` and so on in cue order, with
no gaps or extra files. `chapters.vtt` can be up to 1 MiB and each chapter
file up to 480 MiB, within the 2 GiB upload limit. The service checks the
cues and the four-byte EBML header of each chapter file. Confirmation rejects
an invalid file set, content type or chapter header with
`invalid_chapter_files`, and invalid cues with `invalid_chapters`.

Videos expose chapters as `{start, title, url}`. Each `start` is in seconds
and each `url` points to the WebM file. Video duration is the end of the last
cue rounded up to whole seconds. Replace the package to change chapter starts
or count. Replacement and removal delete the old package and purge its cached
files.

A screenshot upload accepts one PNG or JPEG file up to 4 MiB, 1920 pixels wide
and 1920 pixels high. The kind chosen in `upload_screenshot` sets the final
limit. A `title` or `gameplay` screenshot must be a PNG of at most 1 MiB, up to
1024 pixels wide and 960 pixels high or the system's larger capture size. A
`poster` may be up to 1280×1920 and a `landscape` up to 1920×1080, as PNG or
JPEG on every system, sized for the 1080p game page. Posters and
landscapes are stored re-encoded as WebP (quality 90) under a `.webp` URL. An image too large for its kind returns
`upload_rejected`; a JPEG or a file over 1 MiB for a screenshot, or artwork in
the wrong orientation, returns `invalid_input`, as does `update_screenshot`
moving a picture to a kind it does not fit or artwork to another kind. A screenshot
moved to `poster` or `landscape` then belongs to the whole game.
The source release determines the screenshot's system. Uploading the same
picture again on that system returns the existing picture. Attaching identical
pixels from the same game to a different system returns `target_mismatch`.

### Recordings

A recording upload accepts one `recording.json` file as `application/json`,
up to 4 MiB, in the format the playthrough tooling writes. The service reads
these fields and ignores every other key:

| Field | Accepted |
| --- | --- |
| `system` | `nes`, `snes`, `gb`, `gbc`, `atari2600`, `atari7800`, `c64` `n64` or `amiga`. The recorder's `gameboy` alias maps to `gb`. |
| `coreName` | `Mesen` for NES, `bsnes` for SNES, `SameBoy` for Game Boy and Game Boy Color, `tia` for Atari 2600, `ProSystem` for Atari 7800, `VICE x64sc` for C64, `Mupen64Plus-Next` for Nintendo 64 or `PUAE` for Amiga |
| `coreVersion` | The exact version reported by the core, up to 32 characters. Use letters, digits, `.`, `+` or `-`. A single internal space can precede a letter or digit, as in `1.3e 8a88014`. |
| `options` | Absent or `{}`. SameBoy accepts `{"sameboy_model":"Game Boy"}` for `gb` or `{"sameboy_model":"Game Boy Color"}` for `gbc`. C64 accepts `vice_joyport` (`1` or `2`), `vice_c64_model` (`C64 PAL` or `C64 NTSC`), `vice_drive_true_emulation` (`enabled` or `disabled`) and fixed VICE settings that match the launcher’s replay defaults. Amiga accepts the PUAE profiles, multidrive setting and fixed values below. Option values are strings. |
| `startKey` | Optional C64 key sent by a recorded Start tap. Accepts `Space`, `Return` or `F1` through `F8`, case-insensitively. |
| `selectKey` | Optional C64 key sent by a recorded Select tap, with the same values as `startKey`. |
| `buttonActions` | Optional C64 or Amiga object from a button name to an action, with the buttons and the system's actions of `<button>_action`, such as `{"y": "run_stop"}` on C64 or `{"start": "f1"}` on Amiga. On C64, `start` cannot be combined with `startKey`, nor `select` with `selectKey`. |
| `gameSha1` | Required for Amiga: the boot disk's whole-ADF SHA-1, 40 lowercase hexadecimal digits. Ignored for other systems. |
| `disks` | Optional Amiga secondary disks as objects with `sha1`, starting at disk 2 in drive order. Each `sha1` is a whole-ADF checksum, 40 lowercase hexadecimal digits. Omit or send `[]` for one disk. Local media paths are ignored. |
| `chapters` | 1 to 1024 chapters. Each has `runs`, a non-empty list of input runs starting with the player-one RetroPad bitmask from 0 to 65535 and a positive frame count, and `pictureSha1`, 40 lowercase hexadecimal digits for the picture after the chapter's last frame. At most 8,000,000 frames in total. |
| `videoStart` | The number of frames run before the first filmed chapter: 0 or the frame count at which a later chapter starts |
| `videoTimeline` | Optional for edited Nintendo 64 video. Object with the published video package’s `uploadId`, `framesPerSecond` (50 or 60), and 1 to 1024 `segments`. Each segment is `[firstFrame, count]`. Frame 1 is the picture after the first emulator step. |

Most systems use `[buttons, frames]`. Nintendo 64 uses
`[buttons, frames, stick_x, stick_y, c_stick_x, c_stick_y]`. Each axis is an
integer from −32767 to 32767, with zero for a centered axis. The launcher
uses the recorded Mupen64Plus-Next version, Angrylion, CXD4, a 15% stick
deadzone and 100% stick sensitivity for replay.

Edited segments must be ascending and non-overlapping, start at or after
`max(1, videoStart)`, and stay within the recording's total frames. Each count
is positive. Segments may skip gameplay. At `upload_recording`, their combined
frame count divided by `framesPerSecond`, rounded up to whole seconds, must
equal the published video duration. A duration mismatch returns
`upload_rejected`. A timeline whose `uploadId` differs from the video's current
upload returns `target_mismatch`. Both failures leave the upload `confirmed`
with no `rejection_reason` and preserve any existing recording. Replacing the
video package through `upload_video` removes recordings that have a timeline;
their old IDs return 404.

#### Amiga replay settings

PUAE recordings use PAL (50 Hz). Set both `puae_model` and
`puae_kickstart` to one of these pairs, or omit both for `a500-1.3`:

| `puae_model` | `puae_kickstart` | Published `amiga_setup.kickstart` |
| --- | --- | --- |
| `A500` | `kick34005.A500` | `a500-1.3` |
| `A500PLUS` | `kick37175.A500` | `a500plus-2.04` |
| `A1200OG` | `kick40068.A1200` | `a1200-3.1` |

`puae_floppy_multidrive` sets the drive count, as the launcher does in live
play: `enabled` mounts the first disks in DF0 to DF3 from power-on, up to the
disk count or four drives, and `disabled` mounts only DF0. A recording with
several disks must set it; a single-disk recording may omit it. A recording
lists the release's whole disk set, up to 20 distinct checksums. The
recorded inputs cannot swap disks, so with one drive the replay reads only
the boot disk. `startKey` and `selectKey` must be absent or null for Amiga.
Button actions go in `buttonActions`, not in `puae_mapper_*` options.

The following options may be omitted or supplied with these exact values.
Other options or values return `unsupported_options`:

| Option | Value |
| --- | --- |
| `puae_video_standard` | `PAL` |
| `puae_video_resolution` | `lores` |
| `puae_floppy_sound` | `85` |
| `puae_floppy_sound_type` | `internal` |
| `puae_floppy_sound_empty_mute` | `enabled` |
| `puae_floppy_write_protection` | `disabled` |
| `puae_floppy_write_redirect` | `disabled` |
| `puae_use_whdload` | `disabled` |
| `puae_use_boot_hd` | `disabled` |
| `puae_mapper_r3` | `TOGGLE_VKBD` |
| `puae_mapper_start` | `---` |
| `puae_mapper_select` | `---` |

#### Publication and rejection

Confirmation rejects the upload with `invalid_recording_file`,
`unsupported_system`, `unsupported_core`, `unsupported_options`,
`invalid_recording_chapters`, `invalid_video_start` or `invalid_video_timeline`.
A body that is not JSON is refused at the PUT with HTTP 400. `upload_recording` stores the runs
joined from power-on, one checkpoint per chapter, the core name and version
and the video start. Edited Nintendo 64 recordings publish `video_timeline`
with `frames_per_second` and `segments`; the public document omits `uploadId`.
For C64, it publishes any supplied replay settings as
`input_overrides` with `joystick_port` (`port_1` or `port_2`),
`video_standard` (`pal` or `ntsc`), `true_drive_emulation` (`enabled`),
a lowercase `start_key` and `select_key`, and one `<button>_action` per entry in
`buttonActions`. The replay default `disabled` stores no drive emulation override.
For Amiga, it publishes the `buttonActions` the same way, and stores `gameSha1` followed
by `disks[].sha1` as `amiga_setup.disk_sha1s` in slot order from disk 1,
together with the captured `kickstart` profile and `drive_count` (1 to 4).
Both `releases[].recordings` references and the anonymous
`GET /v1/recordings/{public_id}.json` document include this `amiga_setup`.
Other systems omit it. It drops `media` and `game`, and ignores `gameSha1`
outside Amiga. The recording
belongs to the video and to the release of the given `sha1`, which must be on
the video's game and system. The recording must also match that system. A
mismatch returns `target_mismatch`. An Amiga recording's boot disk must be
the attachment's `sha1`, and each checksum must occupy the matching disk
slot, either on that release or through an explicit `shared_disks` link for
a secondary disk; otherwise it returns `target_mismatch`. Its `kickstart`,
disk count, drive count (`amiga_drive_count`, or 1 without it) and button
actions (every `<button>_action` of the release, and no others) must equal
the release's; otherwise it returns `settings_mismatch`. Both fail before
replacing an existing recording. While an Amiga release has a recording,
`edit_release` refuses to change its `kickstart`, `disk_count`,
`amiga_drive_count` or a `<button>_action` with `release_has_recordings`.
Remove the recording, change the setting, and record again. Attaching to a video and release that
already have a recording replaces it under a new ID. Staging a recording does
not need media storage.

### Upload local media

Supply the Basic header through `ARCADARY_CATALOG_AUTHORIZATION`. Use `ARCADARY_CATALOG_BASE_URL`
to override the default origin `https://api.arcadary.org`, for example
`http://localhost:3000` with local credentials.

```sh
fnox exec -- bin/media-upload screenshot title.png
fnox exec -- bin/media-upload screenshot landscape.jpg
fnox exec -- bin/media-upload video recording.mp4 --chapters chapters.txt
fnox exec -- bin/media-upload recording recording.json
```

Capture gallery screenshots at native resolution without scaling or filters.
The helper accepts NES at 256×240, Atari 2600 at 160×228 (NTSC) or 160×268 (PAL),
and Atari 7800 at 320×223 (NTSC) or 320×272 (PAL).
SNES captures can be 256 or 512 pixels wide and 224, 239, 240, 448, 478 or 480 pixels high.
The helper accepts Nintendo 64 captures at 320×240 or 640×480 and Game Boy and Game Boy Color captures at 160×144.
Use the native VICE screenshot size for Commodore 64 (for example 384×272 on PAL).
The helper also accepts a portrait PNG or JPEG up to 1280×1920 for a
`poster`, and a wide PNG or JPEG up to 1920×1080 for a `landscape`. A poster must
be taller than wide and a landscape wider than tall. Each game has at most one of
each, shown on all its systems. Attaching a new one replaces the current one and
deletes its image. The poster is the game's cover in the launcher.
Uploaded screenshots can be reviewed in the admin or with `approve_screenshot`.

For video, the helper reads the recording's
duration with `ffprobe` and encodes each chapter locally with `ffmpeg`.
It requires `ffprobe` alongside `ffmpeg` and the `libsvtav1` and `libopus`
encoders. The WebM files keep the source resolution and frame rate, using
AV1 at CRF 40, preset 6 and `yuv420p`, with Opus at 64 kbit/s. The recording
must have an audio track. Write the UTF-8 chapters file with one
`seconds | title` per line, such as `0 | Start` and `45.250 | Stage 2`. Start
times must increase and fall inside the video. Each file runs from its chapter
start to the next start or the end of the recording.

The helper creates a lease, sends each file with its part digests, checks the
received offset after a transfer interruption, and polls for confirmation.
It prints the upload ID on stdout and exits unsuccessfully if the service
rejects it. To publish a confirmed upload, pass its ID to `upload_screenshot`,
`upload_video` or `upload_recording` under the same Basic login.

### SNES and Nintendo 64 gamepad assignments

Use `set_controller_profile` to save a mapping once for several releases of the same game and system. The profile is identified by `game_id`, `system` and `profile_name`. On creation, pass the desired release IDs. On subsequent edits, omit `release_ids` to keep its membership. An explicit list replaces membership, moves selected releases from any previous profile, and detaches removed releases. An empty list detaches all releases. `get_game` returns the named profiles and their current membership.

For Lemmings, select the four SNES releases in the game editor, or use their IDs with the MCP tool. Set `bindings` to `{"pad_south":"a","pad_east":"b","pad_lt":"l","pad_rt":"r"}`. Each edit replaces the bindings object. Omitted buttons use standard assignments. Supported sources are the four face positions, `pad_lb`, `pad_rb`, `pad_lt` and `pad_rt`. Targets are the SNES buttons `a`, `b`, `x`, `y`, `l` and `r`. Multiple physical controls may send the same button.

For Mario Kart 64 (USA), select its N64 release and set `bindings` to `{"pad_east":"b","pad_north":"z","pad_lt":"b","pad_rt":"a"}`. N64 profiles accept these four physical inputs and the native targets `a`, `b` and `z`. Use `edit_game.controls` for descriptions keyed to native controls, including `z`, `stick` and `c-buttons`. The item instructions belong on `z` so clients show them next to the button that sends Z.

The public game document includes the effective assignments in each linked release's `input_overrides`. The launcher continues to resolve the ROM by checksum. Game controls describe actions using the emulated button names.

Nintendo 64 profiles can also map the first gamepad’s sticks. The native analog stick
starts on the left and C directions on the right. `pad_reverse_right_y` reverses
the physical right stick’s vertical axis before `pad_swap_x` and `pad_swap_y`
exchange the indicated axes. Set a rule to `always`, or supply a masked byte
comparison in N64 RDRAM, such as `000100&01=01`. The six hexadecimal digits
identify the byte offset in guest order. The next two mask that byte and the
last two give the expected value. Two comparisons separated by a comma must
both match. Missing rules leave their axes alone. An optional `pad_sticks_when`
limits the entire stick mapping to a gameplay context. Outside it the native
controls apply. These rules read game state without changing the player's save.
`pad_left_stick_action` and `pad_right_stick_action` name the actions in Controls.
Each is a single-line label of up to 24 characters with at least one non-whitespace character.
Publish a verified title's rules and descriptions in the same profile.
