---
applyTo: "app/controllers/v*/**,config/routes.rb,swagger/**"
---

# API design

- Version the routes under `/v1`. Catalog JSON paths end in `.json`. Public reads are anonymous and caller-independent. The public media host serves the screenshots and videos. File provenance, editor and uploader details stay private.
- Use `GET /v1/files/{sha1}.json` to find a file's game and `GET /v1/games/{public_id}.json` to read the game page. Keep the documented browser and shared cache headers. The game document has a strong ETag and Last-Modified.
- Errors have `{"error":"<snake_case_code>"}`. Codes are stable. A missing checksum has a short shared cache lifetime. Other errors use `no-store`.
