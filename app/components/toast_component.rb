class ToastComponent < ViewComponent::Base
  def initialize(title:, error: false)
    @title = title
    @error = error
  end
end
