class TabsComponent < ViewComponent::Base
  def initialize(label:)
    @label = label
  end

  def call
    tag.div(content, class: "tabs", aria: { label: @label })
  end
end
