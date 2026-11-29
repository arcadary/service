class ButtonComponent < ViewComponent::Base
  def initialize(variant: nil, small: false, href: nil, **attributes)
    @href = href
    @attributes = attributes
    @attributes[:class] = class_names("button", ("button-#{variant}" if variant), "button-small" => small, attributes[:class] => true)
  end

  def call
    return link_to(content, @href, **@attributes) if @href

    tag.button(content, **{ type: "button" }.merge(@attributes))
  end
end
