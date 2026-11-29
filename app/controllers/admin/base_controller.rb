module Admin
  class BaseController < ApplicationController
    layout "admin"
    allow_browser versions: :modern
    stale_when_importmap_changes

    private
      def authenticated_actor
        request.env.fetch(PrivateServiceAuthentication::ADMIN)
      end
  end
end
