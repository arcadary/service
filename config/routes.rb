Rails.application.routes.draw do
  namespace :admin do
    root to: "dashboard#show"
    resources :games, only: :index
  end

  mount ->(env) { McpTransportService.call(env: env) }, at: "/mcp"

  scope "v1", module: "v1", format: false, defaults: { format: :json } do
    get "uploads/:upload_id.json", to: "uploads#show", constraints: { upload_id: %r{[^/]+} }
    put "uploads/:upload_id/files/*name", to: "uploads#update", constraints: { upload_id: %r{[^/]+}, name: /.+/ }
    get "files/:sha1.json", to: "files#show", constraints: { sha1: %r{[^/]+} }
    get "games/:public_id.json", to: "games#show", constraints: { public_id: %r{[^/]+} }
  end

  mount Rswag::Ui::Engine => "/api-docs"
  mount Rswag::Api::Engine => "/api-docs"

  get "up" => "rails/health#show", as: :rails_health_check
end
