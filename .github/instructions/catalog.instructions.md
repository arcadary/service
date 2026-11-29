---
applyTo: "app/models/{game,release,catalog_file}.rb,app/services/catalog*.rb,db/migrate/**"
---

# Catalog data

- The service database is the source of truth. New installations start with an empty catalog. The pinned NES metadata belongs in the reference-material repository.
- Keep stable game slugs and release provenance. Identify a file by a lowercase SHA-1 with the NES header removed. Admin additions require an equivalence note.
- Keep the current verification per release and layer. Require first-hand play of the exact file for a played result. Never persist uploader or editor identity in a public document.
