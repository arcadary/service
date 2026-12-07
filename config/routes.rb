Rails.application.routes.draw do
  namespace :admin do
    root to: "dashboard#show"
    resources :games, only: :index
    get "new-game", to: "game_edits#show", as: :new_game
    post "new-game/review", to: "game_edits#review", as: :review_new_game
    post "new-game/publish", to: "game_edits#publish", as: :publish_new_game
    get "games/:game_id", to: "game_edits#show", as: :game
    patch "games/:game_id/releases/:release_id/verification", to: "release_verifications#update", as: :release_verification
    post "games/:game_id/review", to: "game_edits#review", as: :review_game
    post "games/:game_id/publish", to: "game_edits#publish", as: :publish_game
    get "games/:game_id/merge", to: "game_merges#show", as: :merge_game
    post "games/:game_id/merge", to: "game_merges#create"
    get "games/:game_id/purge/:receipt", to: "game_purges#show", as: :game_purge
    post "games/:game_id/purge/:receipt", to: "game_purges#create"
    resources :screenshot_reviews, path: "screenshot-review", only: :index do
      post :approve, on: :member
      post :reject, on: :member
    end
    resources :uploads, only: :index, param: :upload_id
    get "uploads/:upload_id/attach", to: "uploads#show", as: :attach_upload
    post "uploads/:upload_id/attach", to: "uploads#attach"
    get "uploads/:upload_id/preview", to: "uploads#preview", as: :upload_preview
  end

  mount ->(env) { McpTransportService.call(env: env) }, at: "/mcp"

  scope "v1", module: "v1", format: false, defaults: { format: :json } do
    get "uploads/:upload_id.json", to: "uploads#show", constraints: { upload_id: %r{[^/]+} }
    put "uploads/:upload_id/files/*name", to: "uploads#update", constraints: { upload_id: %r{[^/]+}, name: /.+/ }
    get "files/:sha1.json", to: "files#show", constraints: { sha1: %r{[^/]+} }
    get "video-uploads/:upload_id.json", to: "video_uploads#show"
    get "games/:public_id.json", to: "games#show", constraints: { public_id: %r{[^/]+} }
    get "recordings/:public_id.json", to: "recordings#show", constraints: { public_id: %r{[^/]+} }
  end

  mount Rswag::Ui::Engine => "/api-docs"
  mount Rswag::Api::Engine => "/api-docs"

  root to: "home#show"

  get "up" => "rails/health#show", as: :rails_health_check
end
