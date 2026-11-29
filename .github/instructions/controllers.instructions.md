---
applyTo: "app/controllers/**"
---

# Controllers

The game document (`app/controllers/v1/games_controller.rb`, `app/services/catalog_service.rb`, `app/decorators/game_decorator.rb`) is the reference example.

A controller translates HTTP into a service call and a rendered result. It holds no business logic.

- **Actions are one or two lines.** The action renders; everything before that happens in before actions.

  ```ruby
  module V1
    class GamesController < ApiController
      rescue_from Game::NotFound, with: -> { render_error("not_found", status: :not_found) }

      before_action :set_game
      before_action -> { answer_not_modified(record: @game, version: GameDecorator::DOC_VERSION, shared_max_age: 1.day) }

      def show
        render json: GameDecorator.decorate(@game)
      end
    end
  end
  ```

- **Before actions do the setup.** Loading the record (`set_game`), authorisation, and conditional requests: a before action that calls `fresh_when` answers `304` and stops the chain before the action runs. Name them for what they do (`set_*`, `require_*`, `answer_*`).
- **Errors are `rescue_from`, not `if`.** A controller never checks a service's return value for failure. Each exception a service can raise maps to one handler, and each handler renders one documented error response. Unexpected exceptions are not rescued; they become a `500`.
- **JSON API controllers inherit `ApiController`** (an `ActionController::API` with the shared `ConditionalGet` concern and `render_error(code, status:)`), live under `V1::` (or the next version), and set no cookie or session. HTML pages (the homepage, reviewer pages) inherit `ApplicationController`.
- **Strong parameters, scalar values.** Read a parameter once, as the type the service expects (`params[:sha1].to_s`), and pass it as a keyword argument. Never pass `params` or a hash of them into a service.
- **Caching is explicit.** Conditional GETs go through `answer_not_modified(record:, version:, shared_max_age:)` from the `ConditionalGet` concern (included in `ApplicationController` and in `ApiController`). The controller calls it from a `before_action` lambda with the record it shows and the document decorator's `DOC_VERSION`; the ETag and `Last-Modified` come from the record's `updated_at`. Records in a game document touch the game directly or through their release. Errors go through `ApiController#render_error`, which sends `Cache-Control: no-store`; so does anything personal.
