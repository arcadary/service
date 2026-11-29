class EmptyStateComponent < ViewComponent::Base
  def initialize(title:, message:)
    @title = title
    @message = message
  end
end
