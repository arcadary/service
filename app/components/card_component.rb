class CardComponent < ViewComponent::Base
  def initialize(title: nil, description: nil)
    @title = title
    @description = description
  end
end
