class BadgeComponent < ViewComponent::Base
  def initialize(variant: nil)
    @variant = variant
  end

  def call
    tag.span(content, class: class_names("badge", ("badge-#{@variant}" if @variant)))
  end
end
