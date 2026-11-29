module Admin
  class DashboardController < BaseController
    def show
      @dashboard = AdminDashboardService.load
    end
  end
end
