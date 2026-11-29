class TableComponent < ViewComponent::Base
  def initialize(label: nil)
    @label = label
  end

  def call
    tag.div(tag.table(content, aria: { label: @label }), class: "table-wrap")
  end
end
