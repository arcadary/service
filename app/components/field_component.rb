class FieldComponent < ViewComponent::Base
  def initialize(label:, id:, hint: nil)
    @label = label
    @id = id
    @hint = hint
  end
end
