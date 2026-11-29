class PaginationComponent < ViewComponent::Base
  def initialize(summary:, previous_path:, next_path:)
    @summary = summary
    @previous_path = previous_path
    @next_path = next_path
  end
end
