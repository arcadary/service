module Admin
  class BaseController < ApplicationController
    layout "admin"
    allow_browser versions: :modern
    stale_when_importmap_changes
  end
end
