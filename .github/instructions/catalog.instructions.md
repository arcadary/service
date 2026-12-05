---
applyTo: "app/models/{game,release,catalog_file}.rb,app/services/catalog*.rb,db/migrate/**"
---

# Catalog data

- The service database is the source of truth. New installations start with an empty catalog. The pinned NES metadata belongs in the reference-material repository.
- Keep stable game slugs and release provenance. Identify a file by its lowercase catalog SHA-1. Remove the 16-byte iNES header for NES and any 512-byte copier header for SNES. For Atari 7800, use the No-Intro SHA-1 for the exact `.a78` file or headerless ROM payload. Admin additions require an equivalence note.
- Keep the current verification per release and layer. Require first-hand play of the exact file for a played result. Never persist uploader or editor identity in a public document.
