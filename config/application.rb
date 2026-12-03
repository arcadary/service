require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"
require_relative "../lib/middleware/private_service_authentication"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module ArcadaryService
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks middleware])

    config.x.private_service_paths = [ %r{\A/mcp(?:/|\z)}, %r{\A/v1/uploads(?:[/.]|\z)}, %r{\A/admin(?:[/.]|\z)} ]
    config.middleware.insert_before 0, PrivateServiceAuthentication,
      paths: -> { Rails.application.config.x.private_service_paths }

    config.middleware.insert_before Rails::Rack::Logger, Rails::Rack::SilenceRequest,
      path: %r{\A(?:/+v1/+(?:files|games|recordings)/+|/+\z)}

    config.x.uploads_root = Rails.root.join("uploads")
    config.x.cdn_purge = false

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
  end
end
