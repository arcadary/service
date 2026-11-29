# Arcadary catalog MCP

Connect to `https://api.arcadary.org/mcp` using stateless Streamable HTTP and
the shared admin Basic credentials. Clients should supply the Authorization
header from their secret store. The endpoint checks Host and Origin and
returns `Cache-Control: no-store`. MCP calls carry metadata. Use the
authenticated upload URLs for binary content. A tool returns either
`{data: ...}` or `{error: {code: ...}}` in its structured result.

## Catalog

| Tool | Use |
| --- | --- |
| `search_games`, `search_releases` | Filter by title or identifier/name with optional `query`. Continue with `next_after_id` as `after_id`. Up to 50 items per call. |
| `get_game`, `get_release` | Supply exactly one of `id` or `sha1`. Game IDs are stable slugs. Release IDs are integers returned by catalog tools. |
| `edit_game` | Edit title, developer, genre, players, About, impact, significance or `cover_picture_id`. Null clears an optional field. A null cover falls back to the first title screenshot. |
| `edit_release` | Edit label, year or publisher. |
| `add_file` | Add a lowercase SHA-1 with `status` and a required equivalence `note`. The file's source is `admin`. |
| `set_verification` | Supply the release ID and exact file SHA-1. Overwrite the current result for `emulator`, `steam_machine` or `steam_deck`. |

Catalog edits take `editor`. Verification states are `works`, `attention`,
`does_not_work` and `unknown`. A played result takes `core_version` and
an ISO 8601 `tested_at` with time zone. Attention also needs a short public
`reason`. Recording unknown withdraws the previous result for that layer. The result
applies to equivalent files registered on the release. File status remains
specific to the SHA-1.
Editor names are accepted as text. Uploads retain their uploader.

## Uploads and media

1. Call `request_upload` with `type` (`screenshot` or `video`) and
   `uploader`. The returned upload ID expires after 24 hours.
2. PUT each file to `upload_url` plus its package-relative name. Use the
   same Basic credentials with Content-Type and Content-Digest. Follow the
   [resumable part protocol](../README.md#large-files-in-parts) for large files.
3. Call `confirm_upload` with the upload ID and the same uploader. Poll
   until `confirmed` or `rejected`, or read the upload URL's status with
   `GET /v1/uploads/{upload_id}.json`. Send missing parts if confirmation
   returns `upload_incomplete`. If checking returns to `open`, retry
   confirmation.
4. Call `upload_screenshot` with the release ID, uploader, `kind`
   (`title` or `gameplay`) and image `licence`. Call `upload_video`
   with the exact recorded `sha1`, uploader, `kind: playthrough` and a
   title. For a replacement, pass the existing `video_id`. The new media
   appears on the game page as soon as the tool succeeds.

List media by `game_id` with `list_screenshots` or `list_videos`. Use
`update_video` to change the title or zero-based position within the game,
system and kind. Use `remove_screenshot` or `remove_video` to withdraw
media and queue storage deletion and CDN invalidation. These edits take
`editor`. Recording file identity and uploader are only in admin responses.

### Video packages

Send an HLS VOD package with `index.m3u8`, its referenced playlists and
MPEG-TS or fragmented MP4 files, and optional `chapters.vtt`. Paths are
relative to the package. Chapters are checked against the timeline and
published as start times in seconds and titles. A screenshot upload accepts
one PNG that decodes successfully inside the NES size limit.
