class DialogComponent < ViewComponent::Base
  def initialize(id:, title:)
    @id = id
    @title = title
  end

  def call
    tag.dialog(id: @id, class: surface, aria: { labelledby: "#{@id}-title" }) do
      safe_join([ tag.h2(@title, id: "#{@id}-title", class: "mb-3"), content ])
    end
  end

  private
    def surface
      "dialog"
    end
end
