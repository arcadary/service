---
applyTo: "app/decorators/**"
---

# Decorators

The game document in `app/decorators/game_decorator.rb` is the reference example.

A decorator turns a record into the public JSON shape. It is the only place that shape is defined.

- `app/decorators/<model>_decorator.rb`, a plain Ruby class with `.decorate(record)`. No gem.
- It exposes only the fields the API documents, by name (`slice(:sha1, :system, ...)`), never `attributes` or `to_json` of the whole record. Database IDs and timestamps stay out; games are identified by `public_id`.
- No queries and no logic beyond formatting. What it needs is loaded by the service.
- **`DOC_VERSION`.** Bump the game document version when the public JSON shape changes, including the shapes of embedded records.
- **One decorator per model.** A record that appears inside another response is rendered by its own decorator (`game: GameDecorator.decorate(@release.game).as_json`), never by repeating its fields.
